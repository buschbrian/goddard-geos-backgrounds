# The globe in a browser: a first trial

A page that draws the app's globe with WebGPU from the fields the app has stored. It runs on your own computer only. Nothing here is published, and the page loads nothing from the internet.

## Open it

Copy some sample data. This only reads the app's folder:

    web/tools/sample.sh "$HOME/Library/Application Support/SeaSaltBackground" salt dust rain

It takes the newest 24 fields of each layer, which is three days and 40 MB a layer. Add `--count 40` for another number. The layers are `salt`, `dust`, `vapor`, `carbon`, `sulfate-nitrate`, `all-aerosols` and `rain`. The copies go to `web/data`, which Git ignores. Compressed fields (`.f16z`) cannot be read yet, and the script says so.

Then serve the page to this computer, and open http://127.0.0.1:8791/ in a browser with WebGPU:

    web/tools/serve.sh

Add a port after it for another than 8791. Control-C stops it. The page reads the map files through `web/resources`, a link to `Resources`.

To see one time, held still, add it in UTC: `?layer=rain&at=20261230_2230`. For the same picture from the app, give `--snapshot` the folder `web/data/rain`.

## What is there

- The app's projection, its view from the south, its usual speed and turn, and its Night colors for the seven model layers. The numbers are copied from `Layers.cpp`, and the shaders are ported from `Shaders.hpp`. Change them there first.
- City lights, coasts and country borders.
- Each field exactly as stored at its own time, and a blend that is linear in time between two neighbors. Beside a missing or damaged field the nearest one is held for its own hours, and then the globe is bare and the words say there is no field. It waits for a field that is still loading.
- The layer, unit, date and hours, what kind of value it is, the credit, a choice of layer, and Pause. With Reduce Motion on, the globe does not turn.

Stopped, the globe is exactly the field its date names: Pause goes to the nearest field. While it plays, the date is that of the nearest field, and between two fields the picture is a blend of them, which the page does not say yet. The color is always at full strength, so unlike the app it does not fade at the ends of the loop. The loop starts again with a cut.

## What is not there yet

- The app's estimate of movement between fields. Between two fields this page differs from the app: patterns fade from one place to the next instead of moving.
- The panels, scale, numbers, city names, forecast, satellite rain, two layers at once, the other themes and the sunlight.
- New data by itself, more than a few days at a time (every field stays in graphics memory), and a way to draw without WebGPU.
