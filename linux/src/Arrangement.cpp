#include "Arrangement.h"

namespace {
struct Words { const char *raw, *name; };
constexpr Words panels[] = {{"dataset", "Dataset"}, {"date", "Date and Maximum"}, {"legend", "Legend"}, {"numbers", "Global Numbers"},
                            {"chart", "30-Day Chart"}, {"timeline", "Timeline"}, {"method", "How It Is Made"}, {"sources", "Sources"}};
constexpr Words rows[] = {{"top", "Dataset and Date"}, {"middle", "Legend and Numbers"}, {"bottom", "Sources and Timeline"}};

template <class T> std::optional<T> find(const std::vector<T> &all, const QString &raw, QString (*of)(T)) {
    for (T value : all)
        if (of(value) == raw) return value;
    return std::nullopt;
}
}

const std::vector<Panel> &panel::all() {
    static const std::vector<Panel> list{Panel::Dataset, Panel::Date, Panel::Legend, Panel::Numbers,
                                         Panel::Chart, Panel::Timeline, Panel::Method, Panel::Sources};
    return list;
}
QString panel::raw(Panel p) { return QString::fromLatin1(panels[int(p)].raw); }
QString panel::name(Panel p) { return QString::fromLatin1(panels[int(p)].name); }
std::optional<Panel> panel::named(const QString &raw) { return find(all(), raw, panel::raw); }

const std::vector<Row> &row::all() {
    static const std::vector<Row> list{Row::Top, Row::Middle, Row::Bottom};
    return list;
}
QString row::raw(Row r) { return QString::fromLatin1(rows[int(r)].raw); }
QString row::name(Row r) { return QString::fromLatin1(rows[int(r)].name); }
std::optional<Row> row::named(const QString &raw) { return find(all(), raw, row::raw); }
