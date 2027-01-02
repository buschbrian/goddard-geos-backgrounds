# The globe in a browser: a first trial

A page that draws the app's globe with WebGPU from fields compressed as the app compresses them. It asks nothing of any address but the one it is served from, unless it is told where else the data is. It is not online yet: see "Putting it online".

## Open it

Build the app's core for the browser. This needs Emscripten (`brew install emscripten`), and the result goes to `web/core`, which Git ignores. Build it again after a change in `Sources/SaltCore`:

    web/tools/build-core.sh

Put data in `web/data/v1`, which Git ignores:

    data/v1/index.json                        the layers
    data/v1/<layer>/index.json                the layer's fields, oldest first, each with its numbers
    data/v1/<layer>/<YYYYMMDD_HHMM>.f16z      a field

The layers are `salt`, `dust`, `vapor`, `carbon`, `sulfate-nitrate`, `all-aerosols` and `rain`. The page looks for `data/` beside itself. For another place, change `data-base` near the top of `index.html`. Another address must allow this page to read from it (CORS).

Then serve the page to this computer, and open http://127.0.0.1:8791/ in a browser with WebGPU:

    web/tools/serve.sh

Add a port after it for another than 8791. Control-C stops it. The page reads the map files through `web/resources`, a link to `Resources`.

To see one time, held still, add it in UTC: `?layer=rain&at=20261230_2230`.

For the same picture from the app, copy the app's fields, which only reads its folder:

    web/tools/sample.sh "$HOME/Library/Application Support/SeaSaltBackground" salt dust rain

It takes the newest 24 fields of each layer, which is three days, into `web/data`. Add `--count 240` for all 30 days. The page does not read these copies. Then give `--snapshot` the folder `web/data/rain` and a PHASE. The app's 30 days end at the newest field, so count the hours from your time to the newest field in the folder:

    PHASE = 1 - hours / 717

717 hours are the 239 steps of 3 hours in 30 days. With rain up to 20270101_0730, 20261230_2230 is 33 hours earlier, so its PHASE is 1 - 33/717 = 0.953975. Halfway to the next field it is 1 - 31.5/717. The globe is turned the same way if the folder starts at the same field as the days chosen on the page, and has no gaps.

## What is there

- The app's projection, its view from the south, its usual speed and turn, and its Night colors for the seven model layers. The numbers are copied from `Layers.cpp`, and the shaders are ported from `Shaders.hpp`. Change them there first.
- City lights, coasts and country borders.
- Each field exactly as stored at its own time, and between two neighbors the app's own estimate of movement, `salt_motion` from `Sources/SaltCore` compiled to WebAssembly, drawn by a port of `saltDepth`. Movement is never worked out across a missing field or from the end of the loop to its start. Beside a missing or damaged field the nearest one is held for its own hours, and then the globe is bare and the words say there is no field. The loop waits at a field until the next one and the movement to it are ready.
- Only the fields near the moment on screen: the one just passed, one before it and five after, with the movement between them. That is at most 7 fields and 6 movements, 17 MB of graphics memory, however many days there are. The worker that unpacks them keeps the same 7 fields.
- The newest 3 days to begin with, and a choice of 10 or 30. Only the fields near the moment are fetched.
- The global mean, the share of the globe above a level, and the maximum with its place, for the field that the date names. They are the index's own, in the app's words and rounding. Where there is no room beside the globe, under 1200 by 600 points, they are left out.
- The layer, unit, date and hours, what kind of value it is, the time of the newest field, the credits, a choice of layer, and Pause. With Reduce Motion on, the globe does not turn.

Stopped, the globe is exactly the field its date names: Pause goes to the nearest field. While it plays, the date is that of the nearest field, and the frames between two fields are an estimate, which the page says. The color is always at full strength, so unlike the app it does not fade at the ends of the loop. The loop starts again with a cut.

## What is not there yet

- The scale, the chart, city names, forecast, satellite rain, two layers at once, the other themes and the sunlight.
- New fields while the page stays open: it reads a layer's list when the layer is chosen. And a way to draw without WebGPU.

## Putting it online

Nobody has run these commands yet. What has been tried is the same setup on one computer, with Wrangler's local mode.

The page and the data share one Cloudflare address: a Worker with static assets (`wrangler.jsonc`), whose small script (`cloudflare/data.js`) answers `data/v1/*` from an R2 bucket. Cloudflare's own advice for new sites is a Worker rather than Pages. In the bucket each file has its whole path as its name, such as `data/v1/salt/index.json`.

Confirm the bucket's name in `wrangler.jsonc`. R2 must first be turned on for the account, in Cloudflare's dashboard. Then, from the folder `web`:

    wrangler login
    wrangler r2 bucket create geos-visualization-background
    tools/build-core.sh
    tools/build-site.sh
    wrangler deploy

`build-site.sh` puts only the files the page needs into `web/dist`. `wrangler deploy` prints the address. Until the bucket has fields, the page says that the list of fields could not be read.

To try it on this computer first, with the data of `web/data/v1` in a local stand-in for the bucket (`r2 object put` takes one file at a time):

    wrangler r2 object put geos-visualization-background/data/v1/index.json --local --file data/v1/index.json
    wrangler dev --local

On the free plan, as Cloudflare's documentation had it on January 1, 2027, the page's own files are free, the script answers 100,000 requests a day, and R2 gives 10 GB and 10 million reads a month. Each field or list a browser does not already have is one of each.
