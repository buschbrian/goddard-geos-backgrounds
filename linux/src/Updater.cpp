#include "Updater.h"
#include "Track.h"
#include <QLocale>
#include <QNetworkInformation>
#include <QScopeGuard>
#include <QStorageInfo>
#include <QTimer>
#include <algorithm>
#include <cmath>
#include <deque>
#include <limits>

using namespace Qt::StringLiterals;

static bool contains(const std::vector<Species> &all, Species s) { return std::ranges::find(all, s) != all.end(); }

std::optional<Freshness::Words> Freshness::summary(const std::vector<Freshness> &all, const QTimeZone &zone) {
    const auto stopped = std::ranges::find_if(all, &Freshness::isStopped);
    if (all.empty() || (stopped == all.end() && !std::ranges::all_of(all, [](const Freshness &f) { return f.here == FieldWindow::count; }))) return {};
    const auto date = [](const Freshness &f) { return f.newest ? f.newest->date() : QDateTime::fromSecsSinceEpoch(0); };
    const Freshness &oldest = stopped != all.end() ? *stopped : *std::ranges::min_element(all, {}, date);
    const auto clock = [&](const QDateTime &t) { return QLocale().toString(t.toTimeZone(zone).time(), QLocale::ShortFormat); };
    std::optional<QDateTime> checked;
    for (const Freshness &f : all) if (f.checked && (!checked || *f.checked < *checked)) checked = f.checked;
    QStringList times;
    if (checked) times += u"Checked at "_s + clock(*checked);
    if (oldest.next) times += (checked ? u"next check at "_s : u"Next check at "_s) + clock(*oldest.next);
    return Words{u"Data: "_s + oldest.state, times.isEmpty() ? u"Checking now"_s : times.join(u", "_s)};
}

/// Fields to get for one layer, all of the analysis or all of one run.
struct Job {
    Species species;
    std::shared_ptr<Track> track;
    Catalog catalog;
    FieldWindow window;
    std::optional<ForecastRun> run;
};
using Shared = std::shared_ptr<const Job>;
struct Wanted { Shared job; ModelStep step; };
struct Outcome { bool isWhole = true; std::map<Species, std::exception_ptr> problems; };

struct Arrival { Shared job; ModelStep step; QByteArray field; std::exception_ptr error; };
struct Inbox { std::deque<Arrival> all; Gate bell; };

struct Updater::Private {
    Updater *q;
    Engine &engine;
    NASAFeed feed;
    std::optional<Species> loading;
    /// With it, any layer loaded side by side.
    std::vector<Species> beside;
    int choices = 0;
    /// What this pass of downloads was begun for.
    std::optional<Show> passShow;
    /// The layers on screen are done, and the others are loading.
    bool isBehind = false;
    /// The others were left when the layer on screen was due for a check.
    bool isCutShort = false;
    /// A check was asked for while another was under way.
    bool isAskedAgain = false;
    /// On the clock that goes on through sleep.
    std::optional<double> lastSuccess;
    std::optional<QDateTime> next;
    std::shared_ptr<Errand> task, work, nap;

    bool isChosen(Species s) const { return contains(show::species(engine.show()), s); }
    bool isOnScreen(Species s) const { return contains(engine.layers(), s); }
    static std::optional<ModelStep> newest(const Track &track) {
        const auto &all = track.store->available();
        const auto it = std::max_element(all.begin(), all.end());
        return it == all.end() ? std::nullopt : std::optional(*it);
    }
    double wait() const {
        double least = std::numeric_limits<double>::infinity();
        for (const Species s : show::species(engine.show())) if (const auto have = newest(engine[s])) least = std::min(least, waitAfter(*have, q->now()));
        return std::isinf(least) ? 3600 : least;
    }
    /// Begun or whole, and looked at in the last 30 days. After that none of its days would be shown again anyway.
    /// A layer once chosen goes on loading behind the one on screen.
    bool isKept(const Track &track) const {
        return q->keepsOtherLayers && (!track.store->available().isEmpty() || track.store->wasShown())
            && track.store->lastShown().secsTo(q->now()) < qint64(FieldWindow::count) * ModelStep::seconds;
    }

    Task<bool> loop();
    Task<void> fetch(Inbox &, Shared, ModelStep) const;
    Task<Outcome> download(std::vector<Wanted>, std::function<bool()> goesOn, std::function<void()> each);
    Task<bool> updateForecast(Species);
    Task<bool> update(std::vector<Species> layers, bool isShown, std::optional<QDateTime> due);
};

static qint64 freeBytes(const QString &folder) {
    const qint64 free = QStorageInfo(folder).bytesAvailable();
    return free < 0 ? std::numeric_limits<qint64>::max() : free;
}

Updater::Updater(Engine &engine, NASAFeed feed, QObject *parent)
    : QObject(parent), room(freeBytes), d(new Private{.q = this, .engine = engine, .feed = std::move(feed), .loading = {}, .beside = {}, .passShow = {}, .lastSuccess = {}, .next = {}, .task = {}, .work = {}, .nap = {}}) {}
Updater::~Updater() {
    // Nothing that stops here may be heard from any more.
    blockSignals(true);
    for (const auto &errand : {d->task, d->nap, d->work}) if (errand) errand->end();
}

std::optional<Species> Updater::loading() const { return d->loading; }
void Updater::start() { d->task = Errand::start([this] { return d->loop(); }); }

Task<bool> Updater::Private::loop() {
    for (int failures = 0;;) {
        const int begun = choices;
        isAskedAgain = false;
        next.reset();
        work = Errand::start([this] { return q->update(); });
        co_await work->done;
        const bool ok = work->result.value_or(false);
        if (choices != begun || (!ok && isAskedAgain)) { failures = 0; continue; }
        failures = ok ? 0 : failures + 1;
        const double seconds = ok ? (isCutShort ? 0 : wait()) : minutesAfter(failures) * 60;
        if (ok) lastSuccess = secondsSinceStart();
        next = q->now().addMSecs(qint64(seconds * 1000));
        nap = Errand::start([this, seconds]() -> Task<bool> {
            co_await q->rest(seconds);
            co_return true;
        });
        co_await nap->done;
        if (!nap->result) failures = 0;
        nap.reset();
    }
}

// When to check

/// 1, 2, 4, 8, then every 15. The cap comes before the shift, which overflows after 31 failures.
int Updater::minutesAfter(int failures) { return std::min(1 << std::min(failures - 1, 4), 15); }

/// When NASA usually has the field after this one. Analyses come in sets of 6 hours that end at 03, 09, 15 and 21 UTC,
/// two fields of a layer at a time.
QDateTime Updater::dueAfter(const ModelStep &newest) {
    constexpr double set = 21'600;
    const double field = double(newest.advanced(1).date().toSecsSinceEpoch()), end = std::ceil((field - 10'800) / set) * set + 10'800;
    const int hour = int(qint64(end) % 86'400 / 3600);
    // Hours from the end of a set to its fields on the server.
    const double lag = hour == 3 ? 8 : hour == 15 ? 6.5 : 5.75;
    return QDateTime::fromSecsSinceEpoch(qint64(end + lag * 3600), QTimeZone::UTC);
}

/// When the next field is due, then every 15 minutes, and hourly once it is 3 hours late.
/// Never more than 3 hours, in case NASA's times change or the computer's clock is wrong.
double Updater::waitAfter(const ModelStep &newest, const QDateTime &now) {
    const double left = double(now.msecsTo(dueAfter(newest))) / 1000;
    return left > 0 ? std::clamp(left, 60.0, 10'800.0) : left > -10'800 ? 900 : 3600;
}

void Updater::checkSoon() {
    if (d->lastSuccess && secondsSinceStart() - *d->lastSuccess < 600) return;
    if (d->nap) Errand::stop(d->nap); else d->isAskedAgain = true;
}

void Updater::choiceChanged() {
    if (d->nap || d->passShow != d->engine.show()) checkNow();
}

void Updater::checkNow() {
    ++d->choices;
    Errand::stop(d->nap);
    // A pass begun for another choice, or one that has come to the others, must not hold up what was just chosen. Its finished fields stay.
    if (d->isBehind || d->passShow != d->engine.show()) Errand::stop(d->work);
}

Task<void> Updater::stop(Species species) {
    if (!d->isBehind || d->loading != species || !d->work) co_return;
    const auto work = d->work;
    checkNow();
    co_await work->done;
}

void Updater::followSystem() {
    if (QNetworkInformation::loadDefaultBackend()) {
        connect(QNetworkInformation::instance(), &QNetworkInformation::reachabilityChanged, this, [this](QNetworkInformation::Reachability reach) {
            if (reach == QNetworkInformation::Reachability::Online) checkSoon();
        });
        connect(QNetworkInformation::instance(), &QNetworkInformation::isMeteredChanged, this, [this](bool isMetered) { if (!isMetered) checkSoon(); });
    }
    // A timer stands still while the computer sleeps, so a tick that comes late means it slept.
    auto *tick = new QTimer(this);
    connect(tick, &QTimer::timeout, this, [this, last = secondsSinceStart()]() mutable {
        const double now = secondsSinceStart();
        // Wi-Fi needs a moment after waking.
        if (std::exchange(last, now) + 60 < now) QTimer::singleShot(8000, this, &Updater::checkSoon);
    });
    tick->start(20'000);
}

// How current it is

Freshness Updater::freshness(Species species) const {
    const Track &track = d->engine[species];
    const auto newest = Private::newest(track);
    const bool inUse = d->isChosen(species) || d->isKept(track);
    const bool isLoading = d->loading == species || contains(d->beside, species);
    const auto state = [&]() -> QString {
        if (isLoading && track.here() < FieldWindow::count) {
            return u"Loading, %1 of %2 fields"_s.arg(track.here()).arg(FieldWindow::count);
        }
        if (!newest) return inUse ? track.problem.value_or(u"Waiting to load"_s) : u"Not downloaded"_s;
        if (!inUse) return track.isReady() ? u"Not updated since it was last shown"_s : u"Partly downloaded, goes on when shown"_s;
        if (track.problem) return *track.problem;
        if (track.isFilling()) return u"Partly downloaded"_s;
        if (!track.checked) return u"Not checked yet"_s;
        return dueAfter(*newest).secsTo(now()) > 10'800 ? u"NASA's next fields are late"_s : u"Up to date"_s;
    };
    return {newest, track.here(), track.checked, inUse ? d->next : std::nullopt, state(),
            inUse && !isLoading && track.problem && !track.isFilling() && track.here() < FieldWindow::count};
}

// Downloads

Task<bool> Updater::update() {
    Engine &engine = d->engine;
    d->passShow = engine.show();
    d->isCutShort = false;
    const int choice = d->choices;
    // The layer on screen comes first.
    std::vector<Species> layers = show::species(engine.show());
    std::ranges::stable_partition(layers, [&](Species s) { return d->isOnScreen(s); });
    std::vector<std::vector<Species>> groups;
    // Two layers shown together load side by side, since a field missing from one hides both.
    if (engine.show() == Show::Together) groups.push_back(show::species(Show::Together));
    else for (const Species s : layers) groups.push_back({s});
    bool ok = true;
    for (const auto &group : groups) {
        if (!std::ranges::all_of(group, [&](Species s) { return d->isChosen(s); })) continue;
        for (const Species s : group) engine.store(s).markShown();
        const bool isWhole = co_await d->update(group, true, {});
        ok = ok && isWhole;
    }
    for (const Species s : layers) {
        if (!engine.includesForecast() || !species::hasForecast(s) || !d->isChosen(s)) continue;
        const bool isWhole = co_await d->updateForecast(s);
        ok = ok && isWhole;
    }
    // The others wait until all is well with these, and one that fails is tried again at the next check.
    // Whole ones take a moment. Then the one with the least to go.
    d->isBehind = true;
    const auto after = qScopeGuard([this] { d->isBehind = false; });
    const QDateTime due = now().addMSecs(qint64(d->wait() * 1000));
    std::vector<Species> others = engine.others();
    std::ranges::stable_sort(others, std::greater(), [&](Species s) { return engine[s].here(); });
    for (const Species s : others) {
        if (!ok || d->choices != choice || d->isCutShort || !d->isKept(engine[s])) continue;
        co_await d->update({s}, false, due);
        // Also after the last of them, or the check would wait once more.
        d->isCutShort = now() >= due;
        if (!d->isOnScreen(s) && !d->isChosen(s)) engine[s].takePending();
    }
    co_return ok;
}

Task<void> Updater::Private::fetch(Inbox &inbox, Shared job, ModelStep step) const {
    Arrival arrival{job, step, {}, {}};
    std::optional<QString> address;
    if (job->run) address = NASAFeed::address(*job->run, job->species);
    try { arrival.field = co_await feed.field(step, job->species, job->catalog, address); } catch (...) { arrival.error = std::current_exception(); }
    inbox.all.push_back(std::move(arrival));
    inbox.bell.open();
}

static std::optional<FeedError::Kind> feedError(const std::exception_ptr &error) {
    try { std::rethrow_exception(error); } catch (const FeedError &e) { return e.kind; } catch (...) { return {}; }
}

/// Gets these fields, a few at once, in this order. True if nothing is left to ask for now, and any problem for each layer.
/// Stops when the choice of layers changes, a field cannot be saved, or six fail with none arriving between them.
Task<Outcome> Updater::Private::download(std::vector<Wanted> steps, std::function<bool()> goesOn, std::function<void()> each) {
    if (steps.empty()) co_return Outcome{};
    const auto failed = [&](std::exception_ptr error) {
        Outcome all{false, {}};
        for (const Wanted &w : steps) all.problems.emplace(w.job->species, error);
        return all;
    };
    // Leave the computer 1 GB, and never download what cannot be saved.
    if (q->room(steps[0].job->track->store->folder) <= qint64(steps.size()) * FieldStore::fileSize + 1'000'000'000) {
        co_return failed(std::make_exception_ptr(SaveError("The disk is nearly full", true)));
    }
    struct Failure { Shared job; FieldID id; std::exception_ptr error; };
    std::vector<Failure> failures;
    size_t asked = 0;
    int running = 0, arrived = 0, inARow = 0;
    Inbox inbox;
    std::vector<Task<void>> fetches;
    const auto addNext = [&] {
        if (asked == steps.size()) return;
        const Wanted &w = steps[asked++];
        ++running;
        fetches.push_back(fetch(inbox, w.job, w.step));
    };
    for (int i = 0; i < NASAFeed::atOnce; ++i) addNext();
    each();
    while (running > 0) {
        if (inbox.all.empty()) {
            inbox.bell = Gate();
            co_await inbox.bell;
        }
        const Arrival now = std::move(inbox.all.front());
        inbox.all.pop_front();
        --running;
        Track &track = *now.job->track;
        const FieldID id{now.step, now.job->run};
        if (!now.error) {
            std::exception_ptr unsaved;
            try {
                if (FieldStore *store = id.run ? track.store->forecast(*id.run) : track.store.get()) store->save(now.field, id.step);
            } catch (const SaveError &) { unsaved = std::current_exception(); }
            if (unsaved) co_return failed(unsaved);
            track.arrived(id);
            ++arrived;
            inARow = 0;
        } else {
            failures.push_back({now.job, id, now.error});
            ++inARow;
            if (!id.run) track.failed.insert(id.step);
        }
        each();
        if (inARow < 6 && goesOn()) addNext();
    }
    Outcome outcome;
    // An error page counts against a field only if the server was well enough to send others.
    for (const Failure &f : failures) {
        if (const auto kind = feedError(f.error); kind && (*kind == FeedError::BadField || arrived > 0)) f.job->track->refuse(f.id, q->now());
    }
    // One that is left alone for a while is not a problem.
    for (const Failure &f : failures) if (f.job->track->mayAsk(f.id, q->now())) outcome.problems.emplace(f.job->species, f.error);
    // Some are left if it stopped early because the choice changed.
    outcome.isWhole = asked == steps.size() && outcome.problems.empty();
    co_return outcome;
}

static void warn(const char *what, Species species, const std::exception_ptr &error) {
    try { std::rethrow_exception(error); } catch (const std::exception &e) { qWarning("%s, %s: %s", what, qPrintable(species::raw(species)), e.what()); }
}

/// The 5 days after the newest analysis, all from one run. The one on screen stays until the loop restarts.
Task<bool> Updater::Private::updateForecast(Species species) {
    const std::shared_ptr<Track> track = engine.track(species);
    FieldStore &store = *track->store;
    const auto days = track->pending() ? track->pending() : track->window();
    if (!days) co_return true;
    const ModelStep newest = days->newest;
    loading = species;
    const auto after = qScopeGuard([this] { loading.reset(); emit q->changed(); });
    // A reply may land just after another layer was chosen.
    const auto say = [this, species](std::optional<QString> words) { if (isChosen(species)) engine.forecastStatus = std::move(words); };
    std::exception_ptr problem;
    try {
        const auto found = co_await feed.run(species, newest);
        const FieldStore *fields = found ? store.forecast(found->first) : nullptr;
        if (!fields) {
            say(u"No forecast to show yet"_s);
            co_return true;
        }
        const ForecastRun run = found->first;
        const auto job = std::make_shared<const Job>(Job{species, track, found->second, {newest, run}, run});
        std::vector<Wanted> steps;
        for (const FieldID &id : track->queue(job->window.forecast(), q->now())) if (!fields->available().contains(id.step)) steps.push_back({job, id.step});
        const Outcome outcome = co_await download(std::move(steps), [this, species] { return engine.includesForecast() && isChosen(species); }, [say] { say(u"Loading the forecast"_s); });
        engine.offer({newest, {}}, species);
        std::vector<ForecastRun> used;
        for (const auto &w : {track->window(), track->pending()}) if (w && w->run) used.push_back(*w->run);
        store.pruneForecasts(used);
        if (outcome.problems.empty()) {
            say({});
            co_return outcome.isWhole;
        }
        problem = outcome.problems.begin()->second;
    } catch (const std::exception &) { problem = std::current_exception(); }
    warn("Forecast update", species, problem);
    say(u"The forecast did not load. Trying again soon"_s);
    co_return false;
}

Task<bool> Updater::Private::update(std::vector<Species> layers, bool isShown, std::optional<QDateTime> due) {
    loading = layers.front();
    beside = layers;
    const auto after = qScopeGuard([this] {
        loading.reset();
        beside.clear();
        emit q->changed();
    });
    const auto fail = [this](Species species, const std::exception_ptr &error) {
        warn("Update", species, error);
        engine[species].problem = reason(error);
    };
    std::vector<Shared> jobs;
    for (const Species species : layers) {
        const std::shared_ptr<Track> track = engine.track(species);
        std::exception_ptr problem;
        try {
            const Catalog catalog = co_await feed.catalog(species);
            // NASA's catalog can step back, as its servers do not all change at once. Whole days that are here stay.
            // A lone field from later cannot be the end of anything, because what lies between is not on the server.
            FieldWindow window{catalog.newest(), {}};
            for (const auto &w : {track->window(), track->pending()}) if (w && track->isNearlyWhole(*w) && w->newest > window.newest) window.newest = w->newest;
            track->store->ignoreAfter(window.newest);
            track->load(window, catalog, q->now());
            // With nothing worth showing yet, switch now and fill in as fields arrive.
            if (!track->window() || track->holes(*track->window()) > Track::holesAllowed) engine.offer(window, species);
            jobs.push_back(std::make_shared<const Job>(Job{species, track, catalog, window, {}}));
        } catch (const std::exception &) { problem = std::current_exception(); }
        if (problem) fail(species, problem);
    }
    // In the order they will play, the same time of both layers together, and what was refused before at the end.
    std::vector<Wanted> steps, again;
    for (const Shared &job : jobs) {
        std::vector<FieldID> missing;
        for (const ModelStep &s : job->track->store->missing(job->window)) if (job->catalog.contains(s)) missing.push_back({s, {}});
        for (const FieldID &id : job->track->queue(missing, q->now())) (job->track->failed.contains(id.step) ? again : steps).push_back({job, id.step});
    }
    const auto window = engine.window();
    const bool startsAtPhase = window && std::ranges::any_of(layers, [&](Species s) { return isOnScreen(s); })
        && std::ranges::all_of(jobs, [&](const Shared &job) { return job->window.newest == window->newest; });
    for (auto *list : {&steps, &again}) {
        std::ranges::stable_sort(*list, {}, &Wanted::step);
        if (startsAtPhase) std::ranges::stable_partition(*list, [from = window->bracket(engine.phase()).a](const Wanted &w) { return w.step >= from; });
    }
    steps.insert(steps.end(), again.begin(), again.end());
    const auto goesOn = [this, isShown, due, layers] { return isShown ? std::ranges::any_of(layers, [this](Species s) { return isChosen(s); }) : q->now() < *due; };
    const Outcome outcome = co_await download(std::move(steps), goesOn, [this, jobs] {
        // Days that are no longer loaded give way to the new ones.
        for (const Shared &job : jobs) {
            const auto &shown = job->track->window();
            if (job->track->isFilling() && !(shown && shown->newest == job->window.newest)) engine.offer(job->window, job->species);
        }
        emit q->changed();
    });
    for (const Shared &job : jobs) {
        engine.offer(job->window, job->species);
        if (job->track->mayPrune() && job->track->window()) job->track->store->prune(job->window.oldest(), job->track->window());
        if (const auto problem = outcome.problems.find(job->species); problem != outcome.problems.end()) fail(job->species, problem->second);
    }
    co_return outcome.isWhole && outcome.problems.empty() && jobs.size() == layers.size();
}

QString Updater::reason(const std::exception_ptr &error) {
    try {
        std::rethrow_exception(error);
    } catch (const FeedError &) {
        return u"NASA's server sent no usable data. Trying again soon"_s;
    } catch (const SaveError &e) {
        return e.isFull ? u"The disk is nearly full. New data waits for room"_s : u"The data could not be saved. Trying again soon"_s;
    } catch (const NetworkError &e) {
        switch (e.kind) {
        case NetworkError::Metered: return u"This network is metered. NASA data waits for another"_s;
        case NetworkError::Offline: return u"No internet connection. Trying again soon"_s;
        // A network that wants a sign-in, or a computer with the wrong date.
        case NetworkError::Insecure: return u"No secure connection. Check the network's sign-in page and the computer's clock"_s;
        case NetworkError::NoAnswer: break;
        }
    } catch (...) {}
    return u"NASA's server is not answering. Trying again soon"_s;
}
