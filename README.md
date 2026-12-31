# Sea Salt Background

A live Mac desktop background: sea salt moving through Earth's atmosphere over the last 17 days, from NASA's GEOS-FP model, over NASA's city lights.

    ./make-app.sh                                # needs Xcode; writes build/Sea Salt Background.app
    open "build/Sea Salt Background.app"
    ./test.sh

The globe icon in the menu bar has pause, speed, labels, data panels, open at login and quit.

Where the corners beside the globe have room, the upper left says what the data is and the lower right, above the color scale, shows numbers computed from the current field: the global mean weighted by the cosine of latitude, the maximum and where it is, the share of the globe above 0.1, and the global mean across the 17 days. They sit low because desktop icons stack down from the top right.

## How it works

- `Sources/SaltCore` is C++: the Metal renderer (through Apple's metal-cpp), the shader, the data decoder and the color scale. The shader compiles at launch, so the separate Metal toolchain is not needed.
- `Sources/SeaSaltBackground` is Swift: the desktop window, labels, menu, downloads and timing.
- Each hour it asks NASA's subset server for new `SSEXTTAU` fields from `tavg3_2d_aer_Nx`. It keeps 136 of them (about 225 MB) in `~/Library/Application Support/SeaSaltBackground/fields`. The first load is about 450 MB and stays off hotspots and Low Data Mode networks.
- A field is refused if its grid, values or date are not as expected. A missing field makes the salt fade out. New data joins when the loop restarts.
- Between two fields, `Motion.cpp` estimates how the salt moved and slides both fields along that path. The movements before and after bend the path so it does not turn sharply. Over all 134 held-out fields this cut the error 47% against a plain blend. Each field is still exact at its own time.
- It draws 120 frames a second on power where the screen allows it, 60 otherwise, 30 at the slowest speed or in Low Power Mode, and 15 with both. It stops while windows cover the desktop.
- It checks for new data after the Mac wakes or the network returns.

Draw a still from the stored data, at a point from 0 to 1 in the loop:

    "build/Sea Salt Background.app/Contents/MacOS/SeaSaltBackground" --snapshot out.png 1512x982@2 0.5

## Facts shown on screen

| Fact | Source |
|---|---|
| GEOS-FP is GMAO's near-real-time assimilation and forecast system; hybrid 4D-EnVar; GOCART-2G aerosols; model run near 12.5 km; output on 0.3125° x 0.25° | [GEOS FP File Specification 2.0](https://gmao.gsfc.nasa.gov/media/publications/zbly36ziNFDQeVqPhUoFbmYmvh/GEOS_5_FP_File_Specification_ON4v2_0_fqkxorzhgte_FgpliLt.pdf), section 1 |
| `tavg3_2d_aer_Nx`, three-hour time averages, 1152 x 721, `SSEXTTAU` sea salt optical depth, dimensionless | Same, sections 3 and 6; [server attributes](https://opendap.nccs.nasa.gov/dods/GEOS-5/fp/0.25_deg/assim/tavg3_2d_aer_Nx.das) |
| `SSEXTTAU` is at 550 nm | [File Specification 1.2](https://gmao.gsfc.nasa.gov/pubs/docs/Lucchesi1203.pdf). Version 2.0 does not restate the wavelength for this variable |
| Total aerosol optical depth at 550 nm is assimilated (MODIS neural net retrievals and AERONET) | [GMAO Office Note 23](https://gmao.gsfc.nasa.gov/media/publications/zbly36ziNFDQeVqPhUoFbmYmvh/fpaerosoldocumentation_o9h168lymkj3xde5u4t27n0iv.pdf); File Specification 2.0, section 1 |
| Data acknowledgement wording | [GMAO near-real-time data products](https://gmao.gsfc.nasa.gov/gmao-products/geos-near-real-time-data-products/) |
| Lights image credit | [Night Light Maps Open Up New Applications](https://science.nasa.gov/earth/earth-observatory/night-light-maps-open-up-new-applications-90008/) |

The window of 136 fields is this app's choice. The statistics are this app's own, not NASA products. This app is not made or endorsed by NASA.

## Sources

- Salt: NASA GMAO, GEOS-FP assimilation, three-hour averages, 0.3125° x 0.25°. Model output, not direct measurement.
- Lights: NASA Earth Observatory, Black Marble 2016, resized to 8192 x 4096.
- metal-cpp 26.4: Apple, Apache License 2.0.
