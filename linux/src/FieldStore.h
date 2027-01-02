#pragma once
// Port of FieldStore.swift. Same files on disk, so a folder from a Mac can be read here.
#include "Engine.h"
#include <QDateTime>
#include <QDir>
#include <QSet>
#include <functional>
#include <stdexcept>

struct SaveError : std::runtime_error {
    bool isFull;
    SaveError(const std::string &what, bool isFull) : std::runtime_error(what), isFull(isFull) {}
};

class FieldStore {
public:
    static constexpr qint64 fileSize = qint64(SALT_CELLS) * 2;
    /// The folder is made if it is not there. Throws std::runtime_error if that fails.
    /// Read only is for pictures of someone's own folder: nothing in it is made, changed or deleted.
    FieldStore(Species, const QString &folder, bool isReadOnly = false);
    ~FieldStore();
    /// $XDG_DATA_HOME/geos-visualization-background/<folderName>
    static QString defaultFolder(Species);

    const Species species;
    const QString folder;
    const QSet<ModelStep> &available() const;
    bool has(const FieldID &) const;
    /// Null if it is not here. One that is gone or damaged is given up, so that it is downloaded again.
    Halves field(const FieldID &) const;
    /// Told of a field that was here and is gone or damaged, so that nothing worked out from it stays.
    std::function<void(const FieldID &)> onLoss;
    /// Looks at the file again after something else could not read it, and gives the field up if it is gone or damaged, though it may still be open here.
    void recheck(const FieldID &);
    /// The stored fields of a window, its forecast included, and a number that changes as more arrive.
    std::vector<FieldID> stored(const FieldWindow &) const;
    qsizetype countIn(const FieldWindow &) const;
    /// Leaves out fields far newer than any NASA has, which only a wrong file name can give. They stay on disk.
    void ignoreAfter(const ModelStep &newest);
    QString file(const FieldID &) const;
    /// Null if its folder cannot be made or is a link.
    FieldStore *forecast(const ForecastRun &) const;
    FieldWindow withForecast(const FieldWindow &) const;
    std::vector<ForecastRun> runs(const ModelStep &after) const;
    /// Atomic. Throws SaveError.
    void save(const QByteArray &field, const ModelStep &);
    std::vector<ModelStep> missing(const FieldWindow &) const;
    std::optional<FieldWindow> bestWindow() const;
    void prune(const ModelStep &before, const std::optional<FieldWindow> &except = {});
    void pruneForecasts(const FieldWindow &);
    void pruneForecasts(const std::vector<ForecastRun> &keeping);
    QDateTime lastShown() const;
    bool wasShown() const;
    void markShown();
    qint64 bytesOnDisk() const;                  // forecasts included

    static std::optional<ModelStep> step(const QString &fileName, int offset = ModelStep::seconds / 2);
    /// From the packed file beside this one, or this one, memory-mapped. Null unless it is a whole field with values the layer can have. Any thread may call it.
    static Halves read(const QString &path, Species);

private:
    struct Private;
    std::unique_ptr<Private> d;
};
