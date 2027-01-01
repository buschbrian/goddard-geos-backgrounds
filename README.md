# Goddard GEOS Backgrounds

A live Mac desktop background of sea salt, dust, water vapor, carbon, sulfate and nitrate, all aerosols, or rain and snow moving through the atmosphere over the last 30 days. All are NASA's GEOS-FP model output, drawn over the city lights of NASA's Black Marble.

![A dark globe centered on the Atlantic, with teal bands and swirls of sea salt over the ocean and city lights on land. Small panels list the dataset, live statistics, sources, date and color scale.](docs/still.jpg)

The idea and the look start from [a sea salt globe that Matt Mullin posted](https://x.com/matthewwmullin/status/2138265304979345640) on December 30, 2026. This version keeps running and updates itself.

## Run it

You need an Apple silicon Mac and Xcode. It is tested with Xcode 27.3 on macOS 27.3, and set to allow macOS 14 or later.

    ./make-app.sh
    open "build/Goddard GEOS Backgrounds.app"

The first run downloads about 800 MB from NASA's public server, which takes about five minutes. The globe appears right away and the data follows as fields arrive. After that it keeps itself current, as described [below](#how-it-stays-current). No account or key is needed. During a first load the date moves only as fast as the data arrives, the timeline marks what is here, and the numbers say how many fields they are from.

To keep it, run `./install.sh`. It builds the app into `~/Applications`, or a folder you name. If that copy is open, it quits, is replaced and opens again.

A globe icon in the menu bar holds every control. The menu starts with what is on screen, then the Subject submenu, named after the one you chose, and its layers, then the 5-day forecast, with submenus for what is on the globe, panels and sizes, Appearance, Playback and Data. Keys work while the menu is open, such as Command-N for the next layer or Command-S for the next subject. Each layer has the same number in every subject that lists it, from Command-1 for sea salt to Command-8 for rain and snow, and Command-9 is Take Turns. The Data submenu clears a layer that is not in use. If the icon is hidden, open the app again and the menu comes up at the pointer.

With Reduce Motion on in System Settings the globe stays still and only the data moves. Turn the Globe in the menu changes that on any Mac.

To remove the app, quit it, then delete it and `~/Library/Application Support/SeaSaltBackground`. `defaults delete io.github.buschbrian.goddard-geos-backgrounds` removes its settings, with any cities you added.

## What it shows

- **Subjects:** the layers are in groups, so the background can be about one thing at a time: Aerosols, Weather, Events or All Layers. See [Layers](#layers).
- **Data:** `SSEXTTAU` (sea salt) or `DUEXTTAU` (dust) from `tavg3_2d_aer_Nx`, 240 three-hourly fields, each on its own fixed square-root color scale: 0 to 0.25 for salt, 0 to 1 for dust.
- **Water vapor:** `TQV` from `inst3_2d_asm_Nx`, every three hours, on a linear scale from 15 to 70 kg/m² that is clear below 15. Vapor hides the land, so coastlines are darkened in this view and in salt and dust together. Coastlines, and the land and water of Dark Land, Outlines and the Day theme, are from [Natural Earth](https://www.naturalearthdata.com/)'s 1:50 million land and lakes, version 5.1.2 (public domain), without islands under 300 and lakes under 1,000 square km.
- **Carbon aerosols:** `OCEXTTAU` plus `BCEXTTAU` plus `BREXTTAU` from the same collection, organic, black and brown carbon optical depth, summed cell by cell, on a square-root scale from 0 to 1. In the model, brown carbon is mainly fire smoke, organic carbon is mostly from pollution and plants, and black carbon comes from both fires and fuel. Choose it in the menu. Its 30 days are about 2.4 GB.
- **Sulfate and nitrate:** `SUEXTTAU` plus `NIEXTTAU` from the same collection, on a square-root scale from 0 to 0.75. Both come from people and from nature. Its 30 days are about 1.6 GB.
- **All aerosols:** `TOTEXTTAU` from the same collection, the total of every kind, on a square-root scale from 0 to 1.5. Observations of this total are what the model takes in, so it is held closer to them than its parts are.
- **Rain and snow:** `PRECTOT` from `tavg3_2d_smp_Nx`, total precipitation as millimeters of water per hour, on a logarithmic scale from 0.03 to 30 that is clear below 0.03. The faint end, up to 0.1, is drizzle: in the 17 days to December 31, 2026, it held about 8% of the water but nearly half of the area with color. It counts snow as the water it melts to. It is the model's own rain and snow, not radar or rain gauges. Between grid points it is smoothed on a logarithm and kept within the four values around, so a downpour leaves no dark ring. In `tools/holdout.sh rain` on the same days, the motion estimate's error over 134 hidden fields was 18% lower than a plain blend's, measured as below.
- **Looks:** Theme is Night, Dusk, Day or Match the Mac. Night and Dusk have a dark globe where lighter means more. Day has a pale globe where darker means more. Colors is By Layer, Neon, Aurora, Ember or Soft. Aurora and Ember use one ramp for every layer, so salt and dust together keep their By Layer colors. Globe is City Lights, Dark Land or Outlines, seen from any of five latitudes. A look changes only the colors, never the data or the scale, and the legend changes with it.
- **Statistics:** the cosine-weighted global mean, the maximum and where it is, the share of the globe above 0.1 (40 kg/m² for water vapor, 1 mm/h for rain and snow), and a chart of the global mean of each field across the 30 days. They describe the nearest field, not the picture between two, except that the first forecast field is described as soon as any of it shows. The app computes them from the fields as it keeps them, in half precision, which is about three significant digits.
- **Salt and dust together:** one of the layers in the menu. Both use one cube-root scale from 0 to 1, so equal distance along the two scales means equal optical depth. Where they overlap, the coverage adds as if the two were independent and the color is an average that leans toward the one with more, so neither is on top. An overlap shows that both are present, not how much of each. Both are always at the same time, and a field missing from one hides both.
- **Time:** at its own time each field is shown as it came, in half precision, with no blending. Between fields the app estimates how it moved and slides both fields along that path. Blending two fields softens fine detail, so the app restores that contrast on average. That is an estimate, not detail from NASA.
- **Forecast:** off unless you choose 5-Day Forecast in the menu. See below.
- **City names:** 38 capitals and other cities, or 16, 199 or 561 with How Many Cities, to find your way by. Where two names would meet, only one shows. They are from [Natural Earth](https://www.naturalearthdata.com/)'s populated places (public domain). City Names, under On the Globe in the menu, turns them off. Add a City there puts your own on the globe, and Set Home City puts one there in gold, or red on the Day theme, that every other city gives way to, and turns the globe to a view that shows it well. Only Yours, under How Many Cities, leaves out the rest. For both, a name you type is sent to Apple's map service to find the place, or you can type a latitude and longitude. Coordinates are read on your Mac, and a text with more than one number in it, or one that looks like a grid reference, is never sent. Your cities are kept only on your Mac.
- **Over your home city:** with a home city set, a second line under its name gives the model's value for the field nearest the time shown, and the 30-day chart draws the home's own line on its own scale. It is the model's value for a cell about 17 miles across at Utah's latitude, wider toward the equator, over the city (the one grid cell that holds it, not blended with its neighbors). It is not a measurement at the city and not air quality advice, and optical depth is for the whole column of air, not what is at the ground. A dash, or a gap in the line, means the field is not here or is still being read. Forecast fields never join the 30-day line, and under the name they show only while the word Forecast does. Salt and dust together give both values and two lines in the layers' colors. Value at Home, in the city's submenu, turns the number off, and Chart Shows in Panels and Sizes picks Global Mean or Home City.
- **Fly Home:** under On the Globe once there is a home city, and Fly Here for each of your cities. The globe turns to the city and comes three and a half times closer inside the same disc in 4 seconds, stays 20 seconds, and eases back to where it would have turned by then. The data goes on at its own speed. Choosing it again, or Back to the Globe, returns early. Up close the field looks soft, because a model cell is about 17 miles wide in Utah and no detail is made up to fill it. With Reduce Motion on, the globe fades out and in again instead of moving.
- **Panels and sizes:** the Panels and Sizes menu turns each part beside the globe on or off, and swaps the left and right sides of the top, middle and bottom rows. Without room beside the globe, as on an upright screen, the legend and numbers are in the corners, and only the top and bottom rows swap. On a screen too small for the panels they are left out. Text Size makes all the words, city names included, smaller or larger. Large words take their room from the globe, and the choice is gray where the standard size is already as large as the screen allows. Globe Size makes the globe smaller, and is gray where the words have already done so. Whatever is off, the word Forecast shows whenever a forecast is on screen, a one-line credit takes the place of Sources, and the events credit shows while Storms and Wildfires is on.
- **Glass over VS Code:** on a Mac with Visual Studio Code, this menu lets the globe show through its front window, as if that window were glass with a bright rim. Choose Faint, Medium or Strong. It is off to begin with. Nothing in VS Code is changed: the glass is a window of this app that lies on top, lets every click through and follows the other one about. It asks macOS where windows and the pointer are, which program is in front, and how long ago a key, a click or a scroll was, never what is in a window or which key. It lies over the words too. Over a dark window it adds light to what is there, so words get brighter and take on some of the globe's color, and white stays white. Over a light one it is ink, which dark words show a little of. Either way there is less contrast over the brightest storms: if words are hard to read, choose a fainter one. While you type, click or scroll in VS Code the glass steps back to two fifths of its strength, and it clears again when you have paused for 10 seconds or gone to another program. Fade While You Work, in the same menu, turns that off. It takes VS Code to be light or dark as the Mac is, whatever the Theme here, and shows the globe without its names or panels. Under words the storms are hard to make out, so the glass makes them stand out from what is around them more than the desktop does: read values from the desktop, not through the glass. A dark editor background and bright comments suit it best. If you share your whole screen, others see it.
- **Country borders:** faint lines from [Natural Earth](https://www.naturalearthdata.com/)'s 1:50 million boundary lines on land, version 5.1.2 (public domain). They show who holds the land in fact, disputed ones are dashed, and they are not a statement by this app or NASA. Country Borders, under On the Globe, turns them off.
- **Events:** always on in the Events subject, and off in the others unless you choose Storms and Wildfires under On the Globe. Your own choice there stays as it was when you come and go. With events on, the globe names storms (salt, water vapor, rain and snow) and wildfires of 5,000 hectares or more (carbon) from NASA's [Earth Observatory Natural Event Tracker](https://eonet.gsfc.nasa.gov/docs/v3) (EONET), and both for all aerosols. At most six show at once. These are reports, not model output. EONET says its places and times are often approximations, for visualization and general information only. A storm moves in a straight line between reports at most 24 hours apart and is never shown past its last one. A fire shows only on the UTC day of its report, and not at the Fast speed, where a day is too short to read. Volcanoes are left out: GEOS-FP uses average volcanic gas from past years and has no way to include a single eruption ([GMAO Office Note 23](https://gmao.gsfc.nasa.gov/media/publications/zbly36ziNFDQeVqPhUoFbmYmvh/fpaerosoldocumentation_o9h168lymkj3xde5u4t27n0iv.pdf), section 4.1). A name near something in a field does not prove that the event caused it. Dust has none, because EONET has listed no dust storm since 2018. The list is asked for every six hours, and only while events are on. The credit on screen names who reported the events of the layer shown, up to three and the most frequent first, such as "GDACS via NASA EONET".

## 5-Day Forecast

This adds 5 days (40 fields) of any layer but water vapor after the newest assimilated field, from NASA's GEOS-FP forecast. NASA says: "Forecasts using the GEOS system are experimental and are produced for research purposes only. Use of these forecasts for purposes other than research is not recommended."

- **On screen:** the word Forecast in large type, the time the run started, the time the field is for, a dashed timeline with a mark where the analysis ends, and a hollow marker. The label changes as soon as any forecast field starts to show.
- **One run:** all forecast fields in a loop come from one run that starts at 00 UTC. That is the run that reaches 10 days. The 12 UTC run ends 5 days after its start, so it cannot give 5 days past an analysis that is newer than that start. A newer run waits for the loop to restart.
- **Kept apart:** each run has its own folder, `forecast/20261231_00` inside the layer's folder. Once an analysis exists for an hour, the next loop uses it and the forecast field is deleted.
- **No gap:** if the run does not carry on from the newest analysis, no forecast is shown.
- **Numbers:** the 30-day line and range use past days only. A forecast field's own numbers are headed Forecast.
- **Speed:** the salt and the globe move as before, so the loop is longer: about 4 minutes 39 seconds at the Normal speed.
- **Where they join:** there is no fade. On December 31, 2026, the step from the last analysis to the first forecast field was 0.0155 (area-weighted root mean square), and ordinary 3-hour steps that day were about 0.0153. With a run a day older it was at most 0.0168. The motion across the join is an estimate between two model fields, as everywhere else.
- **Salt and dust together:** the forecast is shown only when both layers have the same run. Otherwise this view shows the 30 days.
- **Water vapor:** no forecast yet. It comes from another collection on another clock.
- **Download:** about 130 MB for each layer, 260 MB for sulfate and nitrate, or 400 MB for carbon, when a new run arrives, once a day, and then one 3 MB field for each new analysis field.

## Time and speed

- **30 days:** the loop is the newest 240 fields, three hours apart, in UTC. NASA's server keeps these layers back to December 2017. Earlier on December 31, 2026 its aerosol series began on February 27, 2026 instead.
- **The time shown:** most layers are averages over three hours, so the label is the period, such as 21:00–24:00 UTC. NASA's files name the same field by its middle, 22:30. Water vapor is a value at one moment and has one time.
- **Speed:** a day takes 2, 8 or 40 seconds, set in the menu. At 8 seconds a day the 30 days take about 4 minutes.
- **The globe's turn** is a camera move, once in 30 days, so that every side is seen. It is not Earth's rotation or the time of day.

## How it stays current

- **When NASA has new fields:** GEOS-FP assimilation output comes in sets of 6 hours, two fields for each layer, four times a day. From December 21 to 31, 2026 the files usually appeared at about 02:45, 10:45, 14:35 and 21:25 UTC, 7 to 12 hours after the middle of the time they describe. The server this app reads listed them 25 minutes to about an hour later on December 31, 2026. Holidays and faults made some of them hours later. The 00 UTC forecast was usually complete by 09:50.
- **When the app checks:** when the next fields are due, then every 15 minutes until they arrive, and hourly once they are 3 hours late. It never waits more than 3 hours, and it checks when the Mac wakes or the network returns. A check reads one small page for each layer. After a failure it tries again after 1, 2, 4 and 8 minutes, then every 15.
- **What it downloads:** only fields that are not here, a few at a time, so stopping partway loses nothing. One field is 3.3 MB for each variable the layer sums, so a day is about 27 MB for most layers, 53 MB for sulfate and nitrate and 80 MB for carbon.
- **Other layers:** a layer that is already downloaded stays current behind the one on screen, until it has not been shown for 30 days. One still partly downloaded is finished the same way. With every layer downloaded that is about 270 MB a day in all. Forecasts load only for the layer on screen.
- **Networks and space:** nothing is downloaded over a phone hotspot or in Low Data Mode, and no fields when less than 1 GB would stay free on the disk.
- **Compress Stored Data** in the Data submenu keeps the fields in about half the space, with every value exact. It is off at first. See [Compressed fields](#compressed-fields).
- **When NASA has no good field:** a field that fails its check is tried three times, then after 1, 2, 4 hours and so on, and at least once a day. The layer fades there, and newer days go on.

NASA's Earthdata services do not offer these fields as of December 31, 2026. NASA's [catalog entry for GEOS FP](https://cmr.earthdata.nasa.gov/search/concepts/C1634094157-NCCS.html) lists no files and points to the same center's portal, and the [File Specification](https://gmao.gsfc.nasa.gov/media/publications/zbly36ziNFDQeVqPhUoFbmYmvh/GEOS_5_FP_File_Specification_ON4v2_0_fqkxorzhgte_FgpliLt.pdf) says GEOS FP is not distributed from the GES DISC.

## How far to trust it

- This is model output, not a measurement.
- Between fields the strongest rain is drawn too weak. In one test against NASA's hourly rain, the peak was 46 mm/h where NASA had 60. Global means moved by about 1% at most.
- The motion between fields comes from the images alone, not from GEOS winds. In a test that hides each of 134 fields and rebuilds it from the fields three hours either side, the error for salt is 47% lower than a plain blend. The error is the root mean square on the 0 to 1 color scale, at every second row and column from 70° S to 70° N, averaged over the fields. That spans six hours, while the app only fills three. Repeat it with `tools/holdout.sh`. On the 17 days to December 31, 2026, the figure was 38% for water vapor, 28% for dust and 17% for carbon. On 22 hidden fields from December 28 to 31 it was 34% for sulfate and nitrate and 33% for all aerosols.
- Brown carbon is a large part of the carbon layer. At five times between March and December 2026, its global mean in the `seamless` dataset was 0.3 to 1.6 times that of organic plus black carbon. On December 31, 2026 `BREXTTAU` appeared in this collection's analysis series and was gone again the same day. While it is missing, carbon comes from NASA's [`seamless` dataset](https://opendap.nccs.nasa.gov/dods/GEOS-5/fp/0.25_deg/seamless/tavg3_2d_aer_Nx.latest.info), which is the same analysis followed by a forecast. The app keeps a field from it only if its organic carbon along the equator is identical, to the last bit, to the analysis at the same time. The analysis has no brown carbon to compare, so that part rests on NASA publishing the parts of one time together. It never shows part of the sum.
- Fields are drawn with Catmull-Rom interpolation, so the picture between grid points is smoothed. Near the edge of the globe it averages several samples.
- Values beyond the end of a color scale, 0.25 for salt, 1 for dust and carbon, 0.75 for sulfate and nitrate, 1.5 for all aerosols, 70 kg/m² for water vapor, and 30 mm/h for rain and snow, get slightly paler, or darker in the Day theme.
- The lights are one fixed picture from 2016, and every place is shown at night. On the dark themes land is cooled and Antarctica is darkened, so that the data stands out. The Day theme is a sunlit globe with plain land. City lights are left out there on purpose.
- A field with a missing value, an unexpected grid or the wrong date is refused, and the layer fades out there. Nothing is filled in. A stored field of the wrong size, or with a value that the model cannot give, is given up in the same way and downloaded again. Damage that leaves every value possible is not noticed in a plain file. A compressed one has a checksum, so there it is.

## How it is built

| Part | Where |
|---|---|
| Metal renderer and shader | `Sources/SaltCore/Renderer.cpp`, `Shaders.hpp` |
| Country borders | `Resources/borders-50m.bin`, made by `tools/borders.py` |
| Land and water | `Resources/land-50m.bin`, made by `tools/land.py` |
| Cities beyond the standard ones | `Resources/cities.txt`, made by `tools/cities.py` |
| Motion estimate (coarse-to-fine Lucas-Kanade) | `Sources/SaltCore/Motion.cpp` |
| Data decoding and color scale | `Sources/SaltCore/Field.cpp` |
| Statistics | `Sources/SaltCore/Stats.cpp`, kept between starts by `Sources/SeaSaltBackground/KeptNumbers.swift` |
| Compressed fields | `Sources/SaltCore/Pack.cpp`, `Sources/SeaSaltBackground/Compressor.swift` |
| NASA catalog and requests | `Sources/SeaSaltBackground/NASAFeed.swift` |
| Loop timing | `Sources/SeaSaltBackground/Engine.swift` |
| The flight to a city | `Sources/SeaSaltBackground/Flight.swift` |
| Checks for new data and downloads | `Updater.swift`, `Track.swift`, `FieldStore.swift` |
| Storms and wildfires | `Events.swift`, `EventsLayer.swift` |
| The short credit | `CreditLine.swift` |
| Desktop window and labels | `Wallpaper.swift`, `LabelsLayer.swift`, `PanelsLayer.swift`, `PlacesLayer.swift` |
| Subjects, and what is drawn over any layer | `Subject.swift` |
| Menu, About window and icon | `App.swift`, `Menu.swift`, `About.swift`, `Icon.swift`, `tools/icon.sh` |

The core is C++ through Apple's metal-cpp, and the app around it is Swift. The shader compiles when the app starts. The app draws 60 frames a second. On power a screen of 120 Hz or more gets every frame it can show, such as 120 or 144, and on battery too if Smoothest Motion on Battery is on under Playback. The slowest speed gets 30, and Low Power Mode 30 or 15. It stops while windows cover the desktop. The glass over VS Code is drawn for as long as it can be seen, even then: 60 frames a second at most, 30 while it is stepped back, on battery without Smoothest Motion, or at the slowest speed, and 15 in Low Power Mode.

`./test.sh` runs the tests on the optimized build. Swift 6.4.4 has an optimizer bug that debug builds hide.

### Layers

Subject in the menu picks the group, and the menu then lists its layers:

| Subject | Layers |
|---|---|
| Aerosols | Sea salt, dust, salt and dust together, carbon, sulfate and nitrate, all aerosols |
| Weather | Water vapor, rain and snow |
| Events | Rain and snow, carbon, all aerosols, always with the names of storms and wildfires |
| All Layers | Every layer above |

Each subject opens on the layer you last chose there. The first time, that is its first layer already downloaded, or its first layer if none is. The Subject submenu says what is still to download for that layer, and nothing else is downloaded for a subject. Next Layer stays in the subject. It and Next Subject pass over what is not downloaded yet.

What a layer still has to download stands at the end of its line. Once chosen, it goes on loading behind any other layer you choose. Take Turns goes through the layers of the subject and changes at the end of each loop, once the next one has its data. In All Layers it goes through every layer. A layer's data is downloaded only once it is chosen: about 800 MB the first time (1.6 GB for sulfate and nitrate, which has two variables, and 2.4 GB for carbon, which has three), and about 400 MB of disk per layer. Taking turns loads every layer of the subject: about 1.6 GB for Weather, 4 GB for Events, 6.4 GB for Aerosols and 8 GB for All Layers.

![Four globes: sea salt in neon blue, water vapor in violet, carbon in red with outlined coasts, and sea salt in blue on a cream page.](docs/looks.jpg)

![The same globe centered on Africa, with orange and gold dust from the Sahara spreading over North Africa and out over the Atlantic. City lights and coastlines show through.](docs/dust.jpg)

Dust is `DUEXTTAU`, dust optical depth, from the same collection and grid as the salt. Its square-root scale runs from 0 to 1. In the 17 days ending December 31, 2026, about 0.02% of the globe's area and time was above 1, and the largest value was 4.1. Values above 1 get slightly paler. The motion test on those days, `tools/holdout.sh dust`, gave an error 28% lower than a plain blend. These figures come from one December and will differ in other seasons.

### Compressed fields

A field is stored as 1152 x 721 half floats, 1,661,184 bytes, in a file such as `20261215_1330.f16`. With Compress Stored Data on, it is `20261215_1330.f16z` instead, and the app reads both kinds wherever it reads fields.

- **Lossless:** every bit comes back, so every picture and number is the same. Nothing is rounded, and the grid and the 30 days stay as they are.
- **Size:** on 48 fields of each layer, dated from December 1, 2026 to January 1, 2027, a compressed field was 1.5 (rain and snow) to 2.6 (dust) times smaller. That is about 1.4 GB instead of 2.8 GB for all seven layers, without forecasts. What is downloaded from NASA does not change.
- **Format:** 16 bytes of header, then a zlib stream. The header is `GF16`, the version (1) and the codec (1) as two bytes each, the raw length, and the CRC-32 of the raw bytes as four each, all little-endian. Codec 1 takes each value's bits as a whole number, subtracts west + north - northwest, folds the sign into the lowest bit, and stores all low bytes before all high bytes. A file with any of this wrong is given up like a damaged plain one and downloaded again.
- **New fields** are unpacked again and compared with what was downloaded before they are saved.
- **Fields from before** are converted behind everything else, one at a time. The app writes a compressed copy under another name, reads it back, compares it byte for byte with the original, puts it in place, and only then deletes the original. It can be stopped at any point, and goes on at the next start.
- **Turned off,** it stops compressing. What is compressed stays so and is still read, and new fields are stored plain.
- **An older version of this app cannot read compressed fields.** It takes them for missing and downloads them again beside these. To go back to one, remove the layer's data first.

The statistics of each field, and its value at your home city, are kept in `statistics.kept` and `home.kept` in the layer's folder, so a start does not read every field again. Each is used only while the field's file is the same one, by its number, size and times of change, and only by the same build of the app on the same macOS. Otherwise it is worked out again.

### Draw a still

    "build/Goddard GEOS Backgrounds.app/Contents/MacOS/SeaSaltBackground" --snapshot out.png 1800x1169@2 0.5

The last number is the point in the loop, from 0 to 1. Add `--forecast` to include a forecast that is already on disk. Add `--events reply.json` to name the events in a saved EONET reply, `--no-places` to leave out the city names, or `--no-borders` to leave out the country borders. `--hide legend,chart` leaves out panels, `--swap top,middle,bottom` swaps the sides of a row, and `--city 40.69,-111.88=Millcreek` adds a city, and `--home` a home city, with its value and its line. `--no-home-value` leaves out the value, and `--chart global` keeps the global mean in the chart. `--fly 1.0` draws the visit to that city, where the number is how far along the approach is, from 0 to 1. `--text`, `--globe-size` and `--cities` set the sizes and how many cities show.

## Facts shown on screen

| Fact | Source |
|---|---|
| GEOS-FP is GMAO's near-real-time assimilation and forecast system; hybrid 4D-EnVar; GOCART-2G aerosols; model run near 12.5 km; output on 0.3125° x 0.25° | [GEOS FP File Specification 2.0](https://gmao.gsfc.nasa.gov/media/publications/zbly36ziNFDQeVqPhUoFbmYmvh/GEOS_5_FP_File_Specification_ON4v2_0_fqkxorzhgte_FgpliLt.pdf), section 1 |
| `tavg3_2d_aer_Nx`, three-hour time averages, 1152 x 721, `SSEXTTAU` sea salt and `DUEXTTAU` dust optical depth, dimensionless | Same, sections 3 and 6; [server attributes](https://opendap.nccs.nasa.gov/dods/GEOS-5/fp/0.25_deg/assim/tavg3_2d_aer_Nx.das) |
| `SSEXTTAU` and `DUEXTTAU` are at 550 nm | [File Specification 1.2](https://gmao.gsfc.nasa.gov/pubs/docs/Lucchesi1203.pdf). Neither version 2.0 nor the server's current names restate the wavelength for these variables |
| Water vapor: `TQV`, total precipitable water vapor in kg m⁻², from `inst3_2d_asm_Nx`, instants every three hours (00, 03, 06 UTC and so on, as the server lists them). In `tools/holdout.sh vapor` on 14 to 31 December 2026, the motion estimate's error over 134 hidden fields was 38% lower than a plain blend's | [GEOS FP File Specification 2.0](https://gmao.gsfc.nasa.gov/media/publications/zbly36ziNFDQeVqPhUoFbmYmvh/GEOS_5_FP_File_Specification_ON4v2_0_fqkxorzhgte_FgpliLt.pdf), sections 3 and 6; [server attributes](https://opendap.nccs.nasa.gov/dods/GEOS-5/fp/0.25_deg/assim/inst3_2d_asm_Nx.das) |
| Rain and snow: `PRECTOT` is "total rainfall + total snowfall" at the surface, and `PRECSNO` counts all frozen precipitation. Units kg m⁻² s⁻¹, shown times 3600 as mm of water per hour | [NASA/TM-2014-104606 Vol. 35](https://gmao.gsfc.nasa.gov/media/publications/zbly36ziNFDFbmYmvhQeVqPhUo/Reichle734.pdf); [GEOS-5 Variable Definition Glossary](https://gmao.gsfc.nasa.gov/media/gmao_products/IqPeIBhIWLGrweILfVPj9Vmdoc/GEOS-5_Filespec_Glossary.pdf); [File Specification 2.0](https://gmao.gsfc.nasa.gov/media/publications/zbly36ziNFDQeVqPhUoFbmYmvh/GEOS_5_FP_File_Specification_ON4v2_0_fqkxorzhgte_FgpliLt.pdf), section 6 (units) |
| `tavg3_2d_smp_Nx` is a collection for the SMAP satellite mission, with three-hour averages on the same grid and clock as the aerosols. The File Specification does not list it | [server attributes](https://opendap.nccs.nasa.gov/dods/GEOS-5/fp/0.25_deg/assim/tavg3_2d_smp_Nx.das) |
| Rain and snow are drawn on a fixed logarithmic scale from 0.03 to 30 mm/h, and "Globe above 1 mm/h" counts the share with steady rain or more. These numbers are this app's choice | This app |
| The weather analysis takes in radiosonde profiles and satellite infrared and microwave radiances, among other observations | [GEOS FP File Specification 2.0](https://gmao.gsfc.nasa.gov/media/publications/zbly36ziNFDQeVqPhUoFbmYmvh/GEOS_5_FP_File_Specification_ON4v2_0_fqkxorzhgte_FgpliLt.pdf), "Observing System" (version 5.43.0) |
| Water vapor is drawn on a fixed linear scale from 15 to 70 kg/m², and "Globe above 40 kg/m²" counts the very moist share. All three numbers are this app's choice | This app |
| `OCEXTTAU`, `BCEXTTAU` and `BREXTTAU` are organic, black and brown carbon aerosol optical depth. The server's current names give no wavelength for them. This app shows 550 nm because they are parts of `TOTEXTTAU`, which is named as total optical depth at 550 nm: in two fields of December 2026, the total less all seven species was at most 0.006. Organic carbon has anthropogenic, biomass burning and biogenic emissions | File Specification 2.0, section 6; [server attributes](https://opendap.nccs.nasa.gov/dods/GEOS-5/fp/0.25_deg/assim/tavg3_2d_aer_Nx.das) |
| `SUEXTTAU` and `NIEXTTAU` are sulfate and nitrate aerosol optical depth, shown at 550 nm for the same reason as carbon. `TOTEXTTAU` is total aerosol optical depth, and its name on the server gives 550 nm. The two scales, 0 to 0.75 and 0 to 1.5, are this app's choice | File Specification 2.0, section 6; [server attributes](https://opendap.nccs.nasa.gov/dods/GEOS-5/fp/0.25_deg/assim/tavg3_2d_aer_Nx.das) |
| Total aerosol optical depth at 550 nm is assimilated (neural net retrievals from satellite images, and AERONET). The satellite source was MODIS. NASA announced a change to VIIRS on NOAA-20 with version 5.44, and its files show that version in use since November 18, 2026 | [GMAO Office Note 23](https://gmao.gsfc.nasa.gov/media/publications/zbly36ziNFDQeVqPhUoFbmYmvh/fpaerosoldocumentation_o9h168lymkj3xde5u4t27n0iv.pdf); File Specification 2.0, section 1; [GMAO upgrade notice](https://gmao.gsfc.nasa.gov/geos-system-news/aerosol-updates-in-the-geos-fp-upgrade-to-geos-5445/) |
| GEOS forecasts are experimental and for research | [GMAO near-real-time data products](https://gmao.gsfc.nasa.gov/gmao-products/geos-near-real-time-data-products/), notice marked Important |
| Forecast runs: 81 fields from 00 UTC, 41 from 12 UTC, 11 from 06 and 18 UTC, the first centered 90 minutes before the start. The 00 UTC run of `tavg3_2d_smp_Nx` that day also had 81 fields with `PRECTOT` | [Server listing](https://opendap.nccs.nasa.gov/dods/GEOS-5/fp/0.25_deg/fcast/tavg3_2d_aer_Nx), read December 31, 2026 |
| Data acknowledgement wording | [GMAO near-real-time data products](https://gmao.gsfc.nasa.gov/gmao-products/geos-near-real-time-data-products/) |
| Lights image credit | [Night Light Maps Open Up New Applications](https://science.nasa.gov/earth/earth-observatory/night-light-maps-open-up-new-applications-90008/) |

The window of 240 fields and the 40 forecast fields are this app's choice. The statistics are this app's own, not NASA products. This app is not made or endorsed by NASA.

## Credit and license

- **Data:** The GEOS data used in this project have been provided by the Global Modeling and Assimilation Office (GMAO) at NASA Goddard Space Flight Center through the online data portal in the NASA Center for Climate Simulation.
- **Lights:** NASA Earth Observatory images by Joshua Stevens, using Suomi NPP VIIRS data from Miguel Román, NASA GSFC. Resized to 8192 x 4096.
- **Storms and wildfires:** NASA's Earth Observatory Natural Event Tracker ([EONET](https://eonet.gsfc.nasa.gov/)), which lists reports from the [Global Disaster Alert and Coordination System](https://www.gdacs.org/) (GDACS), the [Joint Typhoon Warning Center](https://www.metoc.navy.mil/jtwc/jtwc.html) (JTWC), [Integrated Reporting of Wildfire Information](https://irwin.doi.gov/observer/) (IRWIN) and others.
- **City names, borders and coastlines:** made with [Natural Earth](https://www.naturalearthdata.com/), public domain.
- **Places you type:** looked up by Apple's map service.
- **Code:** Brian Busch, built with Claude. [MIT License](LICENSE). Apple's metal-cpp 26.4 in `vendor/` keeps its own Apache License 2.0.

The MIT License covers the code only. NASA's data and images are not this project's to license. NASA says its images [generally are not subject to copyright](https://www.nasa.gov/nasa-brand-center/images-and-media/) in the United States and asks to be acknowledged as the source, and GMAO asks users to [name the source of its data](https://gmao.gsfc.nasa.gov/gmao-products/geos-near-real-time-data-products/) in any publication. GMAO also says that, to follow NASA's Earth Science data policy, GEOS datasets are [shared for use](https://gmao.gsfc.nasa.gov/gmao-products/) by "the research and applications communities, private industry, academia, and the general public." As of December 31, 2026, neither NASA's [catalog entry for GEOS FP](https://cmr.earthdata.nasa.gov/search/concepts/C1634094157-NCCS.umm_json) nor the data server's own description names a license. Please keep these credits if you share a picture or a version of the app. [NOTICE](NOTICE) lists every part.

### References

- Lucchesi, R., A. El Akkraoui, 2026: *File Specification for GEOS FP*. GMAO Office Note No. 4 (Version 2.0), 64 pp. [PDF](https://gmao.gsfc.nasa.gov/media/publications/zbly36ziNFDQeVqPhUoFbmYmvh/GEOS_5_FP_File_Specification_ON4v2_0_fqkxorzhgte_FgpliLt.pdf)
- Collow, A., Buchard, V., Castellanos, P., Lucchesi, R., and da Silva, A., 2026: *The Implementation of GOCART Second Generation in GEOS Forward Processing*. GMAO Office Note No. 23 (Version 1.0), 23 pp. [PDF](https://gmao.gsfc.nasa.gov/media/publications/zbly36ziNFDQeVqPhUoFbmYmvh/fpaerosoldocumentation_o9h168lymkj3xde5u4t27n0iv.pdf)
