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

The arithmetic of the view, the tour, the options and the layout is tested without a browser:

    node --test web/js

## Moving around

| | |
|---|---|
| Closer and back | wheel, two fingers on a trackpad, pinch, `+` and `-` |
| Turn the globe | drag, arrow keys |
| The whole globe | the button that appears, `0` or Home, or Escape |
| The tour | its button or `T`. Escape ends it |
| Pause | its button or `P` |
| Options | its button, `O` or `,`. Arrow keys move along the rows, and Escape closes it |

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

## How the page is put together

`js/main.js` is the shell: it reads the lists, keeps the clock and the camera, and draws. Everything else that can be seen or chosen is a **part** in a folder of its own, and `js/features.js` names them all.

| Part | Folder | Style sheet |
|---|---|---|
| Panels, legend, numbers, About | `js/panels/` | `css/panels.css` |
| Cities and the home | `js/places/` | `css/places.css` |
| Storms and wildfires | `js/events/` | `css/events.css` |
| Themes, palettes, views, sunlight | `js/look/`, also `shaders/` and the looks in `js/globe.js` | `css/look.css` |
| Layers, subjects, speed, the tour | `js/playback/`, `js/tour/`, also `js/tour.js`, `js/clock.js`, `js/steer.js` | `css/playback.css`, `css/tour.css` |
| The glass | `js/glass/` | `css/glass.css` |

**Files.** A part changes only its own folder, its own style sheet and its own tests in `js/<part>.test.mjs`. Nobody edits `main.js`, `index.html`, `features.js`, `menu.js`, `options.js`, `marks.js`, `css/page.css` or another part's files. A module must load without a page (the tests import it), so it touches `document` only from its hooks on. Sans type only, and no address but the page's own.

### A part

`index.js` in its folder exports an object. Everything but `id` may be left out. A hook that throws takes its part out, with one error in the console, and the page goes on.

| | |
|---|---|
| `id`, `options` | its name, and what can be chosen |
| `mount(page)` | once, before the first layer: fill a slot, listen |
| `layer(page, name, index)` | a layer was chosen. Called first with `index` null, and again when its list is read and `page.clock.slots` are there |
| `frame(page, moment)` | each frame, after the globe is drawn |
| `draw(page, marks)` | each frame: draw over the globe |
| `isMoving(page)` | true asks for another frame, also while paused |
| `view(page)` | a view the camera must stand at, as the tour has, or null |
| `isStill(page)` | true keeps the globe from turning by itself |
| `place(page, disc)` | another `{ radius, x, y }` for the whole globe. `page.arrange()` has it asked again |
| `arranged(page)` | the globe has a new place: see what fits |
| `look(page)` | theme, palette or globe changed. `page.colors` are the new ramp |
| `sun(page, time)` | where the sun is overhead, `{ longitude, latitude }`, or null |
| `tap(page, { x, y })` | a short press on the globe. True if it was for this part |
| `touch`, `stir`, `steered`, `leave` `(page)` | someone touches the globe (true keeps it from the globe), does anything at all, has moved the globe, or asks for the whole globe or presses Escape (true if this part ended something and sees to the view) |

`moment` holds `at` (the time on screen, in milliseconds, between fields too), `time`, `label`, `slot` and `field` of the nearest field (`field` is its entry in the index, and is missing while nothing is drawn), `pair`, `waits`, `look`, `sight`, `elapsed` in seconds and `isTour`.

### What `page` offers

- **To read:** `options`, `clock`, `camera`, `reel`, `core`, `globe`, `layers`, `names` (the layers that are there), `layer`, `index` (the layer's list: all 30 days, whatever is playing), `slots`, `size` and `disc` (the page and the whole globe, in points), `sight`, `moment`, `look`, `colors`, `pace`, `isTour`, `isHome` (the whole globe is shown), `isNarrow` (a phone), `status`, `asked` (the address's words), `glass.regions()`.
- **To do:** `choose(layer)`, `reload()` (reads the list again, keeps the time), `seek(time)`, `pause(isPaused)`, `fly(view or function, seconds)`, `seeWhole()`, `whole()` (as the button: ends the tour too), `setLook(look)`, `say(words)`, `refresh()` (the menu and controls), `link()`.
- **Data:** `address("events.json")` gives a file's address. `await values([cellOf(latitude, longitude), …])` gives `{ time, values }` of the field nearest in time, or null while it is not here. `cellOf` is in `js/cells.js`. A file that is missing must leave the page working.

A part may put something of its own on `page` for others, such as `page.homeSeries`. Who reads it must do without it.

### Another frame

Paused, the page draws nothing. `page.redraw()` asks for one frame. For a movement, answer true from `isMoving`. For a clock, call `page.redrawIn(60)` in each `frame`. Use `moment.elapsed` and not a count of frames, and under Reduce Motion (`page.camera.isCalm`) move nothing.

### Options

    { id: "names", group: "On the Globe", order: 20, kind: "switch", name: "City Names", key: "l", default: true }

- `kind` is `switch`; `one`, with `values: [{ value, name, words, key, isOff }]`; `action`, with `run(page)`; `view`, with `build(page)` that gives an element for the menu and `update(page, element)`; or `data`, for what the menu does not show, with `accepts(value)`.
- `group` is one of those in `js/menu.js`. `order` sorts within it, across parts. Options with the same `heading` stand under it. `words` is a line under the name.
- `name`, `words`, `values` and `default` may be functions of `page`. `enabled(page)` false dims a row, and `isHidden(page)` leaves it out. `closes` shuts the menu after a press.
- `key` is one key for the whole page. `o`, `,`, `p` and `t` (the tour) are taken, and so are the globe's: arrows, `+`, `-`, `0`, Home, Escape. Two options with one key fail a test.
- `bar: { order, name, isWide }` also puts it among the controls on the page, with `isWide` not on a phone. It is there only while it is enabled.

`page.options.get(id)`, `set(id, value)`, `reset(ids)` and `on(id, fn)` do the rest, and an option of a part that is not there is `undefined`. The address (`?names=0`) comes first, then what this browser keeps, then the default. What a person chooses is kept. What the page does by itself is set with `set(id, value, false)`, which is not. `link()` leaves out every `data` option and every one with `isPrivate`, and neither is read from the address: a home is one of these.

### Slots

`page.slots` are `data`, `date`, `now` (a line under the date), `method`, `legend`, `sources` at the left edge, `numbers`, `chart` at the right, `tour` and `sheet`. An empty one takes no room. Add your own element to a slot and never clear it: another part may have one there. Put each label directly above its value.

No words can move the globe on a wide screen: it keeps clear of four fixed boxes in `index.html` and of nothing else. So ask `page.fits("legend")` from `arranged` whether a panel is clear of the globe and the other words, and where it is not, hide it and show it in the menu as a `view`. Under 600 points wide the globe fills the width between the words above and below, `method`, `numbers` and `chart` are not shown, and `legend` has 44 points of height kept for it.

Colors are the variables at the top of `css/page.css`. Use them, so that a theme changes everything at once. New panes and buttons take the class `glass` and the attribute `data-glass`.

### Over the globe

    import { point } from "../sight.js";
    draw(page, marks) {
      const at = page.sight.project(point(40.76, -111.89));   // null on the far side
      if (at) marks.in("city", () => {
        const width = marks.measure("Salt Lake City"), box = { left: at.x + 6, top: at.y - 8, right: at.x + 6 + width, bottom: at.y + 8 };
        if (marks.claim(box, "city")) marks.text("Salt Lake City", at.x + 6, at.y, { opacity: at.facing });
      });
    }

`marks.in(rank, draw)` waits until those of a higher rank have their places: `home`, then `event`, then `city`. The page's own words and controls come before all. `mark(path, x, y, style)` draws a `Path2D`, and `marks.context` is the canvas itself, in points. It is wiped each frame.

### The glass pass

`page.globe.setPost(pass)` sets `{ prepare({ width, height, ratio }), isActive, target, draw(encoder, view) }`. While it is active the globe is drawn into its texture `target` and it draws the screen, and `body` has the class `lens`, under which the panes' own glass is left out. Frames then follow every animation of the page. While the canvas fades, for a cut under Reduce Motion, the pass is passed over.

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
