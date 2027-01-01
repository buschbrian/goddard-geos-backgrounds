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
    : QQuickItem(parent), cityArt(citySize, QFont::DemiBold), homeArt(citySize + 2, QFont::Bold, true), eventArt(eventSize, QFont::Bold), headingArt(12, QFont::DemiBold),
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
    fades = {};
    cityList = citiesWith(own, density);
    cityWidths.clear();
    for (const City &city : cityList) cityWidths.push_back((city.isHome ? homeArt : cityArt).width(city.name));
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
    const bool paused = still || (state.engine && state.engine->paused);
    const double secondsPerDay = !state.engine ? 8 : state.engine->paused ? std::numeric_limits<double>::infinity() : state.engine->secondsPerDay;
    const Inputs inputs{moment.longitude, moment.phase, std::min(moment.saltOpacity, moment.captions), state.radius, state.scale, secondsPerDay,
                        moment.isWaiting, state.showsPlaces, state.showsPanels, paused,
                        moment.window, moment.layers(), state.look, state.center, state.size, state.free, list, cityVersion, state.arrangement};
    if (last == inputs && (!showsEvents || eventNames.isSettled()) && (paused || fades.isSettled())) return;
    if (!last || last->size != state.size || last->free != state.free || last->arrangement != inputs.arrangement)
        layout = Layout(state.size, state.free, state.arrangement);
    last = inputs;

    const double zoom = layout.zoom, radius = state.radius / zoom, latitude = state.look.latitude();
    const QPointF center = state.center / zoom;
    std::vector<Sprite> next;

    const std::optional<double> time = paused ? std::nullopt : std::optional(state.time.value_or(clock.nsecsElapsed() / 1e9));
    std::vector<Shown> reported;
    if (showsEvents) {
        eventNames.update(moment, latitude, center, radius, time, secondsPerDay);
        reported = eventNames.shown();
    }
    // Events are placed first, and cities give way to them.
    shownCities = state.showsPlaces ? placeCities(cityList, Sight(center, radius, moment.longitude, latitude), center, radius, cityWidths, cityArt.height(), reported,
                                                  cityDensity::isCrowded(density) ? &fades : nullptr, time, homeArt.height())
                                    : std::vector<Shown>{};
    for (const Shown &city : shownCities) {
        next.push_back({Kind::CityDot, city.name, city.anchor, city.opacity, city.city});
        next.push_back({Kind::CityName, city.name, city.box.center(), city.opacity, city.city});
    }
    for (const Shown &event : reported) {
        next.push_back({Kind::Ring, event.name, event.anchor, event.opacity});
        next.push_back({Kind::EventName, event.name, event.box.center(), event.opacity});
    }
    // The credit for the events belongs to the sources.
    if (showsEvents && state.showsPanels && layout.shows(Panel::Sources)) {
        // The last line of how it is made, a block above the sources, or one line above the date where those have no room.
        const bool isLine = layout.flanks || !layout.sources;
        const QRectF below = layout.sources.value_or(layout.timeline);
        // Layout::lowerLine(4) up from the bottom of how it is made.
        const double y = layout.flanks ? layout.method->bottom() - 4 : below.top() - 18;
        const bool isLeft = layout.isOnLeft(below);
        const double x = isLeft ? below.left() : below.right();
        const Kind credit = isLeft ? Kind::Credit : Kind::CreditRight, heading = isLeft ? Kind::Heading : Kind::HeadingRight;
        next.push_back({credit, isLine ? "Events: NASA EONET reports, approximate" : "Reports listed by NASA EONET, approximate", {x, y}, 1});
        if (!isLine) next.push_back({heading, "EVENTS", {x, y - 21}, 1});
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
    case Kind::CityName: return (cityList[sprite.city].isHome ? homeArt : cityArt).name(sprite.text, look, ppp);
    case Kind::CityDot: {
        const bool isHome = cityList[sprite.city].isHome;
        return NameArt::dot(isHome ? homeDot : cityDot, look, ppp, isHome);
    }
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
        auto *&node = root->pictures[{int(sprite.kind) + 8 * sprite.city, sprite.text}];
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
        const bool isCity = it.key().first % 8 == int(Kind::CityName) || it.key().first % 8 == int(Kind::CityDot);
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
