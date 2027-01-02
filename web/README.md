# The globe in a browser: a first trial

A page that draws the app's globe with WebGPU from the fields the app has stored. It runs on your own computer only. Nothing here is published, and the page loads nothing from the internet.

## Open it

Build the app's core for the browser. This needs Emscripten (`brew install emscripten`), and the result goes to `web/core`, which Git ignores. Build it again after a change in `Sources/SaltCore`:

    web/tools/build-core.sh

Copy some sample data. This only reads the app's folder:

    web/tools/sample.sh "$HOME/Library/Application Support/SeaSaltBackground" salt dust rain

It takes the newest 24 fields of each layer, which is three days and 40 MB a layer. Add `--count 240` for all 30 days, or any other number. The layers are `salt`, `dust`, `vapor`, `carbon`, `sulfate-nitrate`, `all-aerosols` and `rain`. The copies go to `web/data`, which Git ignores. Compressed fields (`.f16z`) are copied as they are, and the page unpacks them.

Then serve the page to this computer, and open http://127.0.0.1:8791/ in a browser with WebGPU:

    web/tools/serve.sh

Add a port after it for another than 8791. Control-C stops it. The page reads the map files through `web/resources`, a link to `Resources`.

To see one time, held still, add it in UTC: `?layer=rain&at=20261230_2230`.

For the same picture from the app, give `--snapshot` the folder `web/data/rain` and a PHASE. The app's 30 days end at the newest field, so count the hours from your time to the newest field in the folder:

    PHASE = 1 - hours / 717

717 hours are the 239 steps of 3 hours in 30 days. With rain up to 20270101_0730, 20261230_2230 is 33 hours earlier, so its PHASE is 1 - 33/717 = 0.953975. Halfway to the next field it is 1 - 31.5/717. The globe is turned the same way if the folder's fields have no gaps and are at most 240.

## What is there

- The app's projection, its view from the south, its usual speed and turn, and its Night colors for the seven model layers. The numbers are copied from `Layers.cpp`, and the shaders are ported from `Shaders.hpp`. Change them there first.
- City lights, coasts and country borders.
- Each field exactly as stored at its own time, and between two neighbors the app's own estimate of movement, `salt_motion` from `Sources/SaltCore` compiled to WebAssembly, drawn by a port of `saltDepth`. Movement is never worked out across a missing field or from the end of the loop to its start. Beside a missing or damaged field the nearest one is held for its own hours, and then the globe is bare and the words say there is no field. The loop waits at a field until the next one and the movement to it are ready.
- Only the fields near the moment on screen: the one just passed, one before it and five after, with the movement between them. That is at most 7 fields and 6 movements, 17 MB of graphics memory, however many days there are. The worker that unpacks them keeps the same 7 fields.
- The layer, unit, date and hours, what kind of value it is, the credit, a choice of layer, and Pause. With Reduce Motion on, the globe does not turn.

Stopped, the globe is exactly the field its date names: Pause goes to the nearest field. While it plays, the date is that of the nearest field, and the frames between two fields are an estimate, which the page says. The color is always at full strength, so unlike the app it does not fade at the ends of the loop. The loop starts again with a cut.

## What is not there yet

- The panels, scale, numbers, city names, forecast, satellite rain, two layers at once, the other themes and the sunlight.
- New data by itself, and a way to draw without WebGPU.
