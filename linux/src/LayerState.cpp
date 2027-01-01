#include "LayerState.h"
#include "FieldStore.h"
#include "Track.h"
#include <algorithm>

qint64 LayerState::downloadBytes(Species s) {
    return qint64(FieldWindow::count) * species::variable(s).split(',', Qt::SkipEmptyParts).size() * (FieldStore::fileSize * 2 + (SALT_COLUMNS + SALT_ROWS) * 8);
}

QString LayerState::size(qint64 bytes) {
    const double megabytes = bytes / 1e6;
    if (megabytes >= 1000) return QString::number(megabytes / 1000, 'f', 1) + " GB";
    const double step = megabytes >= 300 ? 50 : 5;
    return QString::number(std::max(qRound(megabytes / step) * int(step), 1)) + " MB";
}

LayerState::LayerState(Engine &engine, Show show, bool isLoading) {
    bool isWhole = true;
    for (Species s : show::species(show)) {
        const auto window = engine[s].window();
        const int missing = window ? int(engine.store(s).missing(*window).size()) : FieldWindow::count;
        all += FieldWindow::count;
        have += FieldWindow::count - missing;
        toGo += downloadBytes(s) / FieldWindow::count * missing;
        bytes += engine.store(s).bytesOnDisk();
        isWhole = isWhole && missing <= Track::holesAllowed;
        if (window && (!newest || window->newest.date() < newest->date())) newest = window->newest;
        if (engine[s].isFilling() && engine[s].problem && problem.isEmpty()) problem = *engine[s].problem;
    }
    kind = isWhole && newest ? Kind::Ready : isLoading ? (problem.isEmpty() ? Kind::Loading : Kind::Stopped) : have == 0 ? Kind::Absent : Kind::Partial;
}

QString LayerState::words() const {
    switch (kind) {
    case Kind::Absent: return "Not downloaded yet, about " + size(toGo);
    case Kind::Loading: return QString("Loading, %1 of %2 fields, about %3 to go").arg(have).arg(all).arg(size(toGo));
    case Kind::Partial: return QString("Partly downloaded, %1 of %2 fields, about %3 to go").arg(have).arg(all).arg(size(toGo));
    case Kind::Stopped: return problem;
    case Kind::Ready: return "Downloaded up to " + newest->dayLabel() + ", " + size(bytes) + " on disk";
    }
    return {};
}

std::optional<Show> nextShow(Engine &engine) {
    const auto &all = show::all();
    const size_t i = std::ranges::find(all, engine.show()) - all.begin();
    for (size_t n = 1; n < all.size(); n++) {
        const Show show = all[(i + n) % all.size()];
        const auto layers = show::species(show);
        if (show != Show::Turns && std::ranges::all_of(layers, [&](Species s) { return engine[s].isReady(); })) return show;
    }
    return {};
}
