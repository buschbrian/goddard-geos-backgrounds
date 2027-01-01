#pragma once
// Port of FieldStore.swift. Same files on disk, so a folder from a Mac can be read here.
#include "Engine.h"
#include <QDateTime>
#include <QDir>
#include <QSet>

class FieldStore {
public:
    static constexpr qint64 fileSize = qint64(SALT_CELLS) * 2;
    /// The folder is made if it is not there. Throws std::runtime_error if that fails.
    FieldStore(Species, const QString &folder);
    ~FieldStore();
    /// $XDG_DATA_HOME/goddard-geos-backgrounds/<folderName>
    static QString defaultFolder(Species);

    const Species species;
    const QString folder;
    const QSet<ModelStep> &available() const;
    bool has(const FieldID &) const;
    Halves field(const FieldID &) const;         // null if it is not here
    QString file(const FieldID &) const;
    FieldStore *forecast(const ForecastRun &) const;
    FieldWindow withForecast(const FieldWindow &) const;
    std::vector<ForecastRun> runs(const ModelStep &after) const;
    void save(const QByteArray &field, const ModelStep &);
    std::vector<ModelStep> missing(const FieldWindow &) const;
    std::optional<FieldWindow> bestWindow() const;
    void prune(const ModelStep &before, const std::optional<FieldWindow> &except = {});
    void pruneForecasts(const FieldWindow &);
    void pruneForecasts(const std::vector<ForecastRun> &keeping);
    QDateTime lastShown() const;
    bool wasShown() const;
    void markShown();

private:
    struct Private;
    std::unique_ptr<Private> d;
};
