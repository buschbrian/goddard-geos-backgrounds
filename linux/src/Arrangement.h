#pragma once
// Port of Arrangement.swift, without the settings: which panels are shown, and which rows have their sides the other way around.
#include <QString>
#include <optional>
#include <set>
#include <vector>

/// The parts of the words beside the globe that can be turned off one by one.
enum class Panel { Dataset, Date, Legend, Numbers, Chart, Timeline, Method, Sources };
namespace panel {
const std::vector<Panel> &all();     // in the order of the menu
QString raw(Panel);                  // command and settings name
QString name(Panel);
std::optional<Panel> named(const QString &raw);
}

/// The two sides of each row have the same size, so they can change places and never overlap.
enum class Row { Top, Middle, Bottom };
namespace row {
const std::vector<Row> &all();
QString raw(Row);
QString name(Row);
std::optional<Row> named(const QString &raw);
}

struct Arrangement {
    std::set<Panel> hidden;
    std::set<Row> swapped;
    bool operator==(const Arrangement &) const = default;
};
