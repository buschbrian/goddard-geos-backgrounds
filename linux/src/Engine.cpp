#include "Engine.h"
#include "FieldStore.h"
#include "Track.h"
#include <algorithm>
#include <cmath>
#include <numeric>
#include <stdexcept>

/// Decides what every screen shows: which layer, where the loop is, which fields, how the globe is turned.
struct Engine::Private {
    Engine *q;
    std::map<Species, std::shared_ptr<Track>> tracks;
    Show show;
    bool includesForecast;
    /// On screen now: one layer, or two at the same time.
    std::vector<Species> layers;
    double phase = 0;
    /// Turns of the globe before this loop. A loop with a forecast is more than one turn.
    double turned = 0;
    std::optional<double> lastTime;
    double opacity = 0, captions = 1;
    std::vector<Path> paths;
    /// Seconds the fade has waited for movement.
    double waited = 0;
    std::optional<FieldWindow::Bracket> shown;
    /// Chosen from the menu. What is on screen fades out first.
    std::optional<std::vector<Species>> wanted;
    /// The forecast on screen is fading out because it was turned off.
    bool leaving = false;
    std::optional<Flight> flight;
    bool cutsFlights = false;
    SunPath sunPath;
    /// The last time shown. The sun stays there while the loop waits for a field.
    std::optional<QDateTime> lit;
    /// The date in words, made once for each field because it is asked for at every frame.
    std::optional<std::pair<ModelStep, QString>> dated;

    struct Loaded { std::vector<Species> layers; FieldWindow window; std::vector<qsizetype> stored; std::vector<std::pair<int, int>> ranges; };
    std::optional<Loaded> loaded;

    void add(Species s, std::shared_ptr<FieldStore> store) {
        const auto made = tracks[s] = std::make_shared<Track>(std::move(store), includesForecast);
        connect(&made->statistics, &StatsCache::finished, q, &Engine::arrived);
        connect(&made->home, &HomeCache::arrived, q, &Engine::arrived);
    }
    Track &track(Species s) const { return *tracks.at(s); }
    Track &front() const { return track(layers[0]); }
    const std::optional<FieldWindow> &window() const { return front().window(); }
    bool isReady(Species s) const {
        const auto it = tracks.find(s);
        return it != tracks.end() && it->second->isReady();
    }
    /// Length of this loop, where 1 is the analysis.
    double span() const { return window() ? window()->span() : 1; }
    std::vector<Track *> shownTracks() const {
        std::vector<Track *> all;
        for (const Species s : layers) all.push_back(&track(s));
        return all;
    }
    bool everyTrack(const auto &test) const { return std::ranges::all_of(layers, [&](Species s) { return test(track(s)); }); }
    bool isFilling() const { return !everyTrack([](const Track &t) { return !t.isFilling(); }); }

    /// For a change that makes the loop longer or shorter. A date past the new end restarts it.
    void keepingDate(const auto &change) {
        const double old = span();
        change();
        if (span() == old) return;
        const double position = phase * old;
        phase = position <= span() - 0.01 ? position / span() : q->paused ? 1 - 0.01 / span() : 0;
        turned += position - phase * span();
    }

    // First load

    /// With this many intervals ahead the date moves at full speed. NASA sends fields slower than they play.
    static constexpr int ease = 8;

    /// Both fields of an interval are here. With orFailed, or NASA would not give them. A run is used only with a few forecast fields missing.
    bool isHere(int i, const FieldWindow &window, bool orFailed = false) const {
        for (const ModelStep &step : {window.oldest().advanced(i), window.oldest().advanced(i + 1)}) {
            if (!everyTrack([&](const Track &t) { return t.store->has(window.id(step)) || (orFailed && (step > window.newest || t.willNotCome(step))); })) return false;
        }
        return true;
    }
    /// The loop passes a gap only when there is something on the other side.
    bool isPassable(int i, const FieldWindow &window) const {
        const int n = window.intervals();
        for (int j = i; j < i + n; ++j) {
            if (isHere(j % n, window)) return true;
            if (!isHere(j % n, window, true)) return false;
        }
        return false;
    }
    /// How fast the date moves, where 1 is the chosen speed. During a first load it eases down to the pace at which fields arrive
    /// and never reaches a place without them. The globe turns at its usual speed.
    double pace() const {
        if (!isFilling()) return 1;
        if (!window()) return 0;
        const FieldWindow &w = *window();
        const int n = w.intervals();
        const double position = phase * n;
        const int i = std::min(int(position), n - 1);
        // The ends of the loop are faded, so its start must be here before it goes into them.
        const auto canPlay = [&](int k) {
            if (!isPassable(k % n, w)) return false;
            return k % n < n - 2 || (isPassable(0, w) && isPassable(1, w) && isPassable(2, w));
        };
        int ahead = 0;
        while (ahead <= ease && canPlay(i + ahead)) ++ahead;
        return std::min(std::max(ahead - (position - i), 0.0) / ease, 1.0);
    }
    /// Moves a first load to the nearest fields it has, or at least away from the faded ends of the loop. The globe stays where it is.
    /// Only while the layer is invisible.
    void settle() {
        if (!isFilling() || !window()) return;
        const FieldWindow w = *window();
        const int n = w.intervals(), i = std::min(int(phase * n), n - 1);
        const double old = phase;
        if (i < n - 2) {
            int k = i;
            while (k <= std::max(i, 2) && isHere(k, w)) ++k;
            if (k > std::max(i, 2)) return;
        }
        int to = std::min(std::max(i, 2), n - 3);
        for (int k = 0; k < n; ++k) {
            const int j = (i + k) % n;
            if (j >= 2 && j < n - 2 && isHere(j, w)) { to = j; break; }
        }
        phase = (to + 0.001) / n;
        turned += (old - phase) * span();
    }
    /// During a first load, which fields are here, as ranges of places in the loop.
    std::optional<std::vector<std::pair<int, int>>> loadedRanges() {
        if (!isFilling() || !window()) return {};
        const FieldWindow w = *window();
        std::vector<qsizetype> stored;
        for (const Track *t : shownTracks()) stored.push_back(t->store->available().size());
        if (loaded && loaded->layers == layers && loaded->window == w && loaded->stored == stored) return loaded->ranges;
        std::vector<std::pair<int, int>> ranges;
        for (int i = 0; i <= w.intervals(); ++i) {
            if (!everyTrack([&](const Track &t) { return t.store->has(w.id(w.oldest().advanced(i))); })) continue;
            if (!ranges.empty() && ranges.back().second == i - 1) ranges.back().second = i; else ranges.emplace_back(i, i);
        }
        loaded = Loaded{layers, w, stored, ranges};
        // New fields may be the next to play, so their movement is worked out before then.
        prepareMotion(layers, phase);
        return ranges;
    }

    // Two layers

    /// Two layers show only days that both have: the newest both offer, else the one with the fewest fields to wait for.
    /// They show a forecast only from a run that both have and that meets those days.
    std::optional<FieldWindow> common(const std::vector<Species> &layers) const {
        std::vector<std::vector<FieldWindow>> offers;
        std::vector<FieldWindow> all;
        for (const Species s : layers) {
            offers.push_back(track(s).offered());
            all.insert(all.end(), offers.back().begin(), offers.back().end());
        }
        if (all.empty()) return {};
        std::ranges::stable_sort(all, [](const FieldWindow &a, const FieldWindow &b) { return a.newest > b.newest; });
        // One may be a few fields ahead of the other, so this is not always a day that either offers.
        std::vector<ModelStep> both;
        for (const ModelStep &s : track(layers[0]).store->available())
            if (s <= all.front().newest && std::ranges::all_of(layers, [&](Species other) { return track(other).store->available().contains(s); })) both.push_back(s);
        std::ranges::sort(both, std::greater());
        if (both.size() > size_t(FieldWindow::count)) both.resize(size_t(FieldWindow::count));
        for (const ModelStep &newest : both) {
            const FieldWindow w{newest, {}};
            if (std::ranges::all_of(layers, [&](Species s) { return track(s).isNearlyWhole(w); })) return withForecast(w, layers);
        }
        const auto shared = std::ranges::find_if(all, [&](const FieldWindow &w) {
            return std::ranges::all_of(offers, [&](const auto &offer) { return std::ranges::find(offer, w) != offer.end(); });
        });
        const auto holes = [&](const FieldWindow &w) {
            return std::accumulate(layers.begin(), layers.end(), 0, [&](int n, Species s) { return n + std::max(track(s).holes(w) - Track::holesAllowed, 0); });
        };
        return withForecast(shared != all.end() ? *shared : std::ranges::min(all, {}, holes), layers);
    }
    FieldWindow withForecast(FieldWindow best, const std::vector<Species> &layers) const {
        if (!includesForecast) return best;
        for (const ForecastRun &run : track(layers[0]).store->runs(best.newest)) {
            const bool isInAll = std::ranges::all_of(layers, [&](Species s) {
                const auto runs = track(s).store->runs(best.newest);
                return std::ranges::find(runs, run) != runs.end();
            });
            if (isInAll) { best.run = run; break; }
        }
        return best;
    }
    /// Only while the layers on screen are invisible.
    void align() {
        if (const auto window = common(layers)) for (const Species s : layers) track(s).show(*window);
    }
    void prepareMotion(const std::vector<Species> &layers, double phase) const {
        const auto shared = layers.size() > 1 ? common(layers) : std::nullopt;
        for (const Species s : layers) track(s).prepareMotion(phase, shared, q->homeCell);
    }

    // The loop

    /// The layer after this one, if it has its data.
    std::vector<Species> next() const {
        const auto turns = show::species(show);
        if (show == Show::Together) return turns;
        const auto at = std::ranges::find(turns, layers[0]);
        if (at == turns.end()) return {layers[0]};
        for (size_t i = 1; i <= turns.size(); ++i) {
            const Species s = turns[(size_t(at - turns.begin()) + i) % turns.size()];
            if (isReady(s)) return {s};
        }
        return {layers[0]};
    }
    /// Only while the layer on screen is invisible.
    void change(const std::vector<Species> &next) {
        const auto isNext = [&](Species s) { return std::ranges::find(next, s) != next.end(); };
        waited = 0;
        if (next != layers) {
            for (const Species s : layers) if (!isNext(s)) track(s).leaveOther();
            // One chosen and given up before it was shown has some too.
            for (const auto &[s, t] : tracks) if (!isNext(s)) t->motions.clear();
            layers = next;
            shown.reset();
            paths.clear();
        }
        const auto old = window();
        if (layers.size() > 1) align(); else front().takePending();
        leaving = false;
        if ((old && old->run) || (window() && window()->run)) {
            shown.reset();
            paths.clear();
        }
    }
    /// Sets the movement across a new pair, once. Arriving halfway through would make the salt jump.
    /// While nothing is visible yet, it is worked out in the background and the fade waits for it: false until then.
    /// The first frame never waits, because a still has no other.
    bool takeMotion(const ModelStep &a, const FieldWindow &window, double elapsed, bool isFirst) {
        const auto pairs = [&](int from, int to) {
            std::vector<FieldPair> all;
            for (int i = from; i <= to; ++i) {
                const ModelStep s = a.advanced(i);
                if (s >= window.oldest() && s < window.last()) all.push_back(window.pair(s));
            }
            return all;
        };
        const auto ahead = pairs(2, 4);
        auto around = pairs(-1, 1);
        // A forecast must not bend the path between two analyses.
        const ModelStep b = a.advanced(1);
        const bool hasAfter = b < window.last() && b != window.newest;
        if (b < window.last() && !hasAfter) around.pop_back();
        if (opacity < 0.01 && !q->paused && !isFirst && waited < 0.25) {
            for (Track *t : shownTracks()) t->motions.prepare(around);
            if (!everyTrack([&](const Track &t) { return !t.motions.isPreparing(around); })) {
                waited += std::max(elapsed, 1.0 / 240);
                paths.clear();
                return false;
            }
        }
        waited = 0;
        std::vector<std::pair<MotionCache *, FieldPair>> needs;
        for (Track *t : shownTracks()) for (const FieldPair &pair : around) needs.emplace_back(&t->motions, pair);
        MotionCache::fill(needs);
        paths.clear();
        for (Track *t : shownTracks()) {
            paths.push_back({a > window.oldest() ? t->motions.now(window.pair(a.advanced(-1))) : nullptr, t->motions.now(window.pair(a)),
                             hasAfter ? t->motions.now(window.pair(b)) : nullptr});
        }
        // Ready well before they are needed, including across the restart of the loop.
        for (Track *t : shownTracks()) t->motions.prepare(ahead);
        if (ahead.size() < 3) prepareMotion(next(), 0);
        // The date moves on while the old layer fades out.
        if (wanted) prepareMotion(*wanted, phase);
        return true;
    }
    /// The two fields to draw, if every layer on screen has both. In a still, a field exactly at its own time needs no other.
    std::optional<FieldWindow::Bracket> drawable(const FieldWindow &window, bool isStill) const {
        const auto isHere = [&](const ModelStep &step) { return everyTrack([&](const Track &t) { return t.window() == window && t.store->field(window.id(step)); }); };
        const auto pair = window.bracket(phase);
        if (isHere(pair.a) && isHere(pair.b)) return pair;
        if (!isStill) return {};
        if (pair.mix < 1e-6 && isHere(pair.a)) return FieldWindow::Bracket{pair.a, pair.a, 0};
        if (1 - pair.mix < 1e-6 && isHere(pair.b)) return FieldWindow::Bracket{pair.b, pair.b, 0};
        return {};
    }
};

static double turn(double t) { return std::fmod(t, 1); }

Engine::Engine(std::vector<std::shared_ptr<FieldStore>> stores, Show show, bool includesForecast, QObject *parent)
    : QObject(parent), d(new Private{.q = this, .tracks = {}, .show = show, .includesForecast = includesForecast, .layers = {}, .lastTime = {}, .paths = {}, .shown = {}, .wanted = {}, .flight = {}, .sunPath = {}, .lit = {}, .dated = {}, .loaded = {}}) {
    for (const auto &store : stores) d->add(store->species, store);
    const auto chosen = show::species(show);
    const auto ready = std::ranges::find_if(chosen, [this](Species s) { return d->isReady(s); });
    d->layers = show == Show::Together ? chosen : std::vector{ready != chosen.end() ? *ready : chosen[0]};
    if (d->layers.size() > 1) d->align();
    d->settle();
    // Begun here, it goes on while the program sets up its drawing.
    d->prepareMotion(d->layers, d->phase);
}
Engine::~Engine() = default;

double Engine::secondsPerTurn() const { return secondsPerDay * double((FieldWindow::count - 1) * ModelStep::seconds) / 86'400; }
Show Engine::show() const { return d->show; }
bool Engine::includesForecast() const { return d->includesForecast; }
std::optional<FieldWindow> Engine::window() const { return d->window(); }
std::vector<Species> Engine::layers() const { return d->layers; }
double Engine::phase() const { return d->phase; }
std::shared_ptr<Track> Engine::track(Species s) { return d->tracks.at(s); }
Track &Engine::operator[](Species s) { return d->track(s); }
FieldStore &Engine::store(Species s) { return *d->track(s).store; }
StatsCache &Engine::statistics(Species s) { return d->track(s).statistics; }

// Visits

bool Engine::isStill() const { return paused && !d->flight; }
const std::optional<Flight> &Engine::flight() const { return d->flight; }
bool Engine::cutsFlights() const { return d->cutsFlights; }

std::optional<Place> Engine::destination() const {
    if (!d->flight) return {};
    return d->flight->next ? d->flight->next : d->flight->isReturning() ? std::nullopt : std::optional(d->flight->place);
}

void Engine::fly(const Place &place) {
    if (place.isSame(destination())) return flyBack();
    if (!d->flight) {
        d->flight.emplace(place, d->cutsFlights);
        return;
    }
    const bool isSame = place.isSame(d->flight->place);
    d->flight->next = isSame ? std::nullopt : std::optional(place);
    if (d->flight->isReturning() == isSame) d->flight->turnAround();
}

void Engine::flyBack() {
    if (!d->flight) return;
    d->flight->next.reset();
    if (!d->flight->isReturning()) d->flight->turnAround();
}

void Engine::flyTo(const Place &place, double along) {
    d->flight.emplace(place);
    d->flight->seek(along);
}

/// Turned on during a flight, what is left of it is a cut too.
void Engine::setCutsFlights(bool cuts) {
    d->cutsFlights = cuts;
    if (!cuts || !d->flight || d->flight->isCut) return;
    const Flight old = *d->flight;
    d->flight.reset();
    if (!old.isReturning()) {
        d->flight.emplace(old.place, true);
        d->flight->seek(1);
    } else if (old.next) {
        d->flight.emplace(*old.next, true);
    }
}

/// About what is on screen.
std::optional<QString> Engine::status() const {
    for (const Species s : d->layers) if (const auto words = d->track(s).status()) return words;
    return {};
}
/// About every layer in use.
std::vector<QString> Engine::statuses() const {
    std::vector<QString> all;
    for (const Species s : show::species(d->show)) if (const auto it = d->tracks.find(s); it != d->tracks.end()) if (const auto words = it->second->status()) all.push_back(*words);
    return all;
}

void Engine::setShow(Show show) {
    d->show = show;
    auto chosen = show::species(show);
    if (show != Show::Together) chosen = {std::ranges::find(chosen, d->layers[0]) != chosen.end() ? d->layers[0] : chosen[0]};
    d->wanted = chosen == d->layers ? std::nullopt : std::optional(chosen);
    forecastStatus.reset();
    if (d->wanted) d->prepareMotion(chosen, d->phase);
}

/// Turning it off takes effect at once. Turning it on waits for the loop to restart, like any other new data.
void Engine::setIncludesForecast(bool on) {
    if (on == d->includesForecast) return;
    d->includesForecast = on;
    const auto isShown = [this](Species s) { return std::ranges::find(d->layers, s) != d->layers.end(); };
    for (const auto &[s, t] : d->tracks) {
        t->includesForecast = on;
        if (const auto &days = t->pending() ? t->pending() : t->window()) t->offer({days->newest, {}});
        if (!on && !isShown(s)) t->dropForecast();
    }
    d->leaving = !on && window() && window()->run;
    // Before the last analysis field, only the length of the loop changes.
    if (d->leaving && d->phase * d->span() < 0.99) {
        d->keepingDate([this] { for (const Species s : d->layers) d->track(s).dropForecast(); });
        d->leaving = false;
    }
}

/// The run that will play from the next restart on.
std::optional<ForecastRun> Engine::nextRun() const {
    const auto next = d->layers.size() > 1 ? d->common(d->layers) : d->front().pending();
    return next ? next->run : std::nullopt;
}

/// Layers not chosen now, in the order of the menu.
std::vector<Species> Engine::others() const {
    const auto chosen = show::species(d->show);
    std::vector<Species> all;
    for (const Species s : species::all()) if (std::ranges::find(chosen, s) == chosen.end() && d->tracks.contains(s)) all.push_back(s);
    return all;
}

void Engine::offer(const FieldWindow &next, Species species) {
    const auto before = window();
    const double position = d->phase * d->span();
    const bool wasFilling = d->isFilling();
    if (!d->track(species).offer(next) || std::ranges::find(d->layers, species) == d->layers.end()) return;
    if (d->layers.size() > 1) {
        d->align();
        if (window() == before) return;
    }
    // During a first load the same field stays on screen, if the new days have it.
    if (wasFilling && before && window()) {
        const FieldWindow w = *window();
        const auto pair = before->bracket(d->phase);
        const int64_t i = w.oldest().distance(pair.a);
        const int n = w.intervals();
        if (i >= 2 && i < n - 2 && d->isHere(int(i), w)) {
            d->phase = (double(i) + pair.mix) / n;
            d->turned = turn(d->turned + position - d->phase * d->span());
            return;
        }
    }
    d->opacity = 0;
    // The loop restarts. The globe stays where it is.
    // While paused nothing moves on from the faded edge of the loop, so start just past it.
    d->phase = paused ? 0.01 / d->span() : 0;
    d->turned = turn(d->turned + position - d->phase * d->span());
    d->settle();
}

void Engine::seek(double phase) {
    d->phase = phase;
    d->lastTime.reset();
    d->opacity = 1;
}

/// From the menu, to a place in the loop. The globe stays where it is and the layer fades in there.
void Engine::jump(double place) {
    d->turned += (d->phase - place) * d->span();
    d->phase = place;
    d->opacity = d->waited = 0;
    d->settle();
    d->prepareMotion(d->layers, d->phase);
}
/// Just past the faded edge, so that a paused loop is not blank.
void Engine::jumpToStart() { jump(0.01 / d->span()); }
/// The last 24 hours of analysis. A forecast comes after them.
void Engine::jumpToNewestDay() {
    if (const auto w = window()) jump(double(FieldWindow::count - 1 - 8) / w->intervals());
}

/// Deletes a layer's data, forecasts included. Does nothing to a layer in use.
void Engine::remove(Species species) {
    for (const auto &used : {show::species(d->show), d->layers}) if (std::ranges::find(used, species) != used.end()) return;
    const QString folder = d->track(species).store->folder;
    const bool isGone = QDir(folder).removeRecursively();
    // Reads the folder again, whatever is left in it.
    d->add(species, std::make_shared<FieldStore>(species, folder));
    if (!isGone) throw std::runtime_error("Some files of " + species::name(species).toLower().toStdString() + " could not be removed");
}

Moment Engine::advance(double now) {
    // Hidden or asleep time does not count, so the loop resumes where it was.
    // A second screen may ask for a slightly earlier moment. Stepping back for it keeps both on time.
    const double gap = now - d->lastTime.value_or(now), elapsed = gap > 0.25 ? 1.0 / 60 : std::max(gap, -0.05);
    const bool isFirst = !d->lastTime;
    d->lastTime = now;
    // Left in a gap, as after an outage, the loop goes on from what is here.
    if (!paused && !d->wanted && d->opacity < 0.01 && d->isFilling()) d->settle();
    const auto eased = [&](double rate) { return 1 - std::exp(-std::max(elapsed, 0.0) * rate); };
    d->captions += ((d->wanted ? 0 : 1) - d->captions) * eased(8);
    if ((d->wanted || d->leaving) && (paused || (d->opacity < 0.01 && (!d->wanted || d->captions < 0.01)))) {
        const auto to = d->wanted.value_or(d->layers);
        d->keepingDate([&] { d->change(to); });
        d->wanted.reset();
        d->settle();
        d->opacity = paused ? 1 : 0;
    }
    if (paused) {
        d->captions = 1;
    } else {
        const double pace = d->pace(), before = d->phase;
        d->phase = std::max(d->phase + elapsed * pace / (secondsPerTurn() * d->span()), 0.0);
        if (!turnsGlobe) d->turned -= (d->phase - before) * d->span();
        else if (pace < 1) d->turned = turn(d->turned + elapsed * (1 - pace) / secondsPerTurn());
        if (d->phase >= 1) {
            d->phase -= 1;
            d->turned = turn(d->turned + d->span());
            if (!d->wanted) d->change(d->next());
        }
    }

    const auto w = window();
    double target = 0, gapFade = 1;
    bool isWaiting = d->isFilling();
    // With two layers, a field missing from one hides both.
    if (const auto pair = w ? d->drawable(*w, paused || isFirst) : std::nullopt) {
        isWaiting = false;
        if ((d->shown && d->shown->a == pair->a && !d->paths.empty()) || d->takeMotion(pair->a, *w, elapsed, isFirst)) target = !d->wanted && !d->leaving ? 1 : 0;
        d->shown = pair;
        // Before a field that is missing the picture is gone by the time of the last one, so it never stands under another date.
        // During a first load the loop waits there instead.
        const int i = int(w->oldest().distance(pair->a)) + 1;
        if (!paused && !isFirst && pair->b > pair->a && i < w->intervals() && !d->isHere(i, *w) && (!d->isFilling() || d->isPassable(i, *w)))
            gapFade = std::min((1 - pair->mix) * 2, 1.0);
    } else {
        d->shown.reset();
        d->paths.clear();
        d->opacity = 0;
    }
    // While paused there is one picture and no later frame to finish a fade.
    d->opacity = paused ? target : d->opacity + (target - d->opacity) * eased(d->wanted ? 8 : 2.5);

    double longitude = -150 - 360 * (d->phase * d->span() + d->turned);
    if (d->flight) {
        longitude = d->flight->advance(elapsed, longitude);
        if (d->flight->isOver()) {
            const auto next = d->flight->next;
            d->flight.reset();
            if (next) d->flight.emplace(*next, d->cutsFlights);
        }
    }

    // The last field is 30 days or more from the first, so fade between them instead of blending them.
    const double edge = std::min(d->phase, 1 - d->phase) * d->span() / 0.01, loopFade = std::clamp(edge, 0.0, 1.0);
    const bool isTwo = d->layers.size() > 1, isDated = w && !isWaiting;
    const auto at = isDated ? std::optional(w->shown(d->phase)) : std::nullopt;
    Moment m;
    m.species = d->layers[0];
    m.phase = d->phase;
    m.window = w;
    if (at && !(d->dated && d->dated->first == at->step)) d->dated = {at->step, at->step.label()};
    if (at) m.label = d->dated->second;
    m.longitude = longitude;
    if (d->flight) m.view = d->flight->view();
    m.saltOpacity = d->opacity * gapFade * loopFade * loopFade * (3 - 2 * loopFade);
    m.pair = d->shown;
    if (!d->paths.empty()) m.path = d->paths[0];
    if (isTwo) m.second = d->layers[1];
    if (d->paths.size() > 1) m.secondPath = d->paths[1];
    if (isTwo) m.top = species::sharedTop;
    if (at) m.run = at->run;
    m.captions = d->captions;
    m.isWaiting = isWaiting;
    if (!isWaiting) d->lit = w ? std::optional(w->date(d->phase)) : std::nullopt;
    const auto time = daylightChoice::time(daylight, d->lit, clock(), secondsPerDay, d->cutsFlights);
    m.sun = d->sunPath.follow(time ? std::optional(Sun::at(*time)) : std::nullopt, paused ? std::nullopt : std::optional(elapsed));
    m.loaded = d->loadedRanges();
    return m;
}
