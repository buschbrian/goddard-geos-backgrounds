# The globe in a browser: a first trial

A page that draws the app's globe with WebGPU from fields compressed as the app compresses them. It asks nothing of any address but the one it is served from, unless it is told where else the data is. How to put it online is under "Putting it online".

## Open it

Build the app's core for the browser. This needs Emscripten (`brew install emscripten`), and the result goes to `web/core`, which Git ignores. Build it again after a change in `Sources/SaltCore`:

    web/tools/build-core.sh

Put data in `web/data/v1`, which Git ignores:

    data/v1/index.json                        the layers
    data/v1/<layer>/index.json                the layer's fields, oldest first, each with its numbers
    data/v1/<layer>/<YYYYMMDD_HHMM>.f16z      a field

The layers are `salt`, `dust`, `vapor`, `carbon`, `sulfate-nitrate`, `all-aerosols` and `rain`. The page looks for `data/` beside itself. For another place, change `data-base` near the top of `index.html`. Another address must allow this page to read from it (CORS).

The fetcher makes that layout from the app's own fields, in `FOLDER/data/v1` (see "The fetcher"):

    node web/fetcher/fetch.mjs --from "$HOME/Library/Application Support/SeaSaltBackground" --out FOLDER

Then serve the page to this computer, and open http://127.0.0.1:8791/ in a browser with WebGPU:

    web/tools/serve.sh

Add a port after it for another than 8791. Control-C stops it. The page reads the map files through `web/resources`, a link to `Resources`.

To see one time, held still, add it in UTC: `?layer=rain&at=20261230_2230`. To start with the tour: `?tour&layer=rain`, or both.

The arithmetic of the view and of the tour is tested without a browser:

    node --test web/js

## Moving around

| | |
|---|---|
| Closer and back | wheel, two fingers on a trackpad, pinch, `+` and `-` |
| Turn the globe | drag, arrow keys |
| The whole globe | the button that appears, `0` or Home, or Escape |
| The tour | its button or `T`. Escape ends it |

The globe stops turning while someone steers it. Two seconds after the last touch it turns on from where it was left, and the closer the view, the slower. Pause holds it still. With Reduce Motion it never turns by itself, and a change of view is made at once, or by fading out and in.

For the same picture from the app, copy the app's fields, which only reads its folder:

    web/tools/sample.sh "$HOME/Library/Application Support/SeaSaltBackground" salt dust rain

It takes the newest 24 fields of each layer, which is three days, into `web/data`. Add `--count 240` for all 30 days. The page does not read these copies. Then give `--snapshot` the folder `web/data/rain` and a PHASE. The app's 30 days end at the newest field, so count the hours from your time to the newest field in the folder:

    PHASE = 1 - hours / 717

717 hours are the 239 steps of 3 hours in 30 days. With rain up to 20270101_0730, 20261230_2230 is 33 hours earlier, so its PHASE is 1 - 33/717 = 0.953975. Halfway to the next field it is 1 - 31.5/717. The globe is turned the same way if the folder starts at the same field as the days chosen on the page, and has no gaps.

## What is there

- A closer view. The app's own closer view enlarges the picture within the same disc. Here the camera, which stands 6 Earth radii from the middle of the Earth, comes down with the same lens, so the horizon flattens and leaves the screen. The whole globe keeps shaders of its own with the app's numbers, so it is drawn as before. Closer, the coasts are lines, as the borders are, because the map of the land would show its steps.
- A floor under that view. It stops where one step of the model's grid, 0.25° from row to row, is 8 points high on the screen, which makes a cell 10 points wide at the equator. The smallest things the model holds are a few cells across and still have a shape there. At 16 points they were only blurs. On a very large screen it goes on to where the Earth fills the screen, which is 15 points on one of 3840 by 2160. Between the cells' values the colors are only interpolated. The app's smooth curve, which the whole globe keeps, dips below every value beside a very steep edge. Closer, where that would show as black spots, it stays within the four values around.
- The tour: see below.
- The app's projection, its view from the south, its usual speed and turn, and its Night colors for the seven model layers. The numbers are copied from `Layers.cpp`, and the shaders are ported from `Shaders.hpp`. Change them there first.
- City lights, coasts and country borders.
- Each field exactly as stored at its own time, and between two neighbors the app's own estimate of movement, `salt_motion` from `Sources/SaltCore` compiled to WebAssembly, drawn by a port of `saltDepth`. Movement is never worked out across a missing field or from the end of the loop to its start. Beside a missing or damaged field the nearest one is held for its own hours, and then the globe is bare and the words say there is no field. The loop waits at a field until the next one and the movement to it are ready.
- Only the fields near the moment on screen: the one just passed, one before it and five after, with the movement between them. That is at most 7 fields and 6 movements, 17 MB of graphics memory, however many days there are. The worker that unpacks them keeps the same 7 fields.
- The newest 3 days to begin with, and a choice of 10 or 30. Only the fields near the moment are fetched.
- The global mean, the share of the globe above a level, and the maximum with its place, for the field that the date names. They are the index's own, in the app's words and rounding. Where there is no room beside the globe, under 1200 by 600 points, they are left out.
- The layer, unit, date and hours, what kind of value it is, the time of the newest field, the credits, a choice of layer, and Pause. With Reduce Motion on, the globe does not turn by itself.

Stopped, the globe is exactly the field its date names: Pause goes to the nearest field. While it plays, the date is that of the nearest field, and the frames between two fields are an estimate, which the page says. The color is always at full strength, so unlike the app it does not fade at the ends of the loop. The loop starts again with a cut.

## The tour

The tour hides the words and controls and goes to where the layer is strongest, for a page left running as a background. The date and hours of the field shown stay, with one line that says what it is. A key, a click, a touch or a move of the mouse brings the rest back for five seconds, and steering the globe ends the tour.

Its rule: **each day, in UTC, the tour goes to the place whose average over the 1,500 km around it, in the day's first four fields, is greatest, and it stays where it is while the average there is at least nine tenths of that.**

- The places are 2° of latitude by 2.5° of longitude apart, from 89°S and 178.75°W: 90 rows of 144, each on the center of one of the field's cells. Where two are equal, the one farther south, then farther west, is taken.
- What is averaged is every cell of the field, 0.25° by 0.3125°, as stored. A cell counts when its center is within 1,500 km of the place, on a sphere of 6,371 km radius, and it is weighted by its area, the cosine of its latitude. The four fields count alike. One that is missing is left out.
- The page works this out from the fields themselves (`js/broad.js`), and the same numbers decide whether it stays. The single highest value of a field, which the numbers beside the globe name, plays no part: a few strong cells do not make a strong region.
- A day's first four fields are always among those kept near the moment on screen, so nothing more is fetched or kept. On a slow connection the loop waits at the start of a day until they are here.
- The first and last day go with the day beside them if they are not whole. A tour begun in the middle of a day takes the next four fields for its first place. If fewer than four are left in that day, the day after goes with it too, so the tour keeps that first place through the whole of the next day. A day without fields changes nothing.
- The start of the loop takes the greatest average whatever was before, so from there the same fields always give the same path.

The glide to the next place begins with the day, takes the short way round, turns at about 30 degrees a second at most and rises over a long way. While it holds a place, the view sways by 5 degrees to either side and comes closer and goes back, once in about 48 seconds. The Earth's disc is then 0.65 to 0.83 of the screen's shorter side in radius, so that its edge, coasts or lights tell where it is, and the place stands above the middle, clear of the date.

Time runs at 3 seconds a field, a third of the usual speed, because closer in everything crosses the screen faster. The tour takes 30 days, in about 12 minutes, since three have only a few places. With Reduce Motion it holds still, and fades out at one place and in at the next.

## What is not there yet

- The scale, the chart, city names, forecast, satellite rain, two layers at once, the other themes and the sunlight.
- New fields while the page stays open: it reads a layer's list when the layer is chosen. And a way to draw without WebGPU.

## What was not tested

- Safari, and with it the pinch on a trackpad. The zoom and tour were only run in Chrome on a Mac.
- A physical touch screen. Touches were only sent by Chrome's own tools.
- A whole loop of the tour run live. Parts were run, and the path of every layer over the month was worked out outside the page, with the page's own code.
- The tour live on a slow connection. That the loop waits is tested with made-up fields only.

Close in, a value drawn between cells may not leave the range of the four cells around it. The automated test of this takes the arithmetic of `sampleField` out of `shaders/globe.wgsl` as text and runs it as JavaScript on made-up cells, so it fails if the limit is removed or weakened. It does not run on a graphics processor: the reading of the cells, the choice between the whole globe's drawing and the closer one, and the picture itself are not covered by any automated test.

## Putting it online

These commands were run once, on 1 January 2027, and the page has answered at its Cloudflare address since. The bucket's first fields came from a folder of the app's own fields, uploaded with `wrangler r2 bulk put`, not from the fetcher.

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

### On GitHub Pages as well

`.github/workflows/pages.yml` puts the same page on this repository's GitHub Pages address each time a change to it, to the core or to the pictures and lines in `Resources` reaches main, after the tests pass. Only the page's own files go there. The fields are too many for GitHub Pages and change every few hours, so that copy reads them from the Cloudflare address. Three settings join the two:

- The repository variable `DATA_BASE` names where the data are, such as `https://NAME.workers.dev/data/`. Without it the workflow does nothing.
- `build-site.sh` writes that address into the built `index.html` when `DATA_BASE` is set. Without it the page looks for `data/` beside itself, as on Cloudflare.
- `PAGE` in `wrangler.jsonc` names the GitHub Pages address, and `cloudflare/data.js` then tells a browser on that address that it may read the data. No other address is named, and nothing but reading is allowed.

A browser on the GitHub Pages copy therefore asks two hosts: GitHub for the page and Cloudflare for the fields. Any page on the address that `PAGE` names may read them; they are public. In the repository's settings, Pages must have GitHub Actions as its source, and after `PAGE` is set or changed the Worker needs one `wrangler deploy` before that copy can read anything.

## The fetcher

`web/fetcher` is the program that will keep the fields of a published page up to date. It has never been run against NASA's server or a real bucket: only against a stand-in on one computer, and on a folder of the app's own fields. The workflow has never run either. It asks NASA for each GEOS-FP analysis field of the last 30 days once, checks it with the app's own core, and writes the files that are new in the bucket to a folder. It uses no packages, only Node 20.19 or later and the core:

    web/tools/build-core.sh
    node --test web/fetcher

The same files can come from a folder laid out like the app's own, which is only read, without any network. That is how the bucket is first filled:

    node web/fetcher/fetch.mjs --from FOLDER --out NEW-FOLDER

To add to a bucket that has fields, name it with `--bucket`, as an address or a folder that holds `data/v1`. Without that, the indexes written list only these fields.

From NASA:

    node web/fetcher/fetch.mjs --server ADDRESS --bucket PLACE --out NEW-FOLDER

- `ADDRESS` ends with `/0.25_deg/`. There is no default, so that nothing is asked of NASA by accident. `web/fetcher/publish.sh` has NASA's.
- `--new` says that the bucket is empty. Without it a bucket with no index stops the run, since a wrong address looks the same.
- `--cap 24` is the most fields asked for in one run for each layer, `--pause 2` the seconds between two requests, and `--minutes 40` the time after which nothing more is asked.

It makes one request at a time, never repeats one by itself, follows no redirect, and stops at the first failure. The newest missing fields come first. A field that was refused is remembered in the layer's index under `refused`, which readers ignore, and is asked for again after all others, at the app's own intervals: twice in the next runs, then after 1, 2, 4 hours and so on, to a day.

It ends with 0 when it is done, 75 when it stopped early and what it wrote is good, and 1 when something is wrong and nothing may be published. The folder then holds `data/v1`, laid out as the bucket, and `delete.txt`, the files that have left the 30 days. Copy the fields first, then each layer's index, then `data/v1/index.json`, and delete last.

`.github/workflows/fields.yml` does all of that. It runs only by hand until the repository variable `FIELDS_ON` is `true`, and it needs the variable `R2_BUCKET` and the secrets `R2_ACCOUNT_ID`, `R2_ACCESS_KEY_ID` and `R2_SECRET_ACCESS_KEY`.
