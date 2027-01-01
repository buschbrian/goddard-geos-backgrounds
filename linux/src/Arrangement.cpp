#include "Arrangement.h"

namespace {
struct Words { const char *raw, *name; };
constexpr Words panels[] = {{"dataset", "Dataset"}, {"date", "Date and Maximum"}, {"legend", "Legend"}, {"numbers", "Global Numbers"},
                            {"chart", "30-Day Chart"}, {"timeline", "Timeline"}, {"method", "How It Is Made"}, {"sources", "Sources"}};
constexpr Words subjects[] = {{"global", "Global Mean"}, {"home", "Home City"}};
constexpr Words rows[] = {{"top", "Dataset and Date"}, {"middle", "Legend and Numbers"}, {"bottom", "Sources and Timeline"}};
struct Size { const char *raw, *name; double factor; };
constexpr Size texts[] = {{"small", "Small", 0.8}, {"standard", "Standard", 1}, {"large", "Large", 1.2}};
constexpr Size globes[] = {{"small", "Small", 0.7}, {"medium", "Medium", 0.85}, {"full", "Full", 1}};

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

const std::vector<TextSize> &textSize::all() {
    static const std::vector<TextSize> list{TextSize::Small, TextSize::Standard, TextSize::Large};
    return list;
}
QString textSize::raw(TextSize t) { return QString::fromLatin1(texts[int(t)].raw); }
QString textSize::name(TextSize t) { return QString::fromLatin1(texts[int(t)].name); }
double textSize::factor(TextSize t) { return texts[int(t)].factor; }
std::optional<TextSize> textSize::named(const QString &raw) { return find(all(), raw, textSize::raw); }

const std::vector<ChartSubject> &chartSubject::all() {
    static const std::vector<ChartSubject> list{ChartSubject::Global, ChartSubject::Home};
    return list;
}
QString chartSubject::raw(ChartSubject c) { return QString::fromLatin1(subjects[int(c)].raw); }
QString chartSubject::name(ChartSubject c) { return QString::fromLatin1(subjects[int(c)].name); }
std::optional<ChartSubject> chartSubject::named(const QString &raw) { return find(all(), raw, chartSubject::raw); }

const std::vector<GlobeSize> &globeSize::all() {
    static const std::vector<GlobeSize> list{GlobeSize::Small, GlobeSize::Medium, GlobeSize::Full};
    return list;
}
QString globeSize::raw(GlobeSize g) { return QString::fromLatin1(globes[int(g)].raw); }
QString globeSize::name(GlobeSize g) { return QString::fromLatin1(globes[int(g)].name); }
double globeSize::factor(GlobeSize g) { return globes[int(g)].factor; }
std::optional<GlobeSize> globeSize::named(const QString &raw) { return find(all(), raw, globeSize::raw); }
