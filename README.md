# Sea Salt Background

A live Mac desktop background of sea salt moving through the atmosphere over the last 17 days. The salt is NASA's GEOS-FP model output, drawn over the city lights of NASA's Black Marble.

![A dark globe centered on the Atlantic, with teal bands and swirls of sea salt over the ocean and city lights on land. Small panels list the dataset, live statistics, sources, date and color scale.](docs/still.jpg)

The idea and the look start from [a sea salt globe that Matt Mullin posted](https://x.com/matthewwmullin/status/2138265304979345640) on December 30, 2026. This version keeps running and updates itself.

## Run it

You need an Apple silicon Mac and Xcode. It is tested with Xcode 27.3 on macOS 27.3, and set to allow macOS 14 or later.

    ./make-app.sh
    open "build/Sea Salt Background.app"

The first run downloads about 450 MB from NASA's public server, which took about six minutes in testing. The globe appears right away and the salt follows as fields arrive. After that it checks for new data each hour. No account or key is needed.

A globe icon in the menu bar has pause, forecast, speed, labels, data panels, open at login and quit. To remove the app, quit it, then delete it and `~/Library/Application Support/SeaSaltBackground`.

## What it shows

- **Data:** `SSEXTTAU` from `tavg3_2d_aer_Nx`, 136 three-hourly fields, on a fixed square-root color scale from 0 to 0.25.
- **Statistics:** the cosine-weighted global mean, the maximum and where it is, the share of the globe above 0.1, and the mean across the 17 days. The app computes these from the same fields.
- **Time:** each field is exact at its own time. Between fields the app estimates how the salt moved and slides both fields along that path.
- **Forecast:** off unless you choose Include Forecast in the menu. See below.

## Include Forecast

This adds 5 days (40 fields) after the newest analysis, from NASA's GEOS-FP forecast. NASA says: "Forecasts using the GEOS system are experimental and are produced for research purposes only. Use of these forecasts for purposes other than research is not recommended."

- **On screen:** the word Forecast, the time the run started, the time the field is for, a dashed timeline with a mark where the analysis ends, and a hollow marker. The label changes as soon as any forecast field starts to show.
- **One run:** all forecast fields in a loop come from one run that starts at 00 UTC. That is the run that reaches 10 days. The 12 UTC run ends 5 days after its start, so it cannot give 5 days past an analysis that is newer than that start. A newer run waits for the loop to restart.
- **Kept apart:** each run has its own folder, `forecast/20261231_00` inside the layer's folder. Once an analysis exists for an hour, the next loop uses it and the forecast field is deleted.
- **No gap:** if the run does not carry on from the newest analysis, no forecast is shown.
- **Numbers:** the 17-day line and range use analysis only. A forecast field's own numbers are headed This Forecast Field.
- **Speed:** the salt and the globe move as before, so the loop is longer: about 5 minutes 11 seconds at the 4-minute setting.
- **Where they join:** there is no fade. On December 31, 2026, the step from the last analysis to the first forecast field was 0.0155 (area-weighted root mean square), and ordinary 3-hour steps were about 0.0152. With a run a day older it was at most 0.0168. The motion across the join is an estimate between two model fields, as everywhere else.
- **Download:** about 130 MB for each layer when a new run arrives, once a day, and then one 3 MB field for each new analysis field.

## How far to trust it

- This is model output, not a measurement of salt.
- The motion between fields comes from the images alone, not from GEOS winds. In a test that hides each of 134 fields and rebuilds it from the fields three hours either side, the error is 47% lower than a plain blend. That spans six hours, while the app only fills three. Repeat it with `tools/holdout.sh`.
- Fields are drawn with Catmull-Rom interpolation, so the picture between grid points is smoothed. Near the edge of the globe it averages several samples.
- Values above 0.25 get slightly paler, beyond the end of the color scale.
- The lights are one fixed picture from 2016, and every place is shown at night. Land is cooled and Antarctica is darkened, so that the salt stands out.
- A field with a missing value, an unexpected grid or the wrong date is refused, and the salt fades out there. Nothing is filled in.

## How it is built

| Part | Where |
|---|---|
| Metal renderer and shader | `Sources/SaltCore/Renderer.cpp`, `Shaders.hpp` |
| Motion estimate (coarse-to-fine Lucas-Kanade) | `Sources/SaltCore/Motion.cpp` |
| Data decoding and color scale | `Sources/SaltCore/Field.cpp` |
| Statistics | `Sources/SaltCore/Stats.cpp` |
| NASA catalog and downloads | `Sources/SeaSaltBackground/NASAFeed.swift` |
| Loop timing and updates | `Sources/SeaSaltBackground/Engine.swift` |
| Desktop window, labels and menu | `Wallpaper.swift`, `LabelsLayer.swift`, `PanelsLayer.swift`, `App.swift` |

The core is C++ through Apple's metal-cpp, and the app around it is Swift. The shader compiles when the app starts. The app draws 60 frames a second, or up to 120 on power where the screen allows it, and fewer at the slowest speed or in Low Power Mode. It stops while windows cover the desktop.

`./test.sh` runs the tests on the optimized build. Swift 6.4.4 has an optimizer bug that debug builds hide.

### Try another variable

Dust (`DUEXTTAU`) and the other optical depths in the same collection share this grid. Change the variable name in `NASAFeed.swift` and in the header check in `Field.cpp`. Then set the scale and colors in `Field.cpp`, `Renderer.cpp` and `Shaders.hpp`, and the wording in the labels, panels and About text. Move the stored fields out of the way first, because file names hold only the date.

### Draw a still

    "build/Sea Salt Background.app/Contents/MacOS/SeaSaltBackground" --snapshot out.png 1800x1169@2 0.5

The last number is the point in the loop, from 0 to 1. Add `--forecast` to include a forecast that is already on disk.

## Facts shown on screen

| Fact | Source |
|---|---|
| GEOS-FP is GMAO's near-real-time assimilation and forecast system; hybrid 4D-EnVar; GOCART-2G aerosols; model run near 12.5 km; output on 0.3125° x 0.25° | [GEOS FP File Specification 2.0](https://gmao.gsfc.nasa.gov/media/publications/zbly36ziNFDQeVqPhUoFbmYmvh/GEOS_5_FP_File_Specification_ON4v2_0_fqkxorzhgte_FgpliLt.pdf), section 1 |
| `tavg3_2d_aer_Nx`, three-hour time averages, 1152 x 721, `SSEXTTAU` sea salt optical depth, dimensionless | Same, sections 3 and 6; [server attributes](https://opendap.nccs.nasa.gov/dods/GEOS-5/fp/0.25_deg/assim/tavg3_2d_aer_Nx.das) |
| `SSEXTTAU` is at 550 nm | [File Specification 1.2](https://gmao.gsfc.nasa.gov/pubs/docs/Lucchesi1203.pdf). Version 2.0 does not restate the wavelength for this variable |
| Total aerosol optical depth at 550 nm is assimilated (neural net retrievals from satellite images, and AERONET). The satellite source was MODIS. NASA announced a change to VIIRS on NOAA-20, tentatively set for November 18, 2026. This project has not confirmed that it took place | [GMAO Office Note 23](https://gmao.gsfc.nasa.gov/media/publications/zbly36ziNFDQeVqPhUoFbmYmvh/fpaerosoldocumentation_o9h168lymkj3xde5u4t27n0iv.pdf); File Specification 2.0, section 1; [GMAO upgrade notice](https://gmao.gsfc.nasa.gov/geos-system-news/aerosol-updates-in-the-geos-fp-upgrade-to-geos-5445/) |
| GEOS forecasts are experimental and for research | [GMAO near-real-time data products](https://gmao.gsfc.nasa.gov/gmao-products/geos-near-real-time-data-products/), notice marked Important |
| Forecast runs: 81 fields from 00 UTC, 41 from 12 UTC, 11 from 06 and 18 UTC, the first centered 90 minutes before the start | [Server listing](https://opendap.nccs.nasa.gov/dods/GEOS-5/fp/0.25_deg/fcast/tavg3_2d_aer_Nx), read December 31, 2026 |
| Data acknowledgement wording | [GMAO near-real-time data products](https://gmao.gsfc.nasa.gov/gmao-products/geos-near-real-time-data-products/) |
| Lights image credit | [Night Light Maps Open Up New Applications](https://science.nasa.gov/earth/earth-observatory/night-light-maps-open-up-new-applications-90008/) |

The window of 136 fields and the 40 forecast fields are this app's choice. The statistics are this app's own, not NASA products. This app is not made or endorsed by NASA.

## Credit and license

- **Salt:** The GEOS data used in this project have been provided by the Global Modeling and Assimilation Office (GMAO) at NASA Goddard Space Flight Center through the online data portal in the NASA Center for Climate Simulation.
- **Lights:** NASA Earth Observatory images by Joshua Stevens, using Suomi NPP VIIRS data from Miguel Román, NASA GSFC. Resized to 8192 x 4096.
- **Code:** Brian Busch, built with Claude. Apache License 2.0, see [LICENSE](LICENSE) and [NOTICE](NOTICE). Apple's metal-cpp 26.4 in `vendor/` is under the same license.
