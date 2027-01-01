#pragma once
// Port of Species.swift. The words, scales and colors must stay the same as the Mac app's.
#include "SaltCore.h"
#include <QColor>
#include <QString>
#include <QStringList>
#include <optional>
#include <utility>
#include <vector>

/// One kind of field. The value is the SaltLayer of the same kind.
enum class Species { Salt, Dust, Vapor, Carbon, SulfateNitrate, AllAerosols, Rain };

namespace species {
const std::vector<Species> &all();
SaltLayer core(Species);
QString raw(Species);                // "salt", "sulfate-nitrate": file, command and settings name
std::optional<Species> named(const QString &raw);
QString variable(Species);
float top(Species);
float bottom(Species);
QString collection(Species);
int timeOffset(Species);
bool hasForecast(Species);
QString folderName(Species);
QString name(Species);
QString title(Species);
QString scaleNote(Species);
std::pair<QString, QString> legend(Species);     // measure, note
QString variableNote(Species);
std::pair<QString, QString> measure(Species);    // label, value
QString cadence(Species);
QStringList method(Species);
float shareLevel(Species);
QString shareUnit(Species);
/// Rounded as the Mac app and C do, an exact half to the even digit. Qt's own rounds it up.
QString fixed(double, int decimals);
QString mean(Species, float);
/// Not finer than half precision, in which the fields are kept: steps of 0.001 from 1, and of an eighth from 128.
QString peak(Species, float);
/// One place's value, often far below the strongest. What would round to nothing says so.
QString here(Species, float);
float accent(Species);
QColor color(Species, float position, float alpha, SaltStyle);
std::vector<float> ticks(Species);
inline constexpr float sharedTop = 1;
std::vector<float> sharedTicks();
}

/// What the desktop shows. Taking turns changes at the end of each loop.
enum class Show { Salt, Dust, Together, Carbon, SulfateNitrate, AllAerosols, Vapor, Rain, Turns };
namespace show {
const std::vector<Show> &all();      // in the order of the menu
std::vector<Species> species(Show);
QString name(Show);
QString raw(Show);
std::optional<Show> named(const QString &raw);
}
