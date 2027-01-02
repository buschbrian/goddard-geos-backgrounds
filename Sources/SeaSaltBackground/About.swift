import AppKit

/// The About window: what the data is, how it is drawn and who made it.
@MainActor
enum About {
    private static func number(_ value: Float) -> String { String(format: "%g", value) }

    /// The app's name and version, as its bundle states them. Empty for a binary run outside a bundle.
    static func release(_ info: [String: Any]?) -> String {
        guard let name = info?["CFBundleName"] as? String, let version = info?["CFBundleShortVersionString"] as? String else { return "" }
        return "\(name), version \(version)."
    }

    /// Headings and their paragraphs. **Bold** and [links](https://nasa.gov) are Markdown.
    static func sections(_ offer: Offer) -> [(heading: String, paragraphs: [String])] {
        let isOn = offer.unconfirmed == .on, hasUnchecked = offer.unchecked == .on
        func only(_ words: String) -> String { isOn ? words : "" }
        func unchecked(_ words: String) -> String { hasUnchecked ? words : "" }
        let all = [
            ("What you see", [
                release(Bundle.main.infoDictionary),
                "Output of NASA's GEOS Forward Processing system (GEOS-FP), a model of the atmosphere that takes in observations. It is model output, not measurements.\(only(" One layer, \(Species.observedRain.name.lowercased()), is not from the model. It is an estimate made from satellite observations."))",
                "This is an independent app. It is not made, sponsored or endorsed by NASA or its Goddard Space Flight Center.",
            ]),
            ("The layers", [
                "Subject in the menu groups the layers, and the menu lists those of the one you choose: Aerosols, Weather\(unchecked(", Gases")), Events\(only(", Satellites")) or All Layers. Each opens on the layer you last chose there. Take Turns goes through the layers of the subject, one for each loop.",
                "**Sea salt and dust.** Optical depth at 550 nm, a measure of how much the particles dim sunlight on its way through the air. It has no unit. SSEXTTAU and DUEXTTAU in tavg3_2d_aer_Nx, three-hour averages.",
                "**Water vapor.** Total water vapor in the air column, in kg/m². TQV in inst3_2d_asm_Nx, instants three hours apart.",
                "**Carbon.** Organic, black and brown carbon optical depth, added together. It comes from fire smoke, plants and pollution, so it is not all smoke. OCEXTTAU plus BCEXTTAU plus BREXTTAU in tavg3_2d_aer_Nx.",
                "**Sulfate and nitrate.** Their optical depths, added together. Both come from people and from nature. SUEXTTAU plus NIEXTTAU in tavg3_2d_aer_Nx.",
                "**All aerosols.** Optical depth of every kind of particle in total. TOTEXTTAU in tavg3_2d_aer_Nx.",
                "**Rain and snow.** Total precipitation as millimeters of water per hour. PRECTOT in tavg3_2d_smp_Nx, three-hour averages.",
                only("**Satellite rain and snow.** NASA's IMERG estimate from the GPM satellites, for the same three hours as the layer above, so the two can be compared. It is not model output, and it is not a direct measurement. IMERG merges microwave and infrared observations from many satellites and uses rain gauges for calibration. Between satellite passes it moves the rain along, with motion from GEOS-FP, so the two layers are not fully independent. This is the Early Run, GPM_3IMERGHHE, the first version out. The app reads the values from the colors of the pictures in NASA's Global Imagery Browse Services (GIBS), to within 3% up to 53 mm/h, where the colors end, and averages six half-hours. IMERG's grid is 0.1°, and each cell of the model's grid gets the mean of what it covers. The pictures are clear below 0.1 mm/h, and clear counts as none. So a mean under 0.1 mm/h includes half-hours or pixels that were clear: no rain, rain under 0.1 mm/h or, beyond 60° from the equator, perhaps no estimate. It is a minimum. The last color means at least 53 mm/h and counts as that, so the strongest rain can be too low. The app takes the time of a picture as the start of its half-hour. NASA's list of times and its catalog fit that, but no NASA page says so."),
                unchecked("**Not yet checked: clouds, ozone and carbon monoxide.** These three layers have not yet been checked against NASA's fields, and their color scales are estimates. They are switched on by hand until that is done."),
                unchecked("**Clouds.** The share of the sky covered by cloud at any height in the model, from 0 to 100 percent. CLDTOT in tavg1_2d_rad_Nx, a fraction that the app multiplies by 100. NASA averages it over each hour. The app shows one hour in every three, the middle one of the three hours that the other averages cover, such as 13:00–14:00 UTC, and the other two are not shown. These are the model's own clouds, not satellite pictures."),
                unchecked("**Ozone.** All the ozone in the column of air, from the ground to the top of the atmosphere, in Dobson units. One Dobson unit is as much ozone as would make a layer a hundredth of a millimeter thick if all of it were brought to the ground at 0 °C. Most of it is high in the stratosphere, so this is not the ozone people breathe. TO3 in inst3_2d_asm_Nx, instants three hours apart. NASA's model takes in satellite observations of ozone from OMPS and MLS."),
                unchecked("**Carbon monoxide.** The weight of this gas in the column of air above each square meter, in grams. COCL in tavg3_2d_chm_Nx, three-hour averages in kg/m², which the app multiplies by 1,000. It comes from fires and from burning fuel, and some forms in the air from other gases. It is the whole column, not what is at the ground, and not air quality advice. NASA's list of what GEOS-FP takes in names no carbon monoxide, but no NASA page was found that says it is left uncorrected."),
            ]),
            ("How it is made", [
                "NASA's model works out the weather with hybrid 4D-EnVar data assimilation, which fits it to observations such as radiosondes (weather balloons) and satellite radiances. The particles come from its aerosol part, GOCART-2G. The model's grid is about 12.5 km. Its output here is on a grid of 0.3125° by 0.25° (1152 by 721 points).",
                "Of the particles, only the total optical depth is fitted to observations. How much of it is salt, dust or another kind is the model's own. Rain and snow are the model's own too, not radar or rain gauges.",
                "Dataset Details, under Panels and Sizes in the menu, shows these names and codes beside the globe.",
            ]),
            ("Color", [
                "Each layer has its own fixed color scale, so equal brightness does not mean equal amounts. Water vapor uses a linear scale that is clear below \(number(Species.vapor.bottom)) kg/m². \(isOn ? "Both layers of rain and snow use one" : "Rain and snow uses a") logarithmic scale that is clear below \(number(Species.rain.bottom)) mm/h\(only(", so the same amount has the same color in both")).\(unchecked(" Clouds use a linear scale from 0 to \(number(Species.clouds.top)) percent. Ozone and carbon monoxide are everywhere, so their linear scales are clear below \(number(Species.ozone.bottom)) Dobson units and \(number(Species.carbonMonoxide.bottom)) g/m². These three scales are estimates, not yet checked against NASA's fields.")) The others use square-root scales.",
                "The scales end at \(number(Species.salt.top)) for salt, \(number(Species.dust.top)) for dust, \(number(Species.carbon.top)) for carbon, \(number(Species.sulfateNitrate.top)) for sulfate and nitrate, \(number(Species.allAerosols.top)) for all aerosols, \(number(Species.vapor.top)) kg/m² for vapor\(hasUnchecked ? "," : " and") \(number(Species.rain.top)) mm/h for \(only("both layers of "))rain and snow\(unchecked(", \(number(Species.ozone.top)) Dobson units for ozone and \(number(Species.carbonMonoxide.top)) g/m² for carbon monoxide")). Above that the color only gets slightly lighter, or darker in the Day theme, where darker means more.",
                "Shown together, salt and dust share one cube-root scale. Equal distance along the two scales means equal amounts, and overlapping color is an average of the two that leans toward the one with more. On the shared scale the color stops changing at \(number(Species.sharedTop)).",
                "Theme, Colors, Globe and View in the menu change only how the data is drawn, never the data or its scale.",
            ]),
            ("The numbers", [
                "This app computes the numbers and the chart from those fields, weighted by the cosine of latitude: the global mean, the share of the globe above a level (0.1, \(number(Species.vapor.shareLevel)) kg/m² for water vapor\(hasUnchecked ? "," : " or") \(number(Species.rain.shareLevel)) mm/h for \(only("both layers of "))rain and snow\(unchecked(", \(number(Species.clouds.shareLevel))% for clouds, \(number(Species.ozone.shareLevel)) Dobson units for ozone or \(number(Species.carbonMonoxide.shareLevel)) g/m² for carbon monoxide"))), and the maximum with its place.\(unchecked(" Clouds have no place for theirs, because many places are fully covered at once.")) They describe the nearest NASA field, not the picture drawn between two fields.\(only(" For satellite rain and snow they cover only 60° north to 60° south, because IMERG has less to go on nearer the poles.")) Where the corners beside the globe are too small, the data panels are left out. Panels and Sizes in the menu turns each one on or off, swaps the left and right sides, and sets the size of the words and the globe. With Sources or all the panels off, a short credit stays. Without room beside the globe, as on an upright screen, the legend and the numbers are in the corners, and only the top and bottom rows swap.",
            ]),
            ("Time and speed", [
                "The loop covers the newest \(FieldWindow.days) days, \(FieldWindow.count) fields three hours apart, in UTC. Most layers are averages over three hours, so the time shown is the period, such as 21:00–24:00 UTC. \(hasUnchecked ? "Clouds are averages over one hour, so their period is that hour. Water vapor and ozone are values at one moment, so they have one time" : "Water vapor is a value at one moment, so it has one time").",
                "At the Normal speed a day takes 8 seconds and the \(FieldWindow.days) days about 4 minutes. Fast is 2 seconds a day and Slow is 40.",
                "The globe turns once in \(FieldWindow.days) days so that every side is seen. That is a camera move, not the Earth's rotation.",
                "Day and night at the time shown goes round the Earth once in each day of the loop. It is not drawn at the Fast speed, where a day is too short to follow, paused or not, or with Reduce Motion on.",
            ]),
            ("Movement", [
                "The grid is 0.3125° by 0.25°, about 17 miles north to south. Between two times, the app estimates how what is shown moved and slides the two neighboring fields along that path. The fields on either side help shape the curve. The movement is an estimate, not NASA's wind.",
                "Blending softens fine detail, so the app restores that contrast on average. That is also an estimate, not detail from NASA.",
                "Each layer fades out where a field is missing and at the end of each loop.",
            ]),
            ("Forecast", [
                "5-Day Forecast in the menu adds 5 days of any layer but \(hasUnchecked ? "water vapor, clouds, ozone\(isOn ? "," : " and") carbon monoxide" : "water vapor")\(only(" and satellite rain and snow")) after the newest assimilated field, all from one GEOS-FP forecast run. NASA says these forecasts are experimental and produced for research purposes only, and does not recommend using them for anything else.",
                "The word Forecast, the dashed part of the timeline and a hollow marker show when they are on screen. The \(FieldWindow.days)-day numbers leave them out.",
            ]),
            ("Events", [
                "The Events subject always shows names of storms and large wildfires, and Storms and Wildfires in the menu adds them to any other subject. They come from NASA's Earth Observatory Natural Event Tracker (EONET). They are reports, not part of the model, and most come from the Global Disaster Awareness and Coordination System, with others from the Joint Typhoon Warning Center and Integrated Reporting of Wildfire Information. Volcanoes are left out, because GEOS-FP does not include single eruptions. EONET calls its places and times approximate, for general information only and not official. They are not warnings: for those, follow your national weather service and local authorities.",
                "Storms and fires have slanted names in colors of their own, magenta for storms and orange (red in the Day theme) for fires. A storm's mark is the tropical cyclone symbol, turning as the air does on its side of the equator. Its body is filled where the last report gives a wind of hurricane force, \(number(Float(NaturalEvent.hurricane))) knots or more, a ring where it gives less, and a thin ring with a dash in it where no wind is reported. In the same way a fire with no area reported yet is only the outline of a flame. The beads behind a storm are its earlier reported places, up to \(number(Float(NaturalEvent.tail / NaturalEvent.day))) days back. The line joins the reports, and the path between them is not known. It is thin and dashed where reports are more than \(number(Float(NaturalEvent.cadence / 3_600))) hours apart, and ends where they are more than a day apart. A fire's flame has three sizes by reported area, with steps at 10,000 and 50,000 hectares. Winds and areas are as EONET lists them from those who reported them, and never from the model.",
                "A storm moves in a straight line between reports at most a day apart. A fire shows only on the day of its report, and not at the Fast speed, where a day is too short to read.",
                "Only a few are shown at once, and an event near something seen in a field is not proof that it caused it.",
            ]),
            ("Satellites", [
                only("The Satellites subject always shows scientific satellites, and Satellites in the menu adds them to any other subject. They are shown where they are now, by the real clock, not on the date of the globe. One line under the title says so, with the time in UTC and then the day of the colors on the globe. Under it is a card about one satellite in view, and every \(Int(Spotlight.seconds)) seconds about the next: its name and mission, who runs it, its launch, what it is for, its height and the place beneath it, and where its position is from. The card stands where Dataset Details would be. With every panel off the line stays and the card goes."),
                only("They are the \(Satellite.all.count) spacecraft in the first table below, while NASA's Satellite Situation Center lists positions of them for now. Commercial satellites are left out. Of a satellite the center stops listing, nothing is shown, and the last known place is not kept."),
                only("A diamond is a satellite in a low orbit, at its true height over the globe, with a trail of where it has just been. It is hidden while it is behind the Earth. A triangle is one much farther out, such as a weather satellite that stays over one place. At true scale it would be off the screen, so it is drawn at the place beneath it, without a trail. Satellites of one family that are close together share a mark and a count. Every satellite over the face of the globe has its mark, except while that would cover the symbol of a storm or a fire, and one beside the globe only in the sky that the panels leave free around it. A name shows only where there is room for it. \"With 2 more\" after a name counts others close to it. Names of cities and events make room for the marks."),
                only("Positions are from [NASA's Satellite Situation Center](https://sscweb.gsfc.nasa.gov/), two minutes apart for low orbits and four for the others. They are asked for about every \(Int(SatelliteFeed.after - SatelliteStore.spare) / 3_600) hours, a little more than a day ahead. The center [marks those ahead as predictive](https://sscweb.gsfc.nasa.gov/sscweb_data_provenance.html). Between two points the app places a satellite on the arc between them, within about 3 km for low orbits, and never past the last point. That is only the error of placing it between two points: no figure was found for the error of the predictions themselves. The center is closed for maintenance on one Wednesday a month. Without positions for now there are no marks, and the line says that they are not available."),
                only("NASA names \(Satellite.all.filter(\.feeds).count) of them, by name, series or constellation, among the sources of observations for GEOS-FP, in its list for version 5.43.0: Metop-B, NOAA-20, NOAA-21 and the six COSMIC-2 satellites. It also names GOES-16, which has since gone into storage in orbit. A satellite seen near something in a field does not mean that it observed it, or that the model used it there."),
                only("The facts in the tables were gathered on 1 January 2027, and each row links to its source. A date links to the source of the launch. A satellite that is not simply at work has a note under its name. That the others work mostly rests on pages of their agencies that have no date. What could not be confirmed says so or is left out."),
            ]),
            ("The globe", [
                "City Lights is a fixed picture from 2016, and every place is shown at night unless day and night is on. In it the land is tinted a cooler blue and Antarctica is darkened, so that the data and the lights stand out. The Day theme leaves the lights out.",
                "Day and night lights the side of the Earth where the sun is up, at the time shown or now, and leaves the city lights to the other side. With Now a line on screen says that the sunlight is of this moment, and gives the time in UTC, because the date shown is that of the data. The app works out the sun's place from the date and time. The sun is that of one moment, although most layers are averages over three hours. The twilight band, from a sun 6 degrees above the horizon to 12 below, is this app's choice, and so are the brightness of the ground and of the blue rim. The blue air around the globe is bright where it is day. The colors of the data stay the same. The Day theme is sunlit all round.",
                "On the Night and Dusk themes coastlines are darkened under every layer, only where it has color, so that the land can be found beneath it. The Day theme and Outlines draw coastlines everywhere.",
            ]),
            ("City names", [
                "Capitals and other cities, to find your way by, in upright letters with a dot. How Many Cities in the menu shows fewer or more, and where two names would meet only one shows. Your home comes first, then storms and fires, then the other cities. Their places are from [Natural Earth](https://www.naturalearthdata.com/), which is in the public domain.",
                "Add a City in the menu puts your own on the globe, and Set Home City does so in a color of its own. Only Yours leaves out all the others. The name you type goes to Apple's map service to find the place. A latitude and longitude are not sent, nor is any text with more than one number, and the list of your cities stays on this Mac.",
                "Fly Home and Fly Here in the menu bring the globe round to one of your cities and closer for 20 seconds, then let it go again. Up close the model's cells of about 17 miles look soft, because no detail is made up to fill them. With Reduce Motion on, the globe fades to the closer view instead.",
            ]),
            ("Over your home city", [
                "With a home city set, its name carries the model's value for the field nearest the time shown, and the \(FieldWindow.days)-day chart can draw that value instead of the global mean.\(only(" For satellite rain and snow it is IMERG's estimate instead. Where every picture was clear, or all but a little, it says under 0.1 mm/h, and farther than 60° from the equator it is a dash, because there the pictures do not tell no rain from no estimate.")) It is the value for a cell about 17 miles across at Utah's latitude, wider toward the equator. It is not a measurement at the city and not air quality advice.",
                "\(hasUnchecked ? "Optical depth, ozone and carbon monoxide are" : "Optical depth is") for the whole column of air, not what is at the ground. A dash, or a gap in the chart, means the field is not here or is still being read. Value at Home, in the city's submenu, turns the number off. Panels and Sizes chooses what the chart shows.",
            ]),
            ("Country borders", [
                "Faint lines, also from Natural Earth, at 1:50 million. They show who holds the land in fact, disputed ones are dashed, and they are not a statement by this app or NASA.",
            ]),
            ("On this Mac", [
                "A layer is downloaded when you first choose it, and goes on loading behind another you choose after it: about \(LayerState.size(Species.salt.downloadBytes)), or \(LayerState.size(Species.sulfateNitrate.downloadBytes)) for sulfate and nitrate\(isOn ? "," : " and") \(LayerState.size(Species.carbon.downloadBytes)) for carbon\(only(" and \(LayerState.size(Species.observedRain.downloadBytes)) for satellite rain and snow")). Each keeps about \(LayerState.size(FieldStore.fileSize * FieldWindow.count)) on disk, and more with a forecast.",
                "Compress Stored Data in the menu keeps the fields in about half that space. It is lossless: every value comes back exactly, and each compressed field is read back and compared before it replaces the original. Turned off, it leaves what is compressed as it is. An older version of this app cannot read compressed fields and would download them again.",
                "If Reduce Motion is on in System Settings, the globe stays still and only the data moves. Turn the Globe in the menu changes that.",
            ]),
            ("Credit and sources", [
                "The GEOS data used in this project have been provided by the Global Modeling and Assimilation Office (GMAO) at NASA Goddard Space Flight Center through the online data portal in the NASA Center for Climate Simulation.",
                only("Satellite rain and snow: The IMERG data were provided by the NASA/Goddard Space Flight Center's Mesoscale Atmospheric Processes Laboratory and PPS, which develop and compute IMERG as a contribution to GPM, and archived at the NASA GES DISC. We acknowledge the use of imagery provided by services from NASA's Global Imagery Browse Services (GIBS), part of NASA's Earth Science Data and Information System (ESDIS)."),
                only("The dataset: Huffman, G.J., E.F. Stocker, D.T. Bolvin, E.J. Nelkin, J. Tan, 2024: GPM IMERG Early Precipitation L3 Half Hourly 0.1 degree x 0.1 degree V07. Greenbelt, MD, Goddard Earth Sciences Data and Information Services Center (GES DISC). doi:10.5067/GPM/IMERG/3B-HH-E/07"),
                "Lights: NASA's Black Marble, NASA Earth Observatory images by Joshua Stevens, using Suomi NPP VIIRS data from Miguel Román, NASA GSFC.",
                "City names, coastlines and country borders: made with Natural Earth, public domain.",
                "Storms and wildfires: NASA's Earth Observatory Natural Event Tracker (EONET), which lists reports from others. Most are from the Global Disaster Awareness and Coordination System (GDACS). The rest are from the Joint Typhoon Warning Center (JTWC), Integrated Reporting of Wildfire Information (IRWIN) and others. The line on screen names the sources of the events for the layer shown.",
                only("Satellites: positions from NASA's Satellite Situation Center, a service of NASA's Space Physics Data Facility. The facts about each are from the pages linked in the tables."),
                "Places you type: found by Apple's map service.",
                "Drawing: Apple's metal-cpp, Apache License 2.0.",
                "[NASA Global Modeling and Assimilation Office](https://gmao.gsfc.nasa.gov/)",
                "[GEOS near-real-time data and NASA's notes on its use](https://gmao.gsfc.nasa.gov/gmao-products/geos-near-real-time-data-products/)",
                "[NASA Center for Climate Simulation](https://www.nccs.nasa.gov/)",
                only("[NASA IMERG](https://gpm.nasa.gov/data/imerg)"),
                only("[NASA GIBS](https://nasa-gibs.github.io/gibs-api-docs/)"),
                "[NASA Earth Observatory: the night lights picture](https://science.nasa.gov/earth/earth-observatory/night-light-maps-open-up-new-applications-90008/)",
                "[Natural Earth](https://www.naturalearthdata.com/)",
                "[NASA EONET](https://eonet.gsfc.nasa.gov/)",
                "[GDACS](https://www.gdacs.org/)",
                "[JTWC](https://www.metoc.navy.mil/jtwc/jtwc.html)",
                "[IRWIN](https://www.wildfire.gov/application/irwin-integrated-reporting-wildfire-information)",
                "[metal-cpp](https://developer.apple.com/metal/cpp/)",
            ]),
        ]
        return all.map { ($0.0, $0.1.filter { !$0.isEmpty }) }.filter { !$0.1.isEmpty }
    }

    static func text(_ offer: Offer) -> NSAttributedString {
        let all = NSMutableAttributedString()
        func add(_ words: NSAttributedString, before: CGFloat, after: CGFloat) {
            let style = NSMutableParagraphStyle()
            (style.paragraphSpacingBefore, style.paragraphSpacing, style.lineSpacing) = (before, after, 3)
            let start = all.length
            all.append(words)
            all.append(NSAttributedString(string: "\n"))
            all.addAttribute(.paragraphStyle, value: style, range: NSRange(location: start, length: all.length - start))
        }
        for (i, section) in sections(offer).enumerated() {
            add(NSAttributedString(string: section.heading, attributes: [.font: NSFont.systemFont(ofSize: 20, weight: .semibold), .foregroundColor: NSColor.labelColor]),
                before: i == 0 ? 0 : 16, after: 6)
            for paragraph in section.paragraphs { add(words(paragraph), before: 0, after: 8) }
            if section.heading == "Satellites" { addSatellites(to: all) }
        }
        return all
    }

    private static func words(_ paragraph: String, size: CGFloat = 15) -> NSAttributedString {
        let markdown = try! AttributedString(markdown: paragraph, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)), line = NSMutableAttributedString()
        for run in markdown.runs {
            let isBold = run.inlinePresentationIntent?.contains(.stronglyEmphasized) ?? false
            var look: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: isBold ? .semibold : .regular), .foregroundColor: NSColor.labelColor]
            look[.link] = run.link
            line.append(NSAttributedString(string: String(markdown[run.range].characters), attributes: look))
        }
        return line
    }

    /// Those shown, those away from the Earth, and those the center has no positions of.
    private static func addSatellites(to all: NSMutableAttributedString) {
        func rows(_ list: [Satellite], _ last: (Satellite) -> String) -> [[String]] {
            var out: [[String]] = [], before: [String] = []
            for one in list {
                let date = one.launchDay.map { day in one.launchSource.map { "[\(day)](\($0))" } ?? day } ?? "Not confirmed"
                let facts = [one.operators.joined(separator: ", "), date, "\(last(one)) [Source](\(one.source))"], note = one.shortStatus.map { "\n\($0)" } ?? ""
                // Satellites of one family that share every fact share a row.
                if facts == before, note.isEmpty { out[out.count - 1][0] += ", **\(one.name)**" } else { out.append(["**\(one.name)**\(note)"] + facts) }
                before = note.isEmpty ? facts : []
            }
            return out
        }
        addTable([["**Satellite**", "**Operators**", "**Launched**", "**What it is for**"]] + rows(Satellite.all, \.card), to: all)
        all.append(words("The center also lists \(Satellite.away.count) spacecraft that are not around the Earth, so they are not on the globe.\n"))
        addTable([["**Spacecraft**", "**Operators**", "**Launched**", "**Where it is**"]] + rows(Satellite.away) { "\($0.where ?? "")." }, to: all)
        for paragraph in [
            "Some well-known satellites are missing because the center had no positions of them on 1 January 2027. It did not list GPM, Terra, Sentinel-6, ICESat-2, SMAP, SWOT, PACE, NISAR, Hubble, CYGNSS, OCO-2, Swift, Fermi, TESS, NuSTAR or Webb.",
            "Its positions had ended for Suomi NPP, DSCOVR, EZIE, Chandra, Parker Solar Probe, the Lunar Reconnaissance Orbiter and two of the Cluster satellites. That does not mean that these have stopped working.",
        ] { all.append(words(paragraph + "\n")) }
    }

    private static func addTable(_ rows: [[String]], to all: NSMutableAttributedString) {
        let table = NSTextTable()
        table.numberOfColumns = 4
        table.setContentWidth(100, type: .percentageValueType)
        for (r, row) in rows.enumerated() {
            for (c, cell) in row.enumerated() {
                let block = NSTextTableBlock(table: table, startingRow: r, rowSpan: 1, startingColumn: c, columnSpan: 1), style = NSMutableParagraphStyle()
                block.setContentWidth([24, 22, 16, 38][c], type: .percentageValueType)
                block.setWidth(5, type: .absoluteValueType, for: .padding)
                block.setWidth(r == 0 ? 1 : 0.5, type: .absoluteValueType, for: .border, edge: .maxY)
                block.setBorderColor(.separatorColor)
                style.textBlocks = [block]
                let words = NSMutableAttributedString(attributedString: words(cell, size: 13))
                words.append(NSAttributedString(string: "\n"))
                words.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: words.length))
                all.append(words)
            }
        }
        all.append(NSAttributedString(string: "\n", attributes: [.font: NSFont.systemFont(ofSize: 8)]))
    }

    static func makeWindow(_ offer: Offer) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 720), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true)
        window.title = "About the Data"
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 420, height: 300)
        let scroll = NSTextView.scrollableTextView(), words = scroll.documentView as! NSTextView
        // Asking for it turns the view to the older TextKit, which is the one that draws tables.
        _ = words.layoutManager
        words.isEditable = false
        words.isSelectable = true
        words.textContainerInset = NSSize(width: 26, height: 24)
        words.textStorage!.setAttributedString(text(offer))
        words.setAccessibilityLabel("About the data")
        window.contentView = scroll
        window.initialFirstResponder = words
        return window
    }

    /// Never shown, because the app has no menu bar of its own. It gives the window the usual keys.
    static func makeKeys() -> NSMenu {
        let edit = NSMenu(title: "Edit"), main = NSMenu()
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        main.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit
        return main
    }
}
