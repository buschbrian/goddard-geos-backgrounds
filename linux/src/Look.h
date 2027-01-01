#pragma once
// Port of Theme.swift: everything about the look that a person can choose.
#include "Layers.hpp"   // toLinear
#include <QColor>
#include <QString>
#include <array>
#include <optional>
#include <vector>

enum class Theme { Night, Dusk, Day };
enum class Palette { ByLayer, Neon, Aurora, Ember, Soft };
enum class Globe { Lights, Dark, Outlines };
enum class Tilt { Arctic, North, Equator, South, Antarctic };

/// Linear light to one sRGB channel. toLinear is in Layers.hpp.
float toSRGB(float);

struct Look {
    Theme theme = Theme::Night;
    Palette palette = Palette::ByLayer;
    Globe globe = Globe::Lights;
    Tilt tilt = Tilt::South;

    bool showsLights() const { return theme != Theme::Day && globe == Globe::Lights; }
    SaltStyle core(int layers) const;
    SaltGlobe coreGlobe() const;
    float latitude() const;
    QColor home() const;                     // the name of a person's home city
    std::array<float, 3> page() const;       // sRGB behind the globe
    QColor pageColor() const;
    QColor ink(double alpha) const;
    QColor rule(double alpha) const;
    std::array<float, 3> ocean() const;
    bool operator==(const Look &) const = default;
};

// Raw names are the Mac app's: night, byLayer, lights, south and so on.
namespace look {
QString raw(Theme); QString raw(Palette); QString raw(Globe); QString raw(Tilt);
QString name(Theme); QString name(Palette); QString name(Globe, Theme); QString name(Tilt);
std::optional<Theme> theme(const QString &); std::optional<Palette> palette(const QString &);
std::optional<Globe> globe(const QString &); std::optional<Tilt> tilt(const QString &);
/// This view if a city that far north shows well in it, or the one that faces it most. Names fade near the edge of the globe.
Tilt showing(Tilt, double latitude);
}
