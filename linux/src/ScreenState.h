#pragma once
// What one screen draws this frame. The window sets it once a frame, and every QML item on the screen reads it.
#include "Arrangement.h"
#include "Engine.h"
#include "Look.h"
#include "Place.h"
#include <QPointF>
#include <QRectF>
#include <QSizeF>

struct ScreenState {
    Engine *engine = nullptr;
    Moment moment;
    Look look;
    Arrangement arrangement;  // Layout takes it too
    QSizeF size;              // of the screen, in logical pixels
    QRectF free;              // not covered by bars, in logical pixels from the top left
    double scale = 1;         // device pixels to a logical one
    QPointF center;           // of the globe, logical pixels from the top left. From Layout
    double radius = 0;        // logical pixels. From Layout
    bool showsBorders = true, showsPlaces = true, showsPanels = true, showsHomeValue = true;
    std::optional<QString> status;
    std::vector<Place> ownCities;
    CityDensity cities = CityDensity::Standard;
    std::optional<double> time;     // of the frame, in seconds on a steady clock
    /// No later frame follows, so names are there at once.
    bool isStill = false;

    std::optional<Place> home() const {
        const auto it = std::ranges::find_if(ownCities, &Place::isHome);
        return it == ownCities.end() ? std::nullopt : std::optional(*it);
    }
};
