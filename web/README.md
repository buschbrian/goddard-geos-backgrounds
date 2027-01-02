# The globe in a browser

A page that draws the app's globe with WebGPU from fields compressed as the app compresses them. It asks nothing of any address but the one it is served from, unless it is told where else the data is. How to put it online is under "Putting it online".

The page is online at https://buschbrian.github.io/geos-visualization-background/ and needs a browser with WebGPU. Its fields were filled once, on 1 January 2027, and do not yet update by themselves (see "The fetcher").

![A dark globe centered on the Indian Ocean on 12 December 2026, with blue bands and swirls of rain and a tropical cyclone, Bertrand, with its track in pink. City names stand on it, with Nairobi in gold as the home. Panels beside it give the layer, the date, the color scale, the global numbers, a 30-day chart for Nairobi over a timeline, how it is made and the sources, and below are the controls.](../docs/browser.jpg)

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

To see one time, held still, add it in UTC: `?layer=rain&at=20261230_2230`. The days then go back as far as that time needs. To start with the tour: `?tour&layer=rain`, or both.

The arithmetic of the view, the tour, the options and the layout is tested without a browser:

    node --test web/js

## What a person can do

Everything can be reached from **Options**, by pointer, touch or keyboard. These are all the keys. No letter or number is a key while something is typed into a field.

| | |
|---|---|
| Closer and back | wheel, two fingers on a trackpad, pinch, `+` and `-` |
| Turn the globe by hand | drag, arrow keys |
| The whole globe | the button that appears, `0` or Home, or Escape |
| Options | its button, `O` or `,`. Arrow keys move along the rows, and Escape closes it |
| A layer of the subject, or Take Turns | `1` `2` `4` to `8`, `9` |
| Next Subject, Next Layer | `S`, `N` |
| Pause or play | its button or `P` |
| Back to the First Day, Go to the Newest Day | `B`, `E` |
| Turn the Globe by itself | `G` |
| The tour | its button or `T`. Escape ends it |
| City Names, Storms and Wildfires | `L`, `V` |
| Set Home City, Add a City, Fly Home | `H`, `A`, `F` |
| Show Data Panels | `D` |
| Check for New Data Now | `U` |
| About the Data | `I` |

![Close in over central Africa, which fills the page. All aerosols are in purple, pink and pale yellow, brightest over Nigeria and the Congo basin, with coasts, borders, the names Dakar, Abuja and Nairobi, and small flames where wildfires were reported. The panels are panes of glass with the colors blurred behind them.](../docs/browser-close.jpg)

Where the app has a key for the same thing it is the same, but for two: the app turns the globe with `T` and flies home with `G`. `3` is the app's for salt and dust together, which is not here.

The globe stops turning while someone steers it. Two seconds after the last touch it turns on from where it was left, and the closer the view, the slower. With Reduce Motion it stands still unless Turn the Globe is switched on, and a change of view is made at once, or by fading out and in.

**Subject and Layers.** Aerosols, Weather, Events and All Layers, each with its layers and Take Turns. A subject comes back as it was left. Take Turns shows one layer for each loop and changes at its end, with a cut and a short wait while the next one is fetched.

**On the Globe.**

- City names at five densities: Only Yours, Fewer, Standard, More and Most.
- Country borders. With them off, a closer view still has its coast lines.
- Storms and wildfires, where they can explain something in the field: storms over sea salt, water vapor and rain, fires over carbon aerosols, and both over all aerosols. The Events subject always has them on.
- Day and Night: Off, At the Time Shown, or Now.
- Your own cities and a home, by a name, by latitude and longitude, or with the browser's own location. The home's value stands under its name, and its 30-day line in the menu and in the chart, unless Chart Shows says the global mean.
- Fly Home, or Fly Here to any of your cities. The globe goes there in 4 seconds, stays 20 and comes back. Back to the Globe, Escape, or choosing the same city again brings it back early. A drag ends the visit where it is.

**Panels and Sizes.** Around the globe stand the dataset, the date, the color scale, the three global numbers, the 30-day chart over its timeline, How It Is Made and the sources. Dataset Details is off until it is turned on. Each can be turned on or off, and left and right swapped. There are three sizes of text and of the globe, and Put Everything Back. The globe never moves for a panel: one that has no room beside it is in the menu instead, and so are all but the color scale and the timeline on a phone (pictured below). Press or drag on the chart or the timeline, or use the arrow keys, Page Up, Page Down, Home and End on its knob, to go to a time. A day outside the days that are playing first brings in 10 or 30.

![The page on a phone: the layer, Dust, and the date at the top, then the whole globe centered on Africa with orange and gold dust over the Sahara, then the color scale as a bar, the timeline, a short credit, and the buttons Dust, Play, Tour and Options.](../docs/browser-phone.jpg)

**Appearance.** The themes Night, Dusk, Day, and Match This Device, which is Day while the device asks for light pages and Night otherwise. Five sets of colors: By Layer, Neon, Aurora, Ember and Soft. City Lights, Dark Land (Plain Land by day) or Outlines. Five views, from the Arctic to the Antarctic: where the whole globe is seen from, and goes back to.

**Playback.** The newest 3, 10 or 30 days, at 2, 8 or 40 seconds a day. Fast needs 2.6 to 4.4 MB a second, by the layer, and the loop waits where the connection is slower. At Slow the page draws at most 30 frames a second, which looks the same, except on tour or while the view itself moves. Lighter draws at most 30 frames a second and fewer pixels, with the same fields, numbers and colors. Automatic turns it on where the browser says that the device has less than 8 GB of memory. Safari and Firefox do not say, so there it is off. Copy Link gives an address with the layer and the settings, and the time if the page is paused. Where the browser does not let the page copy, the link is put in the address bar.

What a person chooses is kept in this browser and is in the link, but for what is private: their cities, their home, its value and line, and Lighter. A link cannot set those either. An address can be written by hand too, in the words of the app's `--snapshot`: `?theme=day&colors=neon&globe=outlines&from=north&borders=0&daylight=now`.

## Beside the app

For the same picture from the app, copy the app's fields, which only reads its folder:

    web/tools/sample.sh "$HOME/Library/Application Support/SeaSaltBackground" salt dust rain

It takes the newest 24 fields of each layer, which is three days, into `web/data`. Add `--count 240` for all 30 days. The page does not read these copies. Then give `--snapshot` the folder `web/data/rain` and a PHASE. The app's 30 days end at the newest field, so count the hours from your time to the newest field in the folder:

    PHASE = 1 - hours / 717

717 hours are the 239 steps of 3 hours in 30 days. With rain up to 20270101_0730, 20261230_2230 is 33 hours earlier, so its PHASE is 1 - 33/717 = 0.953975. Halfway to the next field it is 1 - 31.5/717. The globe is turned the same way if the folder starts at the same field as the days chosen on the page, and has no gaps.

## What is true of it

**The fields.** They are a model's, and nothing here is a measurement.

- Each field is exactly as stored at its own time. Stopped, the globe is the field its date names: Pause goes to the nearest one. While it plays, the date is that of the nearest field, and the frames between two fields are an estimate, which the page says: the app's own `salt_motion` from `Sources/SaltCore`, compiled to WebAssembly, drawn by a port of `saltDepth`.
- Movement is never worked out across a missing field or from the end of the loop to its start, which is a cut. Beside a missing or damaged field the nearest one is held for its own hours, and then the globe is bare and the words say there is no field. The loop waits at a field until the next one and the movement to it are ready.
- Only the fields near the moment on screen are fetched and kept: the one just passed, one before it and five after, with the movement between them. That is at most 7 fields and 6 movements, 17 MB of graphics memory, however many days there are.
- While it can be seen, the page reads the layer's list again every 15 minutes. New fields come in when the loop starts again, or at once with Check for New Data Now, which keeps the time shown.

**The numbers and the chart** are those of the layer's index for the field that the date names, in the app's words and rounding. A dash stands where there is none. The chart leaves a gap where a field is missing and never draws across it. With How It Is Made or Sources off, or without room for them, a short credit stays, with the lines on the estimated motion and on the numbers.

**A value at home** is the model's, in the cell that holds the place, in the field on screen. The 30-day line is known only for the cells of the 561 cities of `resources/cities.txt`, from `data/v1/<layer>/places.bin`. Any other place has its value now, and the words "No 30-day line for this spot".

**Your cities and your home** stay in this browser (`geos.v1` in its local storage). Nothing is sent anywhere. The browser's location is asked for only when Use My Location is pressed, and is rounded to two decimals. The browser supplies it; where it gets it from is the browser's affair. A name is looked up in the page's own list, `js/places/world.txt`: 7,342 places of Natural Earth's populated places (1:10m, public domain), made by `tools/search.py` of this repository and fetched only when the search is opened (317 kB, 127 kB compressed). Smaller towns, such as Paris in Texas, are not in it; type their coordinates.

**Storms and wildfires** are reports, not part of the model, and not warnings. NASA's Earth Observatory Natural Event Tracker (EONET) lists them from others, such as GDACS, JTWC and IRWIN, and calls its places and times approximate. A line names who reported what the layer shows, and the menu says when the list was fetched.

- A storm has the tropical cyclone symbol, turned as the air turns on its side of the equator: filled where the last report up to the time shown gives 64 knots or more, a ring where it gives less, and a thin ring with a dash where it gives no wind. Its track joins the reports of the last 5 days, with a bead on each there is room for. The path between two reports is not known. Where they are more than 9 hours apart the line is thin and dashed, and where they are more than a day apart there is none, and no storm.
- A fire has a flame in three sizes, with steps at 10,000 and 50,000 hectares, by the largest area reported up to then, or only its outline where none is. It is there on the day of its report only, and not at the Fast speed, where a day is too short to read. Fires under 5,000 hectares are left out.
- At most six events have a name at once, one for fires that share a name. Where names would meet, the home's comes first, then those of events, then the other cities. None lies over the words or panes of the page. An event's name that finds no place is left out, and only its symbol shows. Without the list the page works as before, and the menu says that there is none.

**The look.** In Night and Dusk more is brighter. Day is a light page with a sunlit globe, no city lights, and more is darker. The theme, colors and globe never change the data or its scale. The sun's place is worked out from the time alone, to about 0.01 degrees. At the Time Shown is not drawn at the Fast speed or with Reduce Motion, and neither of the two in Day. With Now a line says "Sunlight: now" and the time in UTC, because the date is that of the data. A look that the browser refuses goes back to the one before, and the menu says so.

**The glass.** The menu, the lists and the controls are panes of glass in the style of the Mac's menus, and so is what is behind each panel close to the Earth and on tour. They are drawn with the globe: what is behind a pane is bent at its rim, blurred in the middle and lit along the edge. Outside the panes not one pixel of the globe changes. Bright parts are held down under the words, so that the faintest words of the menu keep a contrast of 4.5 to 1 in the flat middle of a pane. **Colors under the glass are therefore not those of the scale.** Read values beside the panes, not through them. For those who ask for less transparency or more contrast, the panes are solid.

**The closer view.** The app's own closer view enlarges the picture within the same disc. Here the camera, which stands 6 Earth radii from the middle of the Earth, comes down with the same lens, so the horizon flattens and leaves the screen. The whole globe keeps shaders of its own with the app's numbers. Closer, the coasts are lines, as the borders are, because the map of the land would show its steps.

It stops where one step of the model's grid, 0.25° from row to row, is 8 points high on the screen, which makes a cell 10 points wide at the equator. The smallest things the model holds are a few cells across and still have a shape there. At 16 points they were only blurs. On a very large screen it goes on to where the Earth fills the screen, which is 15 points on one of 3840 by 2160. Between the cells' values the colors are only interpolated. The app's smooth curve, which the whole globe keeps, dips below every value beside a very steep edge. Closer, where that would show as black spots, it stays within the four values around.

**Where it comes from.** The projection, speeds, colors, words, names, flight, events and panels are ported from the app, and many tests compare the two. Change them there first: `Layers.cpp` and `Shaders.hpp`, `Theme.swift`, `Cities.swift`, `Flight.swift`, `Events.swift`, `EventsLayer.swift`, `About.swift` and `Menu.swift`. Unlike the app, the globe does not fade at the ends of the loop.

## The tour

The tour goes to where the layer is strongest, for a page left running as a background. The controls go, and every panel keeps the place it has outside the tour. One more panel, at the foot between the others, has the day of the loop, the place, and why it is there. A card there says at the start what the tour does, once the first place is on screen. In a small window, where there is no room between the others, the layer, the date, the color scale and this panel stand in one column at the left, with a short credit, and the globe beside them. The layer and the days are then chosen under Options. On a phone it takes the place of the sources, and the credit stands where the controls were. Only the Date leaves the globe, the date in large and that credit. City names and events follow their own switches.

![The tour over West Africa, closer in, with orange and gold dust from the Sahara out to the Atlantic. The controls are gone and the panels stay around the globe as panes of glass. One at the foot says: Day 1 of 29, near Sokoto, 13° N, 6° E, strongest average for dust in the four fields from 2 Dec, 09:00 UTC.](../docs/browser-tour.jpg)

The reason names the fields that chose the place, because they are four fields and not the whole day. A city is named if it is within 1,000 km, from the page's public list and never a home.

A key, a click, a touch or a move of the mouse brings the controls back for eight seconds, and longer under a resting mouse, and the tour's panel then has Next day and "Why here?", which gives the averages. Steering the globe ends the tour.

Its rule: **each day, in UTC, the tour goes to the place whose average over the 1,500 km around it, in the day's first four fields, is greatest, and it stays where it is while the average there is at least nine tenths of that.**

- The places are 2° of latitude by 2.5° of longitude apart, from 89°S and 178.75°W: 90 rows of 144, each on the center of one of the field's cells. Where two are equal, the one farther south, then farther west, is taken.
- What is averaged is every cell of the field, 0.25° by 0.3125°, as stored. A cell counts when its center is within 1,500 km of the place, on a sphere of 6,371 km radius, and it is weighted by its area, the cosine of its latitude. The four fields count alike. One that is missing is left out.
- The page works this out from the fields themselves (`js/broad.js`), and the same numbers decide whether it stays. The single highest value of a field, which the numbers beside the globe name, plays no part: a few strong cells do not make a strong region.
- A day's first four fields are always among those kept near the moment on screen, so nothing more is fetched or kept. On a slow connection the loop waits at the start of a day until they are here.
- The first and last day go with the day beside them if they are not whole. A tour begun in the middle of a day takes the next four fields for its first place. If fewer than four are left in that day, the day after goes with it too, so the tour keeps that first place through the whole of the next day. A day without fields changes nothing.
- The start of the loop takes the greatest average whatever was before, so from there the same fields always give the same path.

The glide to the next place begins with the day, takes the short way round, turns at about 30 degrees a second at most and rises over a long way. While it holds a place, the view sways by 5 degrees to either side and comes closer and goes back, once in about 48 seconds. The Earth's disc is then 0.65 to 0.83 of the screen's shorter side in radius, so that its edge, coasts or lights tell where it is, and the place stands above the middle, clear of the date.

Time runs at 3 seconds a field, a third of the usual speed, because closer in everything crosses the screen faster. The tour takes 30 days, in about 12 minutes, since three have only a few places. Its days are its own, usually 29, because a first or last day that is not whole goes with the one beside it. On a phone it takes 10 days, unless 30 are chosen. With Reduce Motion it holds still, and fades out at one place and in at the next.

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

- **To read:** `options`, `clock`, `camera`, `reel`, `core`, `globe`, `layers`, `names` (the layers that are there), `layer`, `index` (the layer's list: all 30 days, whatever is playing), `slots`, `size` and `disc` (the page and the whole globe, in points), `sight`, `moment`, `look`, `colors`, `pace`, `isTour`, `isHome` (the whole globe is shown), `isNarrow` (a phone), `column` (points at the left that the tour's column takes in a small window, or 0), `status`, `asked` (the address's words), `glass.regions()`.
- **To do:** `choose(layer)`, `reload()` (reads the list again, keeps the time), `seek(time)`, `pause(isPaused)`, `fly(view or function, seconds)`, `seeWhole()`, `whole()` (as the button: ends the tour too), `setLook(look)`, `say(words)`, `refresh()` (the menu and controls), `link()`.
- **Data:** `address("events.json")` gives a file's address. `await values([cellOf(latitude, longitude), …])` gives `{ time, values }` of the field nearest in time, or null while it is not here. `cellOf` is in `js/cells.js`. A file that is missing must leave the page working.

A part may put something of its own on `page` for others. Who reads it must do without it:

- `page.cities`: the 561 cities, each `{ name, latitude, longitude }`.
- `page.homeSeries`: `{ name, layer, fields: [{ time, value }], words }`, or null without a home. `fields` is null where there is no line, and `words` says why. After a change of it, `page.refresh()` and `page.redraw()`.
- `page.homeName`: the box `{ left, top, right, bottom }` of the home's name, or of the city being visited, in this frame. Names of events keep clear of it. Null without one.
- `page.events.shown`: the events of the last frame, each `{ box, opacity, marks, markOpacity }` with boxes as `{ x, y, width, height }`. The home's name goes to another side of its dot for them.

### Another frame

Paused, the page draws nothing. `page.redraw()` asks for one frame. For a movement, answer true from `isMoving`. For a clock, call `page.redrawIn(60)` in each `frame`. Use `moment.elapsed` and not a count of frames, and under Reduce Motion (`page.camera.isCalm`) move nothing.

### Options

    { id: "names", group: "On the Globe", order: 20, kind: "switch", name: "City Names", key: "l", default: true }

- `kind` is `switch`; `one`, with `values: [{ value, name, words, key, isOff }]`; `action`, with `run(page)`; `view`, with `build(page)` that gives an element for the menu and `update(page, element)`; or `data`, for what the menu does not show, with `accepts(value)`.
- `group` is one of those in `js/menu.js`. `order` sorts within it, across parts. Options with the same `heading` stand under it. `words` is a line under the name.
- `name`, `words`, `values` and `default` may be functions of `page`. `enabled(page)` false dims a row, and `isHidden(page)` leaves it out. `closes` shuts the menu after a press.
- `key` is one key for the whole page. `o`, `,`, `p` and `t` (the tour) are taken, and so are the globe's: arrows, `+`, `-`, `0`, Home, Escape. Two options with one key fail a test.
- `bar: { order, name, isWide, stays }` also puts it among the controls on the page, with `isWide` not on a phone. It is there only while it is enabled, or with `stays` dimmed while it is not.

`page.options.get(id)`, `set(id, value)`, `reset(ids)` and `on(id, fn)` do the rest, and an option of a part that is not there is `undefined`. The address (`?names=0`) comes first, then what this browser keeps, then the default. What a person chooses is kept. What the page does by itself is set with `set(id, value, false)`, which is not. `link()` leaves out every `data` option and every one with `isPrivate`, and neither is read from the address: a home is one of these.

### Slots

`page.slots` are `data`, `date`, `now` (a line under the date), `method`, `legend`, `sources` at the left edge, `numbers`, `chart` at the right, `tour` and `sheet`. An empty one takes no room. Add your own element to a slot and never clear it: another part may have one there. Put each label directly above its value.

No words can move the globe on a wide screen: it keeps clear of four fixed boxes in `index.html` and of nothing else. So ask `page.fits("legend")` from `arranged` whether a panel is clear of the globe and the other words, and where it is not, hide it and show it in the menu as a `view`. Under 600 points wide the globe fills the width between the words above and below, `method` and `numbers` are not shown, `chart` has only the timeline, and `legend` has 80 points of height kept for it.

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

The page's own boxes are its slots, the controls and every pane with `data-glass`. Of the tour's slot only the words count, because the shade under them goes over the whole width.

### The glass pass

`page.globe.setPost(pass)` sets `{ prepare({ width, height, ratio }), isActive, target, draw(encoder, view) }`. While it is active the globe is drawn into its texture `target` and it draws the screen, and `body` has the class `lens`, under which the panes' own glass is left out. Its colors are `--tint` and `--light` of `css/page.css`, read before the next frame after a change of look. Where the tint is lighter than the words, the pane is a light one. Words of the page under the menu or a list are cut out there, because they are not in the globe's picture and could not be bent. Frames then follow every animation of the page. While the canvas fades, for a cut under Reduce Motion, the pass is passed over.

Night with City Lights and no sun is `shaders/globe.wgsl` with its own pipelines. Every other look is `shaders/look.wgsl`, whose pipelines are made when a look is first chosen; the old look stays until they are ready, and then everything changes in one frame. The picture of the city lights is let go while no look shows it.

A theme's page color is also in a few lines at the top of `index.html`, so that a page kept in Day does not open black. A test compares them with `js/look/style.js`.

## What is not there

- The app's forecast, satellite rain, satellites, clouds and gases, and salt and dust together.
- A way to draw without WebGPU.

## What was not tested

- Safari and Firefox, and with Safari the pinch on a trackpad. The page was only run in Chrome on a Mac, with Apple's graphics processor.
- A real phone or touch screen, and how long a phone takes to make a look. Touches were only sent by Chrome's own tools.
- A whole loop of the tour run live. Parts were run, and the path of every layer over the month was worked out outside the page, with the page's own code.
- The tour live on a slow connection. That the loop waits is tested with made-up fields only.
- Copying a link in a browser that a person uses.
- New fields arriving from a live bucket, and the request to EONET itself, which has only been made to a stand-in.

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

It also writes `places.bin` of each layer, the 30 days at the cells of the listed cities, and with `--events ADDRESS`, as `publish.sh` has it, `data/v1/events.json`, asked for at most every six hours. When that fails the last list stays and the fields are published without it. The first list comes from the app's own, without any network:

    node web/fetcher/fetch.mjs --from FOLDER --events-from FOLDER/events.json --out NEW-FOLDER

`.github/workflows/fields.yml` does all of that. It runs only by hand until the repository variable `FIELDS_ON` is `true`, and it needs the variable `R2_BUCKET` and the secrets `R2_ACCOUNT_ID`, `R2_ACCESS_KEY_ID` and `R2_SECRET_ACCESS_KEY`.
