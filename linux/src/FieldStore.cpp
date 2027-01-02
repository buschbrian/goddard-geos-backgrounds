#include "FieldStore.h"
#include "Track.h"
#include <QDirIterator>
#include <QFileInfo>
#include <QRegularExpression>
#include <QStandardPaths>
#include <QTemporaryFile>
#include <QTimeZone>
#include <algorithm>
#include <cstdio>
#include <deque>
#include <fcntl.h>
#include <map>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

using namespace Qt::StringLiterals;

static const auto shownMark = u"/last-shown"_s;

struct FieldStore::Private {
    Species species;
    QString folder;
    QSet<ModelStep> available;
    std::map<ForecastRun, std::unique_ptr<FieldStore>> forecasts;
    std::deque<std::pair<ModelStep, Halves>> open;

    bool isReadOnly;

    void close(const ModelStep &step) { std::erase_if(open, [&](const auto &known) { return known.first == step; }); }
    QString runsFolder() const { return folder + u"/forecast"_s; }
    QString folderOf(const ForecastRun &run) const { return runsFolder() + u'/' + run.name(); }
    /// A link leads to someone else's folder, where nothing may be saved or deleted.
    bool isLinked(const QString &path) const { return !isReadOnly && QFileInfo(path).isSymLink(); }
    /// Newest first.
    std::vector<ForecastRun> runs() const {
        std::vector<ForecastRun> all;
        if (isLinked(runsFolder())) return all;
        for (const QString &name : QDir(runsFolder()).entryList(QDir::Dirs | QDir::NoDotAndDotDot)) {
            if (const auto run = ForecastRun::named(name); run && !isLinked(folderOf(*run))) all.push_back(*run);
        }
        std::ranges::sort(all, std::greater());
        return all;
    }
    void removeRun(const ForecastRun &run) {
        forecasts.erase(run);
        QDir(folderOf(run)).removeRecursively();
    }
};

FieldStore::FieldStore(Species s, const QString &path, bool isReadOnly) : species(s), folder(path), d(new Private{s, path, {}, {}, {}, isReadOnly}) {
    if (!isReadOnly && !QDir().mkpath(path)) throw std::runtime_error("The folder for " + species::name(s).toLower().toStdString() + " could not be made");
    // Only the names that this program and the Mac app give.
    static const QRegularExpression part(u"^(\\d{8}_\\d{4}\\.f16z?|last-shown)\\.sb-"_s);
    const QDateTime old = QDateTime::currentDateTimeUtc().addSecs(-3600);
    for (const QFileInfo &file : QDir(path).entryInfoList(QDir::Files)) {
        const QString name = file.fileName();
        // What was being saved when the program was stopped. Another copy of it may be saving one from just now.
        if (part.match(name).hasMatch()) {
            if (!isReadOnly && !file.isSymLink() && file.lastModified() < old) QFile::remove(file.filePath());
            continue;
        }
        const bool isPacked = name.endsWith(u".f16z"_s);
        const auto step = FieldStore::step(isPacked ? name.chopped(1) : name, species::timeOffset(s));
        if (step && (isPacked ? file.size() > SALT_PACKED_HEADER && file.size() < fileSize : file.size() == fileSize)) d->available.insert(*step);
    }
}
FieldStore::~FieldStore() = default;

QString FieldStore::defaultFolder(Species s) {
    return QStandardPaths::writableLocation(QStandardPaths::GenericDataLocation) + u"/geos-visualization-background/"_s + species::folderName(s);
}

const QSet<ModelStep> &FieldStore::available() const { return d->available; }

/// Each run is a store of its own, in its own folder, so a forecast can never replace an analysis.
FieldStore *FieldStore::forecast(const ForecastRun &run) const {
    if (const auto known = d->forecasts.find(run); known != d->forecasts.end()) return known->second.get();
    if (d->isLinked(d->runsFolder()) || d->isLinked(d->folderOf(run))) return nullptr;
    try {
        auto &made = d->forecasts[run] = std::make_unique<FieldStore>(species, d->folderOf(run), d->isReadOnly);
        made->onLoss = [this, run](const FieldID &id) { if (onLoss) onLoss({id.step, run}); };
        return made.get();
    } catch (const std::runtime_error &) {
        d->forecasts.erase(run);
        return nullptr;
    }
}

bool FieldStore::has(const FieldID &id) const {
    const FieldStore *holder = id.run ? forecast(*id.run) : this;
    return holder && holder->d->available.contains(id.step);
}
QString FieldStore::file(const FieldID &id) const {
    return (id.run ? d->folderOf(*id.run) : folder) + u'/' + id.step.fileName();
}

/// Kept open while it is one of the last few used.
Halves FieldStore::field(const FieldID &id) const {
    if (id.run) {
        const FieldStore *holder = forecast(*id.run);
        return holder ? holder->field({id.step, {}}) : nullptr;
    }
    const auto known = std::ranges::find(d->open, id.step, &std::pair<ModelStep, Halves>::first);
    if (known != d->open.end()) return known->second;
    if (!d->available.contains(id.step)) return nullptr;
    Halves data = read(file(id), species);
    if (!data) {
        d->available.remove(id.step);
        if (onLoss) onLoss(id);
        return nullptr;
    }
    d->open.emplace_back(id.step, data);
    if (d->open.size() > 6) d->open.pop_front();
    return data;
}

void FieldStore::recheck(const FieldID &id) {
    if (FieldStore *holder = id.run ? forecast(*id.run) : this) {
        holder->d->close(id.step);
        holder->field({id.step, {}});
    }
}

std::vector<FieldID> FieldStore::stored(const FieldWindow &window) const {
    std::vector<FieldID> all;
    for (ModelStep s = window.oldest(); s <= window.last(); s = s.advanced(1)) if (has(window.id(s))) all.push_back(window.id(s));
    return all;
}
qsizetype FieldStore::countIn(const FieldWindow &window) const {
    const FieldStore *run = window.run ? forecast(*window.run) : nullptr;
    return d->available.size() + (run ? run->available().size() : 0);
}

void FieldStore::ignoreAfter(const ModelStep &newest) { d->available.removeIf([&](const ModelStep &s) { return s > newest; }); }

/// A field that the Mac app has packed, in a file beside the plain one's place whose name ends in z.
static QString packedFile(const QString &path) { return path + u'z'; }
static Halves readPacked(const QString &path) {
    QFile file(packedFile(path));
    if (!file.open(QIODevice::ReadOnly) || file.size() >= FieldStore::fileSize) return nullptr;
    const QByteArray bytes = file.readAll();
    auto cells = std::make_unique_for_overwrite<uint16_t[]>(SALT_CELLS);
    if (!salt_unpack(reinterpret_cast<const uint8_t *>(bytes.constData()), size_t(bytes.size()), cells.get())) return nullptr;
    return Halves(cells.release(), [](const uint16_t *p) { delete[] p; });
}
static Halves readPlain(const QString &path) {
    constexpr auto fileSize = FieldStore::fileSize;
    const int file = ::open(QFile::encodeName(path).constData(), O_RDONLY | O_CLOEXEC);
    if (file < 0) return nullptr;
    struct stat info;
    void *bytes = fstat(file, &info) == 0 && info.st_size == fileSize ? mmap(nullptr, size_t(fileSize), PROT_READ, MAP_PRIVATE, file, 0) : MAP_FAILED;
    ::close(file);
    if (bytes == MAP_FAILED) return nullptr;
    return Halves(static_cast<const uint16_t *>(bytes), [](const uint16_t *p) { munmap(const_cast<uint16_t *>(p), size_t(fileSize)); });
}
Halves FieldStore::read(const QString &path, Species species) {
    for (const auto look : {readPacked, readPlain}) {
        if (const Halves field = look(path); field && salt_field_is_valid(species::core(species), field.get())) return field;
    }
    return nullptr;
}

/// The window with the newest run that carries on from it. Without one that meets the analysis, there is no forecast.
FieldWindow FieldStore::withForecast(const FieldWindow &window) const {
    const auto all = runs(window.newest);
    return {window.newest, all.empty() ? std::nullopt : std::optional(all.front())};
}

/// Every run that carries on from this analysis field, newest first.
std::vector<ForecastRun> FieldStore::runs(const ModelStep &newest) const {
    if (!species::hasForecast(species)) return {};
    auto all = d->runs();
    std::erase_if(all, [&](const ForecastRun &run) {
        const FieldWindow window{newest, run};
        const auto fields = window.forecast();
        return run.first > newest.advanced(1) || !has(window.id(newest)) || !has(fields[0])
            || std::ranges::count_if(fields, [&](const FieldID &id) { return !has(id); }) > Track::holesAllowed
            || !field(window.id(newest)) || !field(fields[0]);
    });
    return all;
}

/// Clears runs older than the one shown, runs that end too soon to be shown again, and hours that have an analysis.
void FieldStore::pruneForecasts(const FieldWindow &window) {
    if (d->isReadOnly) return;
    for (const ForecastRun &run : d->runs()) {
        if (run < window.run.value_or(run) || run.first < window.newest.advanced(-FieldWindow::forecastCount)) {
            d->removeRun(run);
        } else if (FieldStore *fields = forecast(run)) {
            fields->prune(window.newest.advanced(1));
        }
    }
}

/// While the loop cannot restart, only the runs in use and the two newest stay. Two, because a layer shown beside this one may be a run behind.
void FieldStore::pruneForecasts(const std::vector<ForecastRun> &used) {
    if (d->isReadOnly) return;
    const auto all = d->runs();
    for (size_t i = 2; i < all.size(); ++i) {
        if (std::ranges::find(used, all[i]) == used.end()) d->removeRun(all[i]);
    }
}

std::optional<ModelStep> FieldStore::step(const QString &name, int offset) {
    if (name.size() != 17 || name[8] != u'_' || !name.endsWith(u".f16"_s)) return {};
    for (const int i : {0, 1, 2, 3, 4, 5, 6, 7, 9, 10, 11, 12}) if (name[i] < u'0' || name[i] > u'9') return {};
    const auto number = [&](int at, int length) { return QStringView(name).sliced(at, length).toInt(); };
    const QDate day(number(0, 4), number(4, 2), number(6, 2));
    const QTime time(number(9, 2), number(11, 2));
    if (!day.isValid() || !time.isValid()) return {};
    return ModelStep::at(QDateTime(day, time, QTimeZone::UTC), offset);
}

void FieldStore::save(const QByteArray &field, const ModelStep &step) {
    Q_ASSERT(field.size() == fileSize);
    const QString path = folder + u'/' + step.fileName();
    QTemporaryFile part(path + u".sb-XXXXXX"_s);
    // The name makes the file a real one before it is renamed.
    const bool isWritten = part.open() && !part.fileName().isEmpty() && part.write(field) == field.size() && part.flush();
    if (!isWritten) throw SaveError(part.errorString().toStdString(), part.isOpen() && part.error() == QFileDevice::ResourceError);
    // Whole on disk under another name before the packed file goes, which goes first because it is read before a plain one.
    QFile::remove(packedFile(path));
    if (std::rename(QFile::encodeName(part.fileName()).constData(), QFile::encodeName(path).constData()) != 0) {
        throw SaveError("The file could not be renamed", false);
    }
    part.setAutoRemove(false);
    d->available.insert(step);
    d->close(step);
}

/// When this layer was last on screen. One without the mark yet counts from now.
QDateTime FieldStore::lastShown() const {
    const QFileInfo mark(folder + shownMark);
    if (mark.exists()) return mark.lastModified();
    const_cast<FieldStore *>(this)->markShown();
    return QDateTime::currentDateTimeUtc();
}
/// Chosen at some time, even if nothing of it is here yet.
bool FieldStore::wasShown() const { return QFileInfo::exists(folder + shownMark); }
void FieldStore::markShown() {
    if (d->isReadOnly) return;
    // Made anew, so that its date changes, and put in its place, so that a link there is not followed.
    QTemporaryFile mark(folder + shownMark + u".sb-XXXXXX"_s);
    if (mark.open() && std::rename(QFile::encodeName(mark.fileName()).constData(), QFile::encodeName(folder + shownMark).constData()) == 0) mark.setAutoRemove(false);
}

qint64 FieldStore::bytesOnDisk() const {
    qint64 sum = 0;
    for (QDirIterator files(folder, QDir::Files | QDir::Hidden, QDirIterator::Subdirectories); files.hasNext();) sum += files.nextFileInfo().size();
    return sum;
}

std::vector<ModelStep> FieldStore::missing(const FieldWindow &window) const {
    std::vector<ModelStep> all;
    for (ModelStep s = window.oldest(); s <= window.newest; s = s.advanced(1)) {
        if (!d->available.contains(s)) all.push_back(s);
    }
    return all;
}

void FieldStore::prune(const ModelStep &before, const std::optional<FieldWindow> &shown) {
    if (d->isReadOnly) return;
    d->available.removeIf([&](const ModelStep &old) {
        if (old >= before || (shown && old >= shown->oldest() && old <= shown->newest)) return false;
        const QString path = folder + u'/' + old.fileName();
        QFile::remove(path);
        QFile::remove(packedFile(path));
        return true;
    });
}

/// The newest unbroken 30 days on disk, else the 30 days ending at the newest field.
std::optional<FieldWindow> FieldStore::bestWindow() const {
    if (d->available.isEmpty()) return {};
    std::vector<ModelStep> all(d->available.begin(), d->available.end());
    std::ranges::sort(all);
    for (size_t i = all.size(); i >= size_t(FieldWindow::count); --i) {
        // Without a repeat or a gap, 240 fields span 239 steps.
        if (all[i - FieldWindow::count].distance(all[i - 1]) == FieldWindow::count - 1) return FieldWindow{all[i - 1], {}};
    }
    return FieldWindow{all.back(), {}};
}
