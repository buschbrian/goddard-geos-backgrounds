#pragma once
// How much of a choice's data is on disk, in words. Port of the first part of Menu.swift.
#include "Engine.h"

struct LayerState {
    enum class Kind { Absent, Loading, Partial, Stopped, Ready } kind = Kind::Absent;
    int have = 0, all = 0;
    qint64 toGo = 0, bytes = 0;
    std::optional<ModelStep> newest;
    QString problem;

    /// isLoading is true for the choice on screen and for the layer being downloaded now.
    LayerState(Engine &, Show, bool isLoading);
    QString words() const;
    /// Rounded, because the size of a reply varies a little.
    static QString size(qint64 bytes);
    /// NASA sends 4 bytes a cell for each variable, and each one's own list of rows and columns as 8 bytes each.
    static qint64 downloadBytes(Species);
};

/// The next choice whose data is already here, so that a key press never starts a large download.
std::optional<Show> nextShow(Engine &);
