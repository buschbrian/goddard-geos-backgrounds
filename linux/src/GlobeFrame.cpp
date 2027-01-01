#include "GlobeFrame.h"
#include "FieldStore.h"
#include <cmath>

static GlobeLayer layerOf(const Moment &moment, FieldStore &store, const std::optional<Path> &path) {
    GlobeLayer layer;
    layer.kind = species::core(store.species);
    if (!moment.pair) return layer;
    const auto &[a, b, mix] = *moment.pair;
    const FieldWindow window = moment.window.value_or(FieldWindow{b, {}});
    layer.a = store.field(window.id(a));
    layer.b = store.field(window.id(b));
    layer.idA = window.id(a).number();
    layer.idB = window.id(b).number();
    layer.idAcross = window.pair(a).number();
    layer.idBefore = window.pair(a.advanced(-1)).number();
    layer.idAfter = window.pair(b).number();
    if (path) {
        layer.before = path->before;
        layer.across = path->across;
        layer.after = path->after;
    }
    return layer;
}

GlobeFrame GlobeFrame::of(const ScreenState &state) {
    const Moment &moment = state.moment;
    GlobeFrame f;
    f.look = state.look;
    f.scale = state.scale;
    f.size = QSize(int(std::lround(state.size.width() * state.scale)), int(std::lround(state.size.height() * state.scale)));
    f.centerX = float(state.center.x() * state.scale);
    f.centerY = float(state.center.y() * state.scale);
    f.radius = float(state.radius * state.scale);
    f.longitude = float(std::fmod(moment.longitude, 360));
    f.latitude = state.look.latitude();
    if (const auto &view = moment.view) {
        f.latitude = float(view->latitude(f.latitude));
        f.zoom = float(view->zoom);
    }
    f.borderWidth = state.showsBorders ? float(0.6 * state.scale) : 0;
    f.top = moment.top.value_or(0);
    f.saltOpacity = float(moment.saltOpacity);
    f.sun = moment.sun;
    if (moment.pair) f.mix = float(moment.pair->mix);
    if (!state.engine) return f;
    f.first = layerOf(moment, state.engine->store(moment.species), moment.path);
    if (moment.second) f.second = layerOf(moment, state.engine->store(*moment.second), moment.secondPath);
    return f;
}

QRect GlobeFrame::drawn() const {
    const float r = radius * 1.25f;
    const QPoint from(int(std::floor(centerX - r)), int(std::floor(centerY - r)));
    const QPoint to(int(std::ceil(centerX + r)), int(std::ceil(centerY + r)));
    return QRect(from, QSize(to.x() - from.x(), to.y() - from.y())).intersected(QRect(QPoint(), size));
}
