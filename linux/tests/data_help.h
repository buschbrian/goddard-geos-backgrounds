#pragma once
#include "Engine.h"
#include "FieldStore.h"
#include "NASAFeed.h"
#include "Task.h"
#include "Track.h"
#include <QTemporaryDir>
#include <QTest>
#include <QtEndian>
#include <filesystem>
#include <functional>

using namespace Qt::StringLiterals;

inline QDateTime at(const QString &text) { return QDateTime::fromString(text, Qt::ISODate); }
inline const ModelStep step = *ModelStep::at(at(u"2026-12-15T13:30:00Z"_s));
/// The same hour on the layer's own time grid, and fields after it.
inline ModelStep own(Species s, int later = 0) { return {step.index + later, species::timeOffset(s)}; }

/// Waits for a task as the program does, in the event loop.
template <class T> T finish(Task<T> task) {
    while (!task.await_ready()) QCoreApplication::processEvents(QEventLoop::AllEvents | QEventLoop::WaitForMoreEvents);
    return task.await_resume();
}
template <class E> bool throws(const std::function<void()> &body) {
    try { body(); } catch (const E &) { return true; }
    return false;
}

inline QByteArray flat(float value) {
    const std::vector<_Float16> cells(SALT_CELLS, _Float16(value));
    return QByteArray(reinterpret_cast<const char *>(cells.data()), FieldStore::fileSize);
}
inline QByteArray halves(const std::vector<float> &values) {
    std::vector<_Float16> cells;
    for (const float v : values) cells.push_back(_Float16(v));
    return QByteArray(reinterpret_cast<const char *>(cells.data()), qsizetype(cells.size()) * 2);
}
inline float value(const uint16_t *field, int i) {
    _Float16 h;
    memcpy(&h, field + i, 2);
    return float(h);
}
inline float value(const QByteArray &field, int i) {
    _Float16 h;
    memcpy(&h, field.sliced(i * 2, 2).constData(), 2);
    return float(h);
}

/// Stored fields, given as fields after `step`. They share one file's space.
inline std::shared_ptr<FieldStore> stored(Species s, const QString &folder, const std::vector<int> &fields, float value = 0.1f) {
    auto store = std::make_shared<FieldStore>(s, folder + u'/' + species::folderName(s));
    if (fields.empty()) return store;
    store->save(flat(value), own(s, fields[0]));
    const auto path = [&](int k) { return std::filesystem::path(store->file({own(s, k), {}}).toStdString()); };
    for (size_t i = 1; i < fields.size(); ++i) std::filesystem::create_hard_link(path(fields[0]), path(fields[i]));
    return std::make_shared<FieldStore>(s, store->folder);
}
inline std::vector<int> range(int from, int to) {
    std::vector<int> all;
    for (int i = from; i <= to; ++i) all.push_back(i);
    return all;
}
/// A whole 30 days that end at `step`.
inline std::shared_ptr<FieldStore> filled(Species s, const QString &folder, float value = 0.1f) { return stored(s, folder, range(-239, 0), value); }

/// Where NASA's grid has its rows or columns.
inline std::vector<double> axis(bool isLongitude) {
    std::vector<double> all;
    for (int i = 0; i < (isLongitude ? SALT_COLUMNS : SALT_ROWS); ++i) all.push_back(isLongitude ? -180 + 0.3125 * i : -90 + 0.25 * i);
    return all;
}
/// Changes a part's latitudes or longitudes.
using Bent = std::function<void(int part, bool isLongitude, std::vector<double> &)>;

/// One grid for each variable, in the order given, as the server sends them. Values may differ by part.
inline QByteArray reply(const QStringList &names, double days, const std::function<float(int part, int cell)> &value, int latePart = -1, double late = 0, const Bent &bend = {}) {
    QByteArray d = "Dataset {\n";
    for (const QString &n : names) d += " Float32 " + n.toLatin1() + "[time = 1][lat = 721][lon = 1152];\n";
    d += "} x;\nData:\n";
    const auto put = [&d](auto v) { v = qToBigEndian(v); d.append(reinterpret_cast<const char *>(&v), sizeof v); };
    for (int part = 0; part < names.size(); ++part) {
        put(quint32(SALT_CELLS)); put(quint32(SALT_CELLS));
        std::vector<quint32> raw(SALT_CELLS);
        for (int i = 0; i < SALT_CELLS; ++i) raw[size_t(i)] = qToBigEndian(std::bit_cast<quint32>(value(part, i)));
        d.append(reinterpret_cast<const char *>(raw.data()), qsizetype(raw.size()) * 4);
        put(quint32(1)); put(quint32(1)); put(std::bit_cast<quint64>(days + (part == latePart ? late : 0)));
        for (const bool isLongitude : {false, true}) {
            auto places = axis(isLongitude);
            if (bend) bend(part, isLongitude, places);
            put(quint32(places.size())); put(quint32(places.size()));
            for (const double v : places) put(std::bit_cast<quint64>(v));
        }
    }
    return d;
}
/// One row, as the server sends it.
inline QByteArray strip(const QString &name, double days, float value, double latitude = 0) {
    QByteArray d = "Dataset {\n Float32 " + name.toLatin1() + "[time = 1][lat = 1][lon = 1152];\n} x;\nData:\n";
    const auto put = [&d](auto v) { v = qToBigEndian(v); d.append(reinterpret_cast<const char *>(&v), sizeof v); };
    put(quint32(SALT_COLUMNS)); put(quint32(SALT_COLUMNS));
    for (int i = 0; i < SALT_COLUMNS; ++i) put(std::bit_cast<quint32>(value));
    for (const double one : {days, latitude}) { put(quint32(1)); put(quint32(1)); put(std::bit_cast<quint64>(one)); }
    put(quint32(SALT_COLUMNS)); put(quint32(SALT_COLUMNS));
    for (const double v : axis(true)) put(std::bit_cast<quint64>(v));
    return d;
}
inline QString das(const QString &start, int size) {
    return u"Attributes {\n    time {\n        String grads_size \"%1\";\n        String grads_min \"%2\";\n        String grads_step \"180mn\";\n    }\n}"_s.arg(size).arg(start);
}
