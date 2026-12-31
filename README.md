# Sea Salt Background

A live Mac desktop background: sea salt moving through Earth's atmosphere over the last 17 days, from NASA's GEOS-FP model, over NASA's city lights.

    ./make-app.sh                                # needs Xcode; writes build/Sea Salt Background.app
    open "build/Sea Salt Background.app"
    ./test.sh

The globe icon in the menu bar has pause, speed, labels, open at login and quit.

## How it works

- `Sources/SaltCore` is C++: the Metal renderer (through Apple's metal-cpp), the shader, the data decoder and the color scale. The shader compiles at launch, so the separate Metal toolchain is not needed.
- `Sources/SeaSaltBackground` is Swift: the desktop window, labels, menu, downloads and timing.
- Each hour it asks NASA's subset server for new `SSEXTTAU` fields from `tavg3_2d_aer_Nx`. It keeps 136 of them (about 225 MB) in `~/Library/Application Support/SeaSaltBackground/fields`. The first load is about 450 MB and stays off hotspots and Low Data Mode networks.
- A field is refused if its grid, values or date are not as expected. A missing field makes the salt fade out. New data joins when the loop restarts.
- Between two fields, `Motion.cpp` estimates how the salt moved and slides both fields along that path. On 27 held-out fields this cut the error 41% against a plain blend. Each field is still exact at its own time.
- It draws only as many frames as the globe's speed needs, 15 to 60 a second, and stops while windows cover the desktop.
- It checks for new data after the Mac wakes or the network returns.

Draw a still from the stored data, at a point from 0 to 1 in the loop:

    "build/Sea Salt Background.app/Contents/MacOS/SeaSaltBackground" --snapshot out.png 1512x982@2 0.5

## Sources

- Salt: NASA GMAO, GEOS-FP assimilation, three-hour averages, 0.3125° x 0.25°. Model output, not direct measurement.
- Lights: NASA Earth Observatory, Black Marble 2016, resized to 8192 x 4096.
- metal-cpp 26.4: Apple, Apache License 2.0.
