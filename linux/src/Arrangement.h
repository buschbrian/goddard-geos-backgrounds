#pragma once
// Port of Arrangement.swift, without the settings: which panels are shown, which rows are swapped, and the sizes.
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

/// How large the words beside the globe and the names on it are. Standard is as large as the room beside a full globe allows.
enum class TextSize { Small, Standard, Large };
namespace textSize {
const std::vector<TextSize> &all();
QString raw(TextSize);
QString name(TextSize);
double factor(TextSize);
std::optional<TextSize> named(const QString &raw);
}

enum class GlobeSize { Small, Medium, Full };
namespace globeSize {
const std::vector<GlobeSize> &all();
QString raw(GlobeSize);
QString name(GlobeSize);
double factor(GlobeSize);
std::optional<GlobeSize> named(const QString &raw);
}

/// What the 30-day chart draws once a home city is set.
enum class ChartSubject { Global, Home };
namespace chartSubject {
const std::vector<ChartSubject> &all();
QString raw(ChartSubject);
QString name(ChartSubject);
std::optional<ChartSubject> named(const QString &raw);
}

/// Which panels are shown, which rows have their sides the other way around, and how large everything is.
struct Arrangement {
    std::set<Panel> hidden = {};
    std::set<Row> swapped = {};
    TextSize text = TextSize::Standard;
    GlobeSize globe = GlobeSize::Full;
    ChartSubject chart = ChartSubject::Home;
    bool operator==(const Arrangement &) const = default;
};
