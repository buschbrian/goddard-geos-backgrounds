#include "PlacesItem.h"
#include "Engine.h"
#include <QHash>
#include <QQuickWindow>
#include <QSGImageNode>
#include <cmath>
#include <limits>

static constexpr double citySize = 13, eventSize = 14, ringRadius = 6;
// A weight above the Mac's medium and semibold: Inter's is drawn lighter than the system typeface there.

PlacesItem::PlacesItem(QQuickItem *parent)
    : QQuickItem(parent), cityArt(citySize, QFont::DemiBold), homeArt(citySize + 2, QFont::Bold, true), noteArt(citySize, QFont::DemiBold, true, true), eventArt(eventSize, QFont::Bold), headingArt(12, QFont::DemiBold),
      creditArt(Layout::text, QFont::Normal),
      eventNames({[this](const QString &name) { return eventArt.width(name); }, eventArt.height()})
{
    setFlag(ItemHasContents);
    listCities({}, CityDensity::Standard);
    clock.start();
}

void PlacesItem::listCities(std::vector<Place> mine, CityDensity cities)
{
    own = std::move(mine);
    density = cities;
    names = {};
    names.cities = citiesWith(own, density);
    for (const City &city : names.cities) names.widths.push_back((city.place.isHome ? homeArt : cityArt).width(city.place.name));
    names.height = cityArt.height();
    names.homeHeight = homeArt.height();
    names.isCrowded = cityDensity::isCrowded(density);
    ++cityVersion;
}

void PlacesItem::setEvents(std::optional<std::vector<NaturalEvent>> events)
{
    showsEvents = events.has_value();
    if (events) eventNames.setEvents(std::move(*events));
    ++list;
}

std::vector<Shown> PlacesItem::events() const
{
    return showsEvents ? eventNames.shown() : std::vector<Shown>{};
}

std::vector<PlacesItem::Line> PlacesItem::credit() const
{
    std::vector<Line> lines;
    for (const Sprite &s : sprites)
        if (s.kind >= Kind::Heading) lines.push_back({s.text, s.at, s.kind >= Kind::HeadingRight});
    return lines;
}

void PlacesItem::setState(const ScreenState &state)
{
    if (state.ownCities != own || state.cities != density) listCities(state.ownCities, state.cities);
    const Moment &moment = state.moment;
    const auto &view = moment.view;
    const auto home = state.showsPlaces && state.showsHomeValue && state.engine ? state.home() : std::nullopt;
    const auto note = home ? homeNote(*state.engine, moment, *home) : std::nullopt;
    const double secondsPerDay = !state.engine ? 8 : state.engine->paused ? std::numeric_limits<double>::infinity() : state.engine->secondsPerDay;
    const Inputs inputs{moment.longitude, moment.phase, std::min(moment.saltOpacity, moment.captions), state.radius, state.scale, secondsPerDay,
                        moment.isWaiting, state.showsPlaces, state.showsPanels, state.isStill,
                        moment.window, moment.layers(), state.look, state.center, state.size, state.free, list, cityVersion, state.arrangement, view, note};
    if (last == inputs && (!showsEvents || eventNames.isSettled()) && (state.isStill || names.isSettled())) return;
    if (!last || last->size != state.size || last->free != state.free || last->arrangement != inputs.arrangement)
        layout = Layout(state.size, state.free, state.arrangement);
    const bool isNewCredit = !last || last->list != inputs.list || last->layers != inputs.layers;
    last = inputs;

    const double zoom = layout.zoom, radius = state.radius / zoom, latitude = state.look.latitude();
    const QPointF center = state.center / zoom;
    std::vector<Sprite> next;
    const std::optional<double> time = state.isStill ? std::nullopt : std::optional(state.time.value_or(clock.nsecsElapsed() / 1e9));
    std::vector<Shown> reported;
    names.center = center;
    names.radius = radius;
    names.tilt = latitude;
    names.note = note ? std::optional(NoteSize{noteArt.width(note->text), noteArt.width(note->widest), noteArt.height()}) : std::nullopt;
    if (showsEvents) {
        eventNames.update(moment, latitude, center, radius, time, secondsPerDay, state.showsPlaces ? names.kept(view) : std::nullopt);
        reported = eventNames.shown();
    }
    // Events are placed first, and cities give way to them.
    shownCities = state.showsPlaces ? names.place(moment.longitude, view, reported, time) : std::vector<Shown>{};
    // On a visit that fades instead of moving, the words beside the globe stay.
    const double whole = view ? view->opacity : 1;
    for (const Shown &city : shownCities) {
        const double opacity = city.opacity * whole;
        next.push_back({Kind::CityDot, city.name, city.anchor, opacity, city.city});
        if (!city.hasNote) {
            next.push_back({Kind::CityName, city.name, city.box.center(), opacity, city.city});
            continue;
        }
        // Each line slides across its dot as one alone would.
        const auto middle = [&](double line) { return city.anchor.x() - line * (city.anchor.x() - center.x()) / radius / 2; };
        next.push_back({Kind::CityName, city.name, {middle(names.widths[city.city]), city.box.top() + homeArt.height() / 2}, opacity, city.city});
        next.push_back({Kind::Note, note->text, {middle(names.note->width), city.box.bottom() - noteArt.height() / 2}, opacity * note->strength});
    }
    for (const Shown &event : reported) {
        next.push_back({Kind::Ring, event.name, event.anchor, event.opacity * whole});
        next.push_back({Kind::EventName, event.name, event.box.center(), event.opacity * whole});
    }
    // The credit for the events stays when the panels go. It may reach a little into the clear space beside its column.
    if (showsEvents) {
        if (isNewCredit)
            eventCredit = eventfeed::credit(eventNames.ofTheLayers(), [this](const QString &text) { return creditArt.width(text) + 1 <= Layout::labelWidth + 4; });
        // With the full credit: the last line of how it is made, or a block above the sources. Without it: over the short credit,
        // or, on a small screen, over the date and level with the word Forecast.
        const bool panels = state.showsPanels || moment.isWaiting, isFull = panels && layout.hasFullCredit();
        const QRectF block = layout.sources.value_or(layout.timeline);
        const double ppp = state.scale * zoom;
        // Layout::lowerLine(4) down from the top of how it is made, as Panels puts its lines.
        const double y = isFull && layout.flanks ? std::round(layout.method->top() * ppp) / ppp + Layout::lowerLine(4)
                         : isFull                  ? block.top() - 18
                         : panels && !layout.sources ? block.top() - 22
                                                     : layout.creditLine() - 16;
        const bool isLeft = layout.isOnLeft(block);
        const double x = isLeft ? block.left() : block.right();
        next.push_back({isLeft ? Kind::Credit : Kind::CreditRight, eventCredit, {x, y}, 1});
        if (isFull && !layout.flanks) next.push_back({isLeft ? Kind::Heading : Kind::HeadingRight, "EVENTS", {x, y - 21}, 1});
    }

    if (next == sprites && look == state.look && scale == state.scale) return;
    sprites = std::move(next);
    look = state.look;
    scale = state.scale;
    update();
}

QImage PlacesItem::picture(const Sprite &sprite, double ppp) const
{
    switch (sprite.kind) {
    case Kind::CityName: return (names.cities[sprite.city].place.isHome ? homeArt : cityArt).name(sprite.text, look, ppp);
    case Kind::CityDot: {
        const bool isHome = names.cities[sprite.city].place.isHome;
        return NameArt::dot(isHome ? homeDot : cityDot, look, ppp, isHome);
    }
    case Kind::Note: return noteArt.name(sprite.text, look, ppp);
    case Kind::EventName: return eventArt.name(sprite.text, look, ppp);
    case Kind::Ring: return NameArt::ring(ringRadius, look, ppp);
    case Kind::Heading:
    case Kind::HeadingRight: return headingArt.line(sprite.text, look.ink(0.9), ppp);
    case Kind::CreditRight:
    case Kind::Credit: return creditArt.line(sprite.text, look.ink(0.9), ppp);
    }
    return {};
}

/// The pictures on the graphics side, by what they show. Each is made once, and then only moved.
struct PlacesItem::Root : QSGNode {
    struct Moved : QSGTransformNode {
        QSGOpacityNode fade;
        bool isUsed = true;
    };
    QHash<std::pair<int, QString>, Moved *> pictures;
    int cities = 0;
    Theme theme = Theme::Night;
    double pixelsPerPoint = 0;
};

QSGNode *PlacesItem::updatePaintNode(QSGNode *old, UpdatePaintNodeData *)
{
    auto *root = static_cast<Root *>(old);
    const double zoom = layout.zoom, ppp = scale * zoom;
    if (!root) root = new Root;
    const bool isNew = root->theme != look.theme || root->pixelsPerPoint != ppp || root->cities != cityVersion;
    for (auto it = root->pictures.begin(); it != root->pictures.end();) {
        if (isNew) {
            delete *it;
            it = root->pictures.erase(it);
        } else {
            (*it++)->isUsed = false;
        }
    }
    root->theme = look.theme;
    root->pixelsPerPoint = ppp;
    root->cities = cityVersion;

    for (const Sprite &sprite : sprites) {
        // Every city has the same dot, but each needs a node of its own.
        auto *&node = root->pictures[{int(sprite.kind) + kinds * sprite.city, sprite.text}];
        if (!node) {
            node = new Root::Moved;
            auto *image = window()->createImageNode();
            const QImage drawn = picture(sprite, ppp);
            image->setTexture(window()->createTextureFromImage(drawn, QQuickWindow::TextureHasAlphaChannel));
            image->setOwnsTexture(true);
            image->setFiltering(QSGTexture::Linear);
            image->setRect(0, 0, drawn.width() / scale, drawn.height() / scale);
            node->fade.setFlag(QSGNode::OwnedByParent, false);
            node->fade.appendChildNode(image);
            node->appendChildNode(&node->fade);
            root->appendChildNode(node);
        }
        node->isUsed = true;
        const QRectF rect = static_cast<QSGImageNode *>(node->fade.firstChild())->rect();
        QPointF at = sprite.at * zoom - QPointF(rect.width(), rect.height()) / 2;
        if (sprite.kind >= Kind::Heading) {
            // Whole pixels keep the glyphs sharp.
            const bool isHeading = sprite.kind == Kind::Heading || sprite.kind == Kind::HeadingRight;
            const bool isRight = sprite.kind >= Kind::HeadingRight;
            const double ascent = (isHeading ? headingArt : creditArt).ascent();
            at = QPointF(std::round(sprite.at.x() * ppp - (isRight ? rect.width() * scale : 0)), std::round((sprite.at.y() - ascent) * ppp)) / scale;
        }
        QMatrix4x4 matrix;
        matrix.translate(float(at.x()), float(at.y()));
        if (matrix != node->matrix()) node->setMatrix(matrix);
        if (node->fade.opacity() != sprite.opacity) node->fade.setOpacity(sprite.opacity);
    }
    for (auto it = root->pictures.begin(); it != root->pictures.end();) {
        Root::Moved *node = *it;
        // A city's picture is kept while it is out of sight. An event's goes with it.
        const bool isCity = it.key().first % kinds == int(Kind::CityName) || it.key().first % kinds == int(Kind::CityDot);
        if (!node->isUsed && !isCity) {
            delete node;
            it = root->pictures.erase(it);
            continue;
        }
        if (!node->isUsed && node->fade.opacity() != 0) node->fade.setOpacity(0);
        ++it;
    }
    return root;
}
