#include "Wallpaper.h"
#include "GlobeItem.h"
#include "Layout.h"
#include "PanelsItem.h"
#include "PlacesItem.h"
#include "ScreenState.h"
#include "Settings.h"
#include <LayerShellQt/Window>
#include <chrono>

static double seconds() { return std::chrono::duration<double>(std::chrono::steady_clock::now().time_since_epoch()).count(); }

Wallpaper::Wallpaper(QScreen *screen, Engine &engine, QObject *parent)
    : QObject(parent), engine(engine), output(screen), globe(new GlobeItem(window.contentItem())), places(new PlacesItem(window.contentItem())), panels(new PanelsItem(window.contentItem())) {
    window.setScreen(screen);
    window.setFlags(Qt::FramelessWindowHint | Qt::WindowTransparentForInput | Qt::WindowDoesNotAcceptFocus);
    window.setTitle("GEOS Visualization Background");
    window.resize(screen->size());
    using Shell = LayerShellQt::Window;
    Shell *shell = Shell::get(&window);
    shell->setScope("geos-visualization-background");
    shell->setLayer(Shell::LayerBackground);
    shell->setAnchors({Shell::AnchorTop, Shell::AnchorBottom, Shell::AnchorLeft, Shell::AnchorRight});
    shell->setExclusiveZone(-1);
    shell->setKeyboardInteractivity(Shell::KeyboardInteractivityNone);
    shell->setScreen(screen);

    next.setSingleShot(true);
    next.setTimerType(Qt::PreciseTimer);
    connect(&next, &QTimer::timeout, this, &Wallpaper::draw);
    connect(&window, &QQuickWindow::frameSwapped, this, &Wallpaper::follow, Qt::QueuedConnection);
    connect(globe, &GlobeItem::readyChanged, this, &Wallpaper::takeLook);
    connect(screen, &QScreen::refreshRateChanged, this, [this] {
        setFrameRate(isSaving, isLowPower);
        wake();
    });
    window.installEventFilter(this);
}

Wallpaper::~Wallpaper() = default;

double Wallpaper::framesPerSecond(double screen, bool slow, bool saving, bool lowPower) {
    if (lowPower) return slow ? 15 : 30;
    if (slow) return 30;
    return screen >= 119 && !saving ? screen : 60;
}

double Wallpaper::refresh() const { return window.screen() && window.screen()->refreshRate() > 1 ? window.screen()->refreshRate() : 60; }

void Wallpaper::setFrameRate(bool saving, bool lowPower) {
    isSaving = saving;
    isLowPower = lowPower;
    isFlying = engine.flight().has_value();
    rate = framesPerSecond(refresh(), engine.secondsPerDay > 20 && !isFlying, saving, lowPower);
}

void Wallpaper::setFacts(const ScreenFacts &facts) {
    if (facts == now) return;
    now = facts;
    wake();
}

void Wallpaper::apply(const Settings &settings, const Look &chosen) {
    wanted = chosen;
    globe->prepare(wanted);
    arrangement = settings.arrangement;
    ownCities = settings.ownCities;
    cities = settings.cities;
    showsBorders = settings.showBorders;
    showsPlaces = settings.showPlaces;
    showsPanels = settings.showPanels;
    showsHomeValue = settings.showHomeValue;
    if (window.isVisible()) return takeLook();
    look = wanted;
    window.setColor(look.pageColor());
    window.show();
}

/// Reading the lights takes a third of a second, so the old look stays until they are here.
void Wallpaper::takeLook() {
    if (globe->isReady(wanted)) {
        look = wanted;
        window.setColor(look.pageColor());
    }
    wake();
}

void Wallpaper::setEvents(std::optional<std::vector<NaturalEvent>> events) {
    places->setEvents(std::move(events));
    wake();
}

bool Wallpaper::isStill() const { return engine.isStill() && seconds() >= restsFrom; }

bool Wallpaper::isRunning() const { return !isStill() && !now.isCovered && window.isExposed(); }

void Wallpaper::wake() { if (!next.isActive()) next.start(0); }

bool Wallpaper::eventFilter(QObject *, QEvent *event) {
    // A compositor that stops its frame callbacks is told to Qt as not exposed, and exposed again when they return.
    if (event->type() == QEvent::Expose || event->type() == QEvent::Resize || event->type() == QEvent::DevicePixelRatioChange) wake();
    // Queued, so that the window has its new size.
    if (event->type() == QEvent::Resize) QMetaObject::invokeMethod(this, &Wallpaper::resized, Qt::QueuedConnection);
    return false;
}

void Wallpaper::draw() {
    if (!window.isExposed() || window.width() <= 0) return;
    // Callbacks come a little early or late, so the motion follows the screen's own clock as long as it keeps up with the real one.
    const double real = seconds(), step = 1 / std::min(rate, refresh()), expected = frameTime + step;
    frameTime = std::abs(real - expected) < step ? expected + (real - expected) * 0.1 : real;
    last = real;

    ScreenState state;
    state.engine = &engine;
    state.moment = engine.advance(frameTime);
    if (engine.flight()) restsFrom = real + 1;
    if (isFlying != engine.flight().has_value()) setFrameRate(isSaving, isLowPower);
    state.isStill = isStill();
    state.look = look;
    state.size = window.size();
    state.free = free();
    state.scale = window.effectiveDevicePixelRatio();
    state.arrangement = arrangement;
    state.ownCities = ownCities;
    state.cities = cities;
    state.time = frameTime;
    if (!laid || !(*laid == arrangement) || laidSize != state.size || laidFree != state.free) {
        layout = Layout(state.size, state.free, arrangement);
        laid = arrangement;
        laidSize = state.size;
        laidFree = state.free;
    }
    state.center = layout.center;
    state.radius = layout.radius;
    state.showsBorders = showsBorders;
    state.showsPlaces = showsPlaces;
    state.showsPanels = showsPanels;
    state.showsHomeValue = showsHomeValue;
    state.status = engine.status();
    for (QQuickItem *item : {static_cast<QQuickItem *>(globe), static_cast<QQuickItem *>(places), static_cast<QQuickItem *>(panels)}) item->setSize(state.size);
    globe->setOpacity(state.moment.view ? state.moment.view->opacity : 1);
    globe->setState(state);
    places->setState(state);
    panels->setState(state);
    // The next frame is asked for when this one has been shown.
    if (isRunning()) window.update();
}

void Wallpaper::follow() {
    ++drawn;
    if (!isShown && globe->hasDrawn()) {
        isShown = true;
        emit shown();
    }
    if (!isRunning()) return;
    const double wait = rate >= refresh() * 0.9 ? 0 : 1 / rate - 0.5 / refresh() - (seconds() - last);
    next.start(std::max(0, int(wait * 1000)));
}
