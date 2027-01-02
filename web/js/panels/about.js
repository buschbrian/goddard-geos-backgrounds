// About the Data, from About.swift. Change it there first. What only the app can do is left out, and what differs in a browser says so.
// **Bold** and [links](https://nasa.gov) are as there. parts() takes them apart, so that no text is ever read as HTML.
import { LAYERS } from "../layers.js";
import { LEVEL } from "./figures.js";

const { salt, dust, vapor, carbon, rain, "sulfate-nitrate": sulfate, "all-aerosols": all } = LAYERS;
/** What the page may have besides the globe, its layers and its panels. A sentence about a thing is there only with it. */
export const FEATURES = ["playback", "look", "sun", "events", "places", "tour"];

/** Headings and their paragraphs. */
export function about(features = FEATURES) {
  const only = (feature, words, otherwise = "") => (features.includes(feature) ? words : otherwise);
  return [
    ["What you see", [
      "Output of NASA's GEOS Forward Processing system (GEOS-FP), a model of the atmosphere that takes in observations. It is model output, not measurements.",
      "This is an independent page. It is not made, sponsored or endorsed by NASA or its Goddard Space Flight Center.",
    ]],
    ["The layers", [
      only("playback", "Subject in the menu groups the layers, and the menu lists those of the one you choose: Aerosols, Weather, Events or All Layers. Each opens on the layer you last chose there. Take Turns goes through the layers of the subject, one for each loop."),
      "**Sea salt and dust.** Optical depth at 550 nm, a measure of how much the particles dim sunlight on its way through the air. It has no unit. SSEXTTAU and DUEXTTAU in tavg3_2d_aer_Nx, three-hour averages.",
      "**Water vapor.** Total water vapor in the air column, in kg/m². TQV in inst3_2d_asm_Nx, instants three hours apart.",
      "**Carbon.** Organic, black and brown carbon optical depth, added together. It comes from fire smoke, plants and pollution, so it is not all smoke. OCEXTTAU plus BCEXTTAU plus BREXTTAU in tavg3_2d_aer_Nx.",
      "**Sulfate and nitrate.** Their optical depths, added together. Both come from people and from nature. SUEXTTAU plus NIEXTTAU in tavg3_2d_aer_Nx.",
      "**All aerosols.** Optical depth of every kind of particle in total. TOTEXTTAU in tavg3_2d_aer_Nx.",
      "**Rain and snow.** Total precipitation as millimeters of water per hour. PRECTOT in tavg3_2d_smp_Nx, three-hour averages.",
    ]],
    ["How it is made", [
      "NASA's model works out the weather with hybrid 4D-EnVar data assimilation, which fits it to observations such as radiosondes (weather balloons) and satellite radiances. The particles come from its aerosol part, GOCART-2G. The model's grid is about 12.5 km. Its output here is on a grid of 0.3125° by 0.25° (1152 by 721 points).",
      "Of the particles, only the total optical depth is fitted to observations. How much of it is salt, dust or another kind is the model's own. Rain and snow are the model's own too, not radar or rain gauges.",
      "Dataset Details, under Panels and Sizes in the menu, shows these names and codes.",
    ]],
    ["Color", [
      `Each layer has its own fixed color scale, so equal brightness does not mean equal amounts. Water vapor uses a linear scale that is clear below ${vapor.bottom} kg/m². Rain and snow uses a logarithmic scale that is clear below ${rain.bottom} mm/h. The others use square-root scales.`,
      `The scales end at ${salt.top} for salt, ${dust.top} for dust, ${carbon.top} for carbon, ${sulfate.top} for sulfate and nitrate, ${all.top} for all aerosols, ${vapor.top} kg/m² for vapor and ${rain.top} mm/h for rain and snow. ${only("look", "Above that the color only gets slightly lighter, or darker in the Day theme, where darker means more.", "Above that the color only gets slightly lighter.")}`,
      only("look", "Theme, Colors, Globe and View in the menu change only how the data is drawn, never the data or its scale."),
    ]],
    ["The numbers", [
      `This project computes the numbers and the chart from those fields, weighted by the cosine of latitude: the global mean, the share of the globe above a level (${LEVEL("salt")}, ${LEVEL("vapor")} kg/m² for water vapor or ${LEVEL("rain")} mm/h for rain and snow), and the maximum with its place. They describe the nearest NASA field, not the picture drawn between two fields. The chart always covers the newest 30 days and marks the part that is playing. Where there is no room for a panel beside the globe, it is in the menu. Panels and Sizes in the menu turns each one on or off, swaps the left and right sides, and sets the size of the words and the globe. With Sources or all the panels off, a short credit stays.`,
    ]],
    ["Time and speed", [
      "The loop covers the newest 3, 10 or 30 days, with fields three hours apart, in UTC. Most layers are averages over three hours, so the time shown is the period, such as 21:00–24:00 UTC. Water vapor is a value at one moment, so it has one time.",
      only("playback", "At the Normal speed a day takes 8 seconds and the 30 days about 4 minutes. Fast is 2 seconds a day and Slow is 40.", "A day takes 8 seconds and the 30 days about 4 minutes."),
      "The globe turns once in the time that 30 days take at the usual speed, so that every side is seen, and more slowly in a closer view. That is a camera move, not the Earth's rotation.",
      only("sun", "Day and night at the time shown goes round the Earth once in each day of the loop. It is not drawn at the Fast speed, where a day is too short to follow, paused or not, or with Reduce Motion on."),
    ]],
    ["The tour", [
      only("tour", "Each day, in UTC, the tour goes to the place whose average over the 1,500 km around it, in the day's first four fields, is greatest. It stays where it is while the average there is at least nine tenths of that. A first or last day that is not whole goes with the day beside it. This project works the places out from the model's fields. They are where the layer is strongest in the model, not places that NASA has named."),
    ]],
    ["Movement", [
      "The grid is 0.3125° by 0.25°, about 17 miles north to south. Between two times, the page estimates how what is shown moved and slides the two neighboring fields along that path. The fields on either side help shape the curve. The movement is an estimate, not NASA's wind.",
      "Blending softens fine detail, so the page restores that contrast on average. That is also an estimate, not detail from NASA.",
      "Where a field is missing, the nearest one is held for its own hours. Past that the globe is bare, and the words say that there is no field. The loop starts again with a cut.",
      "Up close the model's cells of about 17 miles look soft, because no detail is made up to fill them.",
    ]],
    ["Events", [
      only("events", `Names of storms and large wildfires are on the globe, storms over sea salt, water vapor and rain, fires over carbon, and both over all aerosols. Storms and Wildfires in the menu turns them off, ${only("playback", "but not in the Events subject, which always shows them", "and on again")}. They come from NASA's Earth Observatory Natural Event Tracker (EONET). They are reports, not part of the model, and most come from the Global Disaster Awareness and Coordination System, with others from the Joint Typhoon Warning Center and Integrated Reporting of Wildfire Information. Volcanoes are left out, because GEOS-FP does not include single eruptions. EONET calls its places and times approximate, for general information only and not official. They are not warnings: for those, follow your national weather service and local authorities.`),
      only("events", `Storms and fires have slanted names in colors of their own, magenta for storms and orange${only("look", " (red in the Day theme)")} for fires. A storm's mark is the tropical cyclone symbol, turning as the air does on its side of the equator. Its body is filled where the last report gives a wind of hurricane force, 64 knots or more, a ring where it gives less, and a thin ring with a dash in it where no wind is reported. In the same way a fire with no area reported yet is only the outline of a flame. The beads behind a storm are its earlier reported places, up to 5 days back. The line joins the reports, and the path between them is not known. It is thin and dashed where reports are more than 9 hours apart, and ends where they are more than a day apart. A fire's flame has three sizes by reported area, with steps at 10,000 and 50,000 hectares. Winds and areas are as EONET lists them from those who reported them, and never from the model.`),
      only("events", "A storm moves in a straight line between reports at most a day apart. A fire shows only on the day of its report, and not at the Fast speed, where a day is too short to read."),
      only("events", "Only a few are shown at once, and an event near something seen in a field is not proof that it caused it."),
    ]],
    ["The globe", [
      `${only("sun", "City Lights is a fixed picture from 2016, and every place is shown at night unless day and night is on.", "City Lights is a fixed picture from 2016, and every place is shown at night.")} In it the land is tinted a cooler blue and Antarctica is darkened, so that the data and the lights stand out.${only("look", " The Day theme leaves the lights out.")}`,
      only("sun", "Day and night lights the side of the Earth where the sun is up, at the time shown or now, and leaves the city lights to the other side. With Now a line on screen says that the sunlight is of this moment, and gives the time in UTC, because the date shown is that of the data. The page works out the sun's place from the date and time. The sun is that of one moment, although most layers are averages over three hours. The twilight band, from a sun 6 degrees above the horizon to 12 below, is this project's choice, and so are the brightness of the ground and of the blue rim. The blue air around the globe is bright where it is day. The colors of the data stay the same. The Day theme is sunlit all round."),
      only("look", "On the Night and Dusk themes coastlines are darkened under every layer, only where it has color, so that the land can be found beneath it. The Day theme and Outlines draw coastlines everywhere.", "Coastlines are darkened under every layer, only where it has color, so that the land can be found beneath it."),
    ]],
    ["City names", [
      only("places", "Capitals and other cities, to find your way by, in upright letters with a dot. How Many Cities in the menu shows fewer or more, and where two names would meet only one shows. Your home comes first, then storms and fires, then the other cities. Their places are from [Natural Earth](https://www.naturalearthdata.com/), which is in the public domain."),
      only("places", "Add a City in the menu puts your own on the globe, and Set Home City does so in a color of its own. Only Yours leaves out all the others. A place is found in this page's own list, or by a latitude and longitude that you type. Neither is sent anywhere, and the list of your cities stays in this browser."),
      only("places", "Fly Home and Fly Here in the menu bring the globe round to one of your cities and closer for 20 seconds, then let it go again. With Reduce Motion on, the globe fades to the closer view instead."),
    ]],
    ["Over your home city", [
      only("places", "With a home city set, its name carries the model's value for the field nearest the time shown, and the 30-day chart can draw that value instead of the global mean. It is the value for a cell about 17 miles from north to south, which is about 22 miles wide at the equator and narrower toward the poles. It is not a measurement at the city and not air quality advice."),
      only("places", "Optical depth is for the whole column of air, not what is at the ground. A dash, or a gap in the chart, means the field is not here or is still being read. Value at Home, under Your Cities in the menu, turns the number off. Panels and Sizes chooses what the chart shows."),
    ]],
    ["Country borders", [
      "Faint lines, also from Natural Earth, at 1:50 million. They show who holds the land in fact, disputed ones are dashed, and they are not a statement by this page or NASA.",
    ]],
    ["In this browser", [
      "The page reads fields that this project has copied from NASA's server, so what you look at is not asked of NASA. Only the fields near the moment shown are downloaded, and more days need more of them.",
      `If Reduce Motion is on in your system's settings, the globe stays still and only the data moves${only("playback", ", unless Turn the Globe is switched on")}.`,
    ]],
    ["Credit and sources", [
      "The GEOS data used in this project have been provided by the Global Modeling and Assimilation Office (GMAO) at NASA Goddard Space Flight Center through the online data portal in the NASA Center for Climate Simulation.",
      "Lights: NASA's Black Marble, NASA Earth Observatory images by Joshua Stevens, using Suomi NPP VIIRS data from Miguel Román, NASA GSFC.",
      only("places", "City names, coastlines and country borders: made with Natural Earth, public domain.", "Coastlines and country borders: made with Natural Earth, public domain."),
      only("events", "Storms and wildfires: NASA's Earth Observatory Natural Event Tracker (EONET), which lists reports from others. Most are from the Global Disaster Awareness and Coordination System (GDACS). The rest are from the Joint Typhoon Warning Center (JTWC), Integrated Reporting of Wildfire Information (IRWIN) and others. The line on screen names the sources of the events for the layer shown."),
      "[NASA Global Modeling and Assimilation Office](https://gmao.gsfc.nasa.gov/)",
      "[GEOS near-real-time data and NASA's notes on its use](https://gmao.gsfc.nasa.gov/gmao-products/geos-near-real-time-data-products/)",
      "[NASA Center for Climate Simulation](https://www.nccs.nasa.gov/)",
      "[NASA Earth Observatory: the night lights picture](https://science.nasa.gov/earth/earth-observatory/night-light-maps-open-up-new-applications-90008/)",
      "[Natural Earth](https://www.naturalearthdata.com/)",
      only("events", "[NASA EONET](https://eonet.gsfc.nasa.gov/)"),
      only("events", "[GDACS](https://www.gdacs.org/)"),
      only("events", "[JTWC](https://www.metoc.navy.mil/jtwc/jtwc.html)"),
      only("events", "[IRWIN](https://www.wildfire.gov/application/irwin-integrated-reporting-wildfire-information)"),
      "[The source code of this page](https://github.com/buschbrian/geos-visualization-background)",
    ]],
  ].map(([heading, paragraphs]) => ({ heading, paragraphs: paragraphs.filter(Boolean) })).filter(({ paragraphs }) => paragraphs.length);
}

/** A paragraph as runs of text, each plain, bold or a link. */
export const parts = (paragraph) => paragraph.split(/(\*\*.+?\*\*|\[[^\]]+\]\(https:\/\/[^)\s]+\))/).filter(Boolean).map((run) => {
  const link = /^\[([^\]]+)\]\((https:\/\/[^)\s]+)\)$/.exec(run);
  return link ? { text: link[1], href: link[2] } : run.startsWith("**") && run.endsWith("**") ? { text: run.slice(2, -2), isBold: true } : { text: run };
});
