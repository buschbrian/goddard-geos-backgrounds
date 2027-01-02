# GEOS Visualization Background for Linux

The same live globe as [the Mac app](../README.md), for Wayland desktops: sea salt, dust, water vapor, carbon, sulfate and nitrate, all aerosols, or rain and snow over the last 30 days. It is NASA's GEOS-FP model output, not a measurement. The main README says what each layer is, how far to trust it, and where every fact comes from. Clouds, ozone and carbon monoxide, which can be [switched on](../README.md#not-yet-checked-clouds-ozone-and-carbon-monoxide) in the Mac app, are not offered here.

It is made for [Omarchy](https://omarchy.org) 4 first. It should run on any desktop with the `wlr-layer-shell` protocol, such as Hyprland, sway, niri, river, Wayfire, labwc, COSMIC and KDE Plasma. **GNOME does not have that protocol, so it does not work there.** Nor does it on X11.

**It has not yet run on a real Omarchy machine.** [What is tested](#what-is-tested) says what has been tried and where.

## Install

On Arch and Omarchy, [the main README](../README.md#linux-arch-and-omarchy) says how to install a released version. To build the newest commit instead, use [packaging/PKGBUILD](packaging/PKGBUILD), whose package is named `geos-visualization-background-git`. In an empty folder:

    curl -LO https://raw.githubusercontent.com/buschbrian/geos-visualization-background/main/linux/packaging/PKGBUILD
    makepkg -si

It uses parts of Qt that change between versions. If the background does not start after a Qt upgrade, build the package again.

Elsewhere you need Qt 6.8 or later with its private headers and Shader Tools, LayerShellQt, the Wayland client library, zlib, the Vulkan headers, CMake, Ninja and a C++20 compiler:

    cmake -G Ninja -S linux -B linux/build
    cmake --build linux/build
    sudo cmake --install linux/build

The words are set in Inter if it is installed (`inter-font` on Arch), or else in the system's sans-serif.

### From its former name

This program was called `goddard-geos-backgrounds` before. At its first start it renames `~/.config/goddard-geos-backgrounds` and `~/.local/share/goddard-geos-backgrounds` to the new name, so your choices stay and nothing is downloaded again. Where a folder of the new name is already there, that one is used and the other is left as it is. A copy still running under the former name is asked to quit, and none can start while this one runs. If it has not quit after 30 seconds, this program ends with an error, and the systemd unit tries again. If a folder cannot be renamed, the program names both folders and the reason, and the unit does not try again. With the unit that message is in the journal, `journalctl --user -u geos-visualization-background`. Once the folder is put right, start it again with `systemctl --user start geos-visualization-background`.

- **On Omarchy,** run `geos-visualization-background omarchy on` once. It also takes out the plugin and the menu entries of the former name.
- **With the systemd unit,** run `systemctl --user disable goddard-geos-backgrounds`, before you remove the former package if you can, and turn on the new one [as below](#on-other-desktops).
- **In your own files,** such as a key binding or a startup file, change the name yourself.
- **The package** asks to take the place of the former one. After a build of your own, remove the former files yourself: the program `goddard-geos-backgrounds`, `goddard-geos-backgrounds.service`, and the folders of that name under `share`, `share/doc` and `share/licenses`.

### Remove it

Turn the plugin or the unit off, quit the program and remove the package. Then delete `~/.config/geos-visualization-background` and `~/.local/share/geos-visualization-background`, and the two folders of the former name if they are still there.

## On Omarchy

    geos-visualization-background omarchy on

This turns on a small Omarchy plugin and adds a menu under Appearance, Background, GEOS Visualization. The plugin starts the globe and hides Omarchy's own background only while the globe is on screen. If the globe quits or crashes, or you turn the plugin off, your background comes back. Choosing a theme works as before.

The menu entries go into `~/.config/omarchy/extensions/omarchy-menu.jsonc`, between two marked lines. The rest of that file is not changed, and if it cannot be read as a menu it is left alone.

    geos-visualization-background omarchy off

takes all of it out again. Do that before you remove the package.

The plugin comes with the package, linked into `~/.config/omarchy/plugins`, so it always matches the program. It is updated with the package and not by `omarchy plugin update`.

A theme with a video background may cover the globe.

## On other desktops

Where the desktop starts `graphical-session.target`:

    systemctl --user enable --now geos-visualization-background

Otherwise start `geos-visualization-background` from the desktop's own startup file, such as `exec geos-visualization-background` in sway's. Stop any other wallpaper program first, because two on the same layer cover each other.

Hyprland and sway tell the program how much room bars take. On other desktops, tell it yourself, in logical pixels for the top, right, bottom and left: `geos-visualization-background margins 30 0 0 0`.

## Control it

The same program gives commands to the running copy. `geos-visualization-background help` lists them all.

| Command | |
|---|---|
| `layer dust` | salt, dust, together, carbon, sulfate-nitrate, all-aerosols, vapor, rain or turns |
| `next`, `layers` | the next layer already downloaded, and what each layer has |
| `forecast on` | NASA's 5-day forecast, experimental and for research |
| `theme day`, `colors neon`, `globe outlines`, `from north` | the look |
| `daylight shown`, `daylight now`, `daylight off` | [day and night](#day-and-night) |
| `places`, `borders`, `events`, `panels` | each takes `on`, `off` or `toggle` |
| `panel legend off`, `swap middle`, `panels reset` | one panel, one row's left and right, and all back with its usual sizes |
| `text large`, `globe-size small` | the size of the words (small, standard, large) and of the globe (small, medium, full) |
| `cities most` | how many city names: own (only yours), few (16), standard (38), many (199) or most (561) |
| `home set "Millcreek" 40.69 -111.88` | your home city, also `home NAME` for one you added and `home off` |
| `home-value off`, `chart global` | the model's value under your home city's name, and what the 30-day chart draws: global or home |
| `fly home`, `fly "Salt Lake City"`, `fly back` | a closer look at one of your cities |
| `city add "Salt Lake City" 40.76 -111.89` | a city of your own, also `city remove NAME` and `city list` |
| `pause`, `resume`, `speed slow`, `turn off` | the motion |
| `check`, `remove dust` | look for new data now, and delete a layer that is not in use |
| `status`, `status --json` | what is on screen. Your cities and where they are are not in it, only in `city list` |
| `quit` | |

In Hyprland, for example, `bind = SUPER ALT, G, exec, geos-visualization-background next`.

A home city is named in gold, or red on the Day theme, every other city gives way to it, and the globe turns to a view that shows it well. `cities own` leaves out all but yours.

Under its name is the model's value for the field nearest the time shown, and the 30-day chart draws the home's own line. Both are the model's values for a cell about 17 miles across in Utah, not a measurement at the city and not air quality advice. Optical depth is for the whole column of air, not what is at the ground. A dash, or a gap in the line, means that the field is not here or is still being read.

`fly home` turns the globe to your home city and comes closer, stays 20 seconds and goes back. The same command again goes back early. With the desktop's reduced motion the globe fades to the closer view instead. Up close the field looks soft, because no detail is made up between the model's cells. In the Omarchy menu, Value at Home, Fly Home and Back to the Globe are under On the Globe, and Chart Shows is under the panels.

Cities are added by their coordinates only, written as `40.76 -111.89`, `40.76° N, 111.89° W` or `40°45′ N 111°53′ W`. Names are not sent to any service.

Large words take their room from the globe. Where a choice would look no different on any screen there is, such as large words where the standard size is already as large as the screen allows, the command says so and changes nothing, and the Omarchy menu leaves the choice out. Without room beside the globe, as on an upright screen, only the top and bottom rows swap.

Choices are kept in `~/.config/geos-visualization-background/settings.conf`.

### Day and night

Every place is shown at night unless you turn this on, as in [the Mac app](../README.md#what-it-shows).

| Command | |
|---|---|
| `daylight off` | the usual, chosen at the start |
| `daylight shown` | lights the side of the Earth where the sun is up at the time on screen |
| `daylight now` | lights the side where it is up at this moment, whatever day the data is from, also while paused |

City lights show on the night side only, and the blue air around the globe is bright where it is day and nearly gone where it is night. The app works out the sun's place from the date and time and downloads nothing for it. `daylight shown` is not drawn at the Fast speed, paused or not, or with reduced motion, and the command says so. While the loop waits for a field the sun waits too. The Day theme is sunlit all round, so there neither changes anything. In the Omarchy menu, Day and Night is under On the Globe. The choice is kept as `daylight` in `settings.conf`, and `status --json` tells it.

To draw a still without a desktop, which needs Vulkan, if only in software:

    geos-visualization-background --snapshot out.png 1920x1080@2 0.5

The last number is the point in the loop, from 0 to 1. The options are those of [the Mac app](../README.md#draw-a-still), `--daylight` and `--now` among them.

## Downloads and space

- **A layer** is about 800 MB to download the first time and 400 MB on disk. Sulfate and nitrate is 1.6 GB to download, and carbon 2.4 GB. Nothing is downloaded before you choose the layer. Sea salt is chosen at the start, and `turns` loads them all, about 8 GB.
- **After that** it is about 27 MB a day for most layers, and about 130 MB a day more for a forecast.
- It waits on a network that NetworkManager marks as metered, and when less than 1 GB would stay free.
- The data is in `~/.local/share/geos-visualization-background`.
- It also reads fields that the Mac app has [compressed](../README.md#compressed-fields), but does not write them.

## Power

It draws 60 frames a second, and every frame of a 120 Hz or faster screen on power. On battery it keeps to 60, or to every frame after `full-rate on`. The power-saver profile gets 30 or 15, and the slowest speed 30.

It draws nothing while paused, except a picture every 10 seconds with `daylight now`, or while nobody can see it. On Hyprland that is when windows cover nearly all of the room between the bars. Other desktops tell it themselves, usually when one opaque window covers the screen.

It needs a GPU with Vulkan or OpenGL. In software it works, but takes several processor cores.

## What is tested

In containers, with software drawing and no GPU:

- The program under a headless sway: size at scale 1 and 1.5, two outputs at once, outputs added and removed, no clicks or keys taken, every kind of command, one copy only, and no processor time while paused or covered.
- Stills, compared by eye with the Mac app's.
- The Omarchy plugin in a real Quickshell, with a stand-in for `omarchy-shell`. Omarchy's own plugin checks and menu reader accept it.
- The package, built and installed in an Arch x86-64 container that an ARM computer emulates. Fedora on ARM for the rest.

Not tested yet:

- A real Omarchy machine: the plugin inside Omarchy's shell, the menu on screen, theme changes, and themes with video.
- Real Hyprland. What it says about bars and windows was tested with saved answers only.
- Real GPUs, screens faster than 60 Hz, battery and power profiles, sleep and wake, and the systemd unit.
- KDE Plasma, niri, COSMIC and the others named above.

Reports of what works and what does not are welcome.

## Build and test

`ctest --test-dir linux/build --output-on-failure` runs the tests. None of them ask NASA's server unless `TEST_NASA=1` is set. `PICTURES=folder` keeps the desktop test's pictures.

A run can pass with these skipped, and a plain one does skip the last four:

- The desktop test without sway, grim or jq, and the plugin's without jq or perl. Without sway and Quickshell the plugin itself is not run.
- Covering a screen with a window, without foot.
- Drawing with OpenGL, without sway.
- Checks against real fields, without `GEOS_REFERENCE=` a folder of them, and pictures of real fields without `GEOS_REF=` a folder with `data` in it.
- Comparisons with the Mac app's stills, without `GEOS_STILLS=` a folder of them or `mac` under `GEOS_REF`.
- Omarchy's own validator, scanner, catalog and menu reader, without `OMARCHY_SRC=` its source. CI does not have it.
- NASA's real server.

| Part | Where |
|---|---|
| Decoding, colors, motion and statistics, shared with the Mac app | `../Sources/SaltCore` |
| Fields, downloads and loop timing | `src/Engine.cpp`, `Updater.cpp`, `Track.cpp`, `NASAFeed.cpp` |
| Globe | `src/Globe*`, `shaders` |
| Panels and names | `src/Panels*`, `src/Places*` |
| Windows, commands and settings | `src/App.cpp`, `Wallpaper.cpp`, `Control.cpp`, `Desktop.cpp`, `Settings.cpp` |
| Omarchy plugin | `omarchy` |

## Credit and license

As in [the main README](../README.md#credit-and-license) and [NOTICE](../NOTICE). The code is under the [MIT License](../LICENSE), which does not cover NASA's data and images. This project is not made or endorsed by NASA or Omarchy.
