import AppKit

/// The About window: what the data is, how it is drawn and who made it.
@MainActor
enum About {
    private static func number(_ value: Float) -> String { String(format: "%g", value) }

    /// Headings and their paragraphs. **Bold** and [links](https://nasa.gov) are Markdown.
    static var sections: [(heading: String, paragraphs: [String])] {
        [
            ("What you see", [
                "Output of NASA's GEOS Forward Processing system (GEOS-FP), a model of the atmosphere that takes in observations. It is model output, not measurements.",
                "This app is not made or endorsed by NASA.",
            ]),
            ("The layers", [
                "Subject in the menu groups the layers, and the menu lists those of the one you choose: Aerosols, Weather, Events or All Layers. Each opens on the layer you last chose there. Take Turns goes through the layers of the subject, one for each loop.",
                "**Sea salt and dust.** Optical depth at 550 nm, a measure of how much the particles dim sunlight on its way through the air. SSEXTTAU and DUEXTTAU in tavg3_2d_aer_Nx, three-hour averages.",
                "**Water vapor.** Total water vapor in the air column, in kg/m². TQV in inst3_2d_asm_Nx, instants three hours apart.",
                "**Carbon.** Organic, black and brown carbon optical depth, added together. It comes from fire smoke, plants and pollution, so it is not all smoke. OCEXTTAU plus BCEXTTAU plus BREXTTAU in tavg3_2d_aer_Nx.",
                "**Sulfate and nitrate.** Their optical depths, added together. Both come from people and from nature. SUEXTTAU plus NIEXTTAU in tavg3_2d_aer_Nx.",
                "**All aerosols.** Optical depth of every kind of particle in total. TOTEXTTAU in tavg3_2d_aer_Nx.",
                "**Rain and snow.** Total precipitation as millimeters of water per hour. PRECTOT in tavg3_2d_smp_Nx, three-hour averages.",
            ]),
            ("Color", [
                "Each layer has its own fixed color scale, so equal brightness does not mean equal amounts. Water vapor uses a linear scale that is clear below \(number(Species.vapor.bottom)) kg/m². Rain and snow use a logarithmic scale that is clear below \(number(Species.rain.bottom)) mm/h. The others use square-root scales.",
                "The scales end at \(number(Species.salt.top)) for salt, \(number(Species.dust.top)) for dust, \(number(Species.carbon.top)) for carbon, \(number(Species.sulfateNitrate.top)) for sulfate and nitrate, \(number(Species.allAerosols.top)) for all aerosols, \(number(Species.vapor.top)) kg/m² for vapor and \(number(Species.rain.top)) mm/h for rain and snow. Above that the color only gets slightly lighter, or darker in the Day theme, where darker means more.",
                "Shown together, salt and dust share one cube-root scale. Equal distance along the two scales means equal amounts, and overlapping color is an average of the two that leans toward the one with more. On the shared scale the color stops changing at \(number(Species.sharedTop)).",
                "Theme, Colors, Globe and View in the menu change only how the data is drawn, never the data or its scale.",
            ]),
            ("The numbers", [
                "This app computes the numbers and the chart from those fields, weighted by the cosine of latitude. They describe the nearest NASA field, not the picture drawn between two fields. Where the corners beside the globe are too small, the data panels are left out. Panels and Sizes in the menu turns each one on or off, swaps the left and right sides, and sets the size of the words and the globe. With Sources or all the panels off, a one-line credit stays. Without room beside the globe, as on an upright screen, the legend and the numbers are in the corners, and only the top and bottom rows swap.",
            ]),
            ("Time and speed", [
                "The loop covers the newest \(FieldWindow.days) days, \(FieldWindow.count) fields three hours apart, in UTC. Most layers are averages over three hours, so the time shown is the period, such as 21:00–24:00 UTC. Water vapor is a value at one moment, so it has one time.",
                "At the Normal speed a day takes 8 seconds and the \(FieldWindow.days) days about 4 minutes. Fast is 2 seconds a day and Slow is 40.",
                "The globe turns once in \(FieldWindow.days) days so that every side is seen. That is a camera move, not the Earth's rotation.",
            ]),
            ("Movement", [
                "The grid is 0.3125° by 0.25°, about 17 miles north to south. Between two times, the app estimates how what is shown moved and slides the two neighboring fields along that path. The fields on either side help shape the curve. The movement is an estimate, not NASA's wind.",
                "Blending softens fine detail, so the app restores that contrast on average. That is also an estimate, not detail from NASA.",
                "Each layer fades out where a field is missing and at the end of each loop.",
            ]),
            ("Forecast", [
                "5-Day Forecast in the menu adds 5 days of any layer but water vapor after the newest assimilated field, all from one GEOS-FP forecast run. NASA says these forecasts are experimental and produced for research purposes only.",
                "The word Forecast, the dashed part of the timeline and a hollow marker show when they are on screen. The \(FieldWindow.days)-day numbers leave them out.",
            ]),
            ("Events", [
                "The Events subject always shows names of storms and large wildfires, and Storms and Wildfires in the menu adds them to any other subject. They come from NASA's Earth Observatory Natural Event Tracker (EONET). They are reports, not part of the model, and most come from the Joint Typhoon Warning Center and the Global Disaster Alert and Coordination System. Volcanoes are left out, because GEOS-FP does not include single eruptions. EONET calls its places and times approximate, and for general information only.",
                "Storms and fires have slanted names in colors of their own, magenta for storms and orange (red in the Day theme) for fires. A storm's mark is the tropical cyclone symbol, turning as the air does on its side of the equator. Its body is filled where the last report gives a wind of hurricane force, \(number(Float(NaturalEvent.hurricane))) knots or more, a ring where it gives less, and missing where no wind is reported. The beads behind it are its earlier reported places, up to \(number(Float(NaturalEvent.tail / NaturalEvent.day))) days back. The line joins the reports, and the path between them is not known. It is open where reports are more than \(number(Float(NaturalEvent.cadence / 3_600))) hours apart. A fire's flame has three sizes by reported area, with steps at 10,000 and 50,000 hectares. Winds and areas are as EONET lists them from those who reported them, and never from the model.",
                "A storm moves in a straight line between reports at most a day apart. A fire shows only on the day of its report, and not at the Fast speed, where a day is too short to read.",
                "Only a few are shown at once, and an event near something seen in a field is not proof that it caused it.",
            ]),
            ("The globe", [
                "City Lights is a fixed picture from 2016, so with it every place is shown at night all the time. There the land is tinted a cooler blue and Antarctica is darkened, so that the data and the lights stand out. The Day theme leaves the lights out.",
                "On the Night and Dusk themes coastlines are darkened under water vapor and under salt and dust together, where color can hide the land. The Day theme and Outlines draw coastlines for every layer.",
            ]),
            ("City names", [
                "Capitals and other cities, to find your way by, in upright letters with a dot. How Many Cities in the menu shows fewer or more, and where two names would meet only one shows. Your home comes first, then storms and fires, then the other cities. Their places are from [Natural Earth](https://www.naturalearthdata.com/), which is in the public domain.",
                "Add a City in the menu puts your own on the globe, and Set Home City does so in a color of its own. Only Yours leaves out all the others. The name you type goes to Apple's map service to find the place. A latitude and longitude are not sent, nor is any text with more than one number, and the list of your cities stays on this Mac.",
                "Fly Home and Fly Here in the menu bring the globe round to one of your cities and closer for 20 seconds, then let it go again. Up close the model's cells of about 17 miles look soft, because no detail is made up to fill them. With Reduce Motion on, the globe fades to the closer view instead.",
            ]),
            ("Over your home city", [
                "With a home city set, its name carries the model's value for the field nearest the time shown, and the \(FieldWindow.days)-day chart can draw that value instead of the global mean. It is the model's value for a cell about 17 miles across at Utah's latitude, wider toward the equator. It is not a measurement at the city and not air quality advice.",
                "Optical depth is for the whole column of air, not what is at the ground. A dash, or a gap in the chart, means the field is not here or is still being read. Value at Home, in the city's submenu, turns the number off. Panels and Sizes chooses what the chart shows.",
            ]),
            ("Country borders", [
                "Faint lines, also from Natural Earth, at 1:50 million. They show who holds the land in fact, disputed ones are dashed, and they are not a statement by this app or NASA.",
            ]),
            ("On this Mac", [
                "A layer is downloaded when you first choose it, and goes on loading behind another you choose after it: about \(LayerState.size(Species.salt.downloadBytes)), or \(LayerState.size(Species.sulfateNitrate.downloadBytes)) for sulfate and nitrate and \(LayerState.size(Species.carbon.downloadBytes)) for carbon. Each keeps about \(LayerState.size(FieldStore.fileSize * FieldWindow.count)) on disk, and more with a forecast.",
                "If Reduce Motion is on in System Settings, the globe stays still and only the data moves. Turn the Globe in the menu changes that.",
            ]),
            ("Credit and sources", [
                "The GEOS data used in this project have been provided by the Global Modeling and Assimilation Office (GMAO) at NASA Goddard Space Flight Center through the online data portal in the NASA Center for Climate Simulation.",
                "Lights: NASA's Black Marble, NASA Earth Observatory images by Joshua Stevens, using Suomi NPP VIIRS data from Miguel Román, NASA GSFC.",
                "City names, coastlines and country borders: made with Natural Earth, public domain.",
                "Storms and wildfires: NASA's Earth Observatory Natural Event Tracker (EONET), which lists reports from others. Most are from the Global Disaster Alert and Coordination System (GDACS). Others are from the Joint Typhoon Warning Center (JTWC) and Integrated Reporting of Wildfire Information (IRWIN). The line on screen names the sources of the events for the layer shown.",
                "Places you type: found by Apple's map service.",
                "Drawing: Apple's metal-cpp, Apache License 2.0.",
                "[NASA Global Modeling and Assimilation Office](https://gmao.gsfc.nasa.gov/)",
                "[GEOS near-real-time data and NASA's notes on its use](https://gmao.gsfc.nasa.gov/gmao-products/geos-near-real-time-data-products/)",
                "[NASA Center for Climate Simulation](https://www.nccs.nasa.gov/)",
                "[NASA Earth Observatory: the night lights picture](https://science.nasa.gov/earth/earth-observatory/night-light-maps-open-up-new-applications-90008/)",
                "[Natural Earth](https://www.naturalearthdata.com/)",
                "[NASA EONET](https://eonet.gsfc.nasa.gov/)",
                "[GDACS](https://www.gdacs.org/)",
                "[JTWC](https://www.metoc.navy.mil/jtwc/jtwc.html)",
                "[IRWIN](https://irwin.doi.gov/observer/)",
                "[metal-cpp](https://developer.apple.com/metal/cpp/)",
            ]),
        ]
    }

    static var text: NSAttributedString {
        let all = NSMutableAttributedString()
        func add(_ words: NSAttributedString, before: CGFloat, after: CGFloat) {
            let style = NSMutableParagraphStyle()
            (style.paragraphSpacingBefore, style.paragraphSpacing, style.lineSpacing) = (before, after, 3)
            let start = all.length
            all.append(words)
            all.append(NSAttributedString(string: "\n"))
            all.addAttribute(.paragraphStyle, value: style, range: NSRange(location: start, length: all.length - start))
        }
        for (i, section) in sections.enumerated() {
            add(NSAttributedString(string: section.heading, attributes: [.font: NSFont.systemFont(ofSize: 20, weight: .semibold), .foregroundColor: NSColor.labelColor]),
                before: i == 0 ? 0 : 16, after: 6)
            for paragraph in section.paragraphs {
                let markdown = try! AttributedString(markdown: paragraph, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
                let line = NSMutableAttributedString()
                for run in markdown.runs {
                    let isBold = run.inlinePresentationIntent?.contains(.stronglyEmphasized) ?? false
                    var look: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 15, weight: isBold ? .semibold : .regular), .foregroundColor: NSColor.labelColor]
                    look[.link] = run.link
                    line.append(NSAttributedString(string: String(markdown[run.range].characters), attributes: look))
                }
                add(line, before: 0, after: 8)
            }
        }
        return all
    }

    static func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 680, height: 720), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: true)
        window.title = "About the Data"
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 420, height: 300)
        let scroll = NSTextView.scrollableTextView(), words = scroll.documentView as! NSTextView
        words.isEditable = false
        words.isSelectable = true
        words.textContainerInset = NSSize(width: 26, height: 24)
        words.textStorage!.setAttributedString(text)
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
