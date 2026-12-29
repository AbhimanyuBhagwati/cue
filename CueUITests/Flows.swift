import XCTest

/// Uses the app the way a person would: everything is tapped, dragged and typed.
class Flow: XCTestCase {
    let app = XCUIApplication()
    override func setUp() { continueAfterFailure = false }

    func start(_ demo: String? = nil, _ more: [String] = []) {
        app.launchArguments = ["-silent", "YES", "-fresh", "YES"] + (demo.map { ["-demo", $0] } ?? []) + more
        app.launch()
        XCTAssert(app.textFields["search"].waitForExistence(timeout: 15))
    }
    func picture(_ name: String) { let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a) }
    func until(_ what: String, _ test: () -> Bool, line: UInt = #line) { until(5, what, test, line: line) }
    func until(_ seconds: Double, _ what: String, _ test: () -> Bool, line: UInt = #line) {
        let end = Date().addingTimeInterval(seconds)
        while !test() { if Date() > end { picture("missing"); return XCTFail("not in \(seconds) s: \(what)", line: line) }; usleep(100_000) }
    }
    func row(_ title: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title + ", ")).firstMatch }
    var title: String { app.staticTexts["title"].exists ? app.staticTexts["title"].label : "" }
    var play: XCUIElement { app.buttons["play"] }
    var scrubber: XCUIElement { app.descendants(matching: .any)["scrubber"].firstMatch }
    /// Seconds into the song, as the screen says.
    var seconds: Int {
        let v = scrubber.value as? String ?? "", p = v.components(separatedBy: " of ")[0].split(separator: ":").compactMap { Int($0) }
        return p.count == 2 ? p[0] * 60 + p[1] : -1
    }
    var queue: XCUIElement { app.collectionViews["queue"] }
    var titles: [String] { queue.cells.allElementsBoundByIndex.compactMap { $0.staticTexts.firstMatch.exists ? $0.staticTexts.firstMatch.label : nil } }
    func open() { app.buttons["mini"].firstMatch.exists ? app.buttons["mini"].firstMatch.tap() : app.descendants(matching: .any)["mini"].firstMatch.tap(); until(4, "the player is open") { play.exists && play.isHittable } }
}

final class Playing: Flow {
    func testFromListToPlayerAndBack() {
        start()
        row("Lanterns").tap()
        open()
        until("Lanterns plays") { title == "Lanterns" && play.label == "Pause" }
        picture("player")
        let a = seconds; until(5, "time goes on") { seconds > a }
        play.tap(); until("paused") { play.label == "Play" }
        let b = seconds; sleep(2); XCTAssertEqual(seconds, b, "paused, and time stands still")
        play.tap(); until("plays again") { play.label == "Pause" }
        app.buttons["Next song"].firstMatch.tap(); until("the next in the alphabet") { title == "Last Ferry" }
        app.buttons["Back"].tap(); until("and back") { title == "Lanterns" }
        // To two thirds of the song with a finger, then to its start with Back.
        let s = scrubber
        s.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.3)).press(forDuration: 0.05, thenDragTo: s.coordinate(withNormalizedOffset: CGVector(dx: 0.66, dy: 0.3)))
        until("two thirds in") { seconds >= 45 && seconds <= 62 }
        app.buttons["Back"].tap(); until("back to its start") { seconds <= 2 && title == "Lanterns" }
        // Pulled down, and the bar is there again.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).press(forDuration: 0.02, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)))
        until("closed") { !play.exists }
        XCTAssert(app.textFields["search"].isHittable && app.buttons["Albums"].isHittable, "and the list is back")
        picture("list")
        // The bar pulled up opens it too.
        let mini = app.descendants(matching: .any)["mini"].firstMatch
        mini.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.02, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)))
        until("open again") { play.exists && play.isHittable }
        sleep(1)      // it still slides for a moment, and the test would aim at where the button was
        app.buttons["Close the player"].tap(); until("closed") { !play.exists }
    }

    func testOneSongFlowsIntoTheNext() {
        start("play,open")
        until("the album plays") { title == "First Ferry" }
        let s = scrubber
        s.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.3)).tap()
        until(9, "the second song by itself") { title == "Salt on the Window" }
        XCTAssertEqual(play.label, "Pause")
        // Repeat this song: it begins again.
        app.buttons["Repeat"].tap(); app.buttons["Repeat"].tap()
        until("this song") { app.buttons["Repeat"].value as? String == "This song" }
        s.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.3)).tap()
        until(9, "from the start") { seconds < 5 }
        XCTAssertEqual(title, "Salt on the Window")
        app.buttons["Repeat"].tap(); until("off") { app.buttons["Repeat"].value as? String == "Off" }
        // Asleep after this song.
        app.buttons["More"].firstMatch.tap(); app.buttons["Sleep timer"].tap(); app.buttons["After this song"].tap()
        until("it says so") { app.staticTexts["Stops after this song"].exists }
        s.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.3)).tap()
        until(9, "it stops") { play.label == "Play" }
        XCTAssertNotEqual(title, "Salt on the Window", "and the next one waits")
    }

    func testStaysWhereItWas() {
        start("play,open")
        until("plays") { title == "First Ferry" }
        scrubber.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
        until("in the middle") { seconds >= 20 }
        play.tap(); sleep(2)
        let s = seconds
        app.terminate()
        app.launchArguments = ["-silent", "YES"]
        app.launch()
        XCTAssert(app.descendants(matching: .any)["mini"].firstMatch.waitForExistence(timeout: 10), "the song is still there")
        open()
        XCTAssertEqual(title, "First Ferry"); XCTAssertEqual(seconds, s, "at the same second"); XCTAssertEqual(play.label, "Play", "and it waits")
        play.tap(); until(6, "goes on from there") { seconds > s && seconds < s + 10 }
    }
}

final class Pulling: Flow {
    /// A pull must not count as a tap on the cover too, and the way out always works.
    func testPullsAreNotTaps() {
        start("play")
        var taps = 0, stuck = 0
        for i in 0..<6 {
            app.descendants(matching: .any)["mini"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.02, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)))
            until("open") { play.exists && play.isHittable }; sleep(1)
            if app.buttons["cover"].label != "Cover" { taps += 1; app.buttons["cover"].tap(); sleep(1) }
            if i % 2 == 0 { app.buttons["Close the player"].tap() }
            else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).press(forDuration: 0.02, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85))) }
            sleep(1)
            if play.exists && play.isHittable { stuck += 1; app.buttons["Close the player"].tap(); sleep(1) }
        }
        let a = XCTAttachment(string: "AUDIT pulls: \(taps) of 6 were also a tap, \(stuck) of 6 did not close"); a.name = "pulls"; a.lifetime = .keepAlways; add(a)
        XCTAssertEqual(taps, 0); XCTAssertEqual(stuck, 0)
    }
}

final class Tapping: Flow {
    /// Every tap counts, also while everything moves.
    func testNoTapIsLost() {
        start("play,open,sound")
        until("plays") { play.exists && play.label == "Pause" }
        var lost = 0
        for _ in 0..<12 { let was = play.label; play.tap(); usleep(350_000); if play.label == was { lost += 1 } }
        for _ in 0..<12 { let b = app.buttons["Shuffle"].firstMatch, was = b.isSelected; b.tap(); usleep(300_000); if b.isSelected == was { lost += 1 } }
        for f in ["Queue", "Sound", "Queue", "Sound", "Queue", "Queue", "Sound", "Queue"] { let b = app.buttons[f].firstMatch, was = b.isSelected; b.tap(); usleep(450_000); if b.isSelected == was { lost += 1 } }
        let a = XCTAttachment(string: "AUDIT lost taps: \(lost) of 32"); a.name = "taps"; a.lifetime = .keepAlways; add(a)
        XCTAssertEqual(lost, 0)
    }
}

final class Queueing: Flow {
    func testAddMoveRemoveClear() {
        start("play")
        until("plays") { app.descendants(matching: .any)["mini"].firstMatch.exists }
        app.buttons["Add Grey Coat to the queue"].tap()
        app.buttons["Add Kitchen Radio to the queue"].tap()
        open()
        app.buttons["Queue"].firstMatch.tap()
        until("both, in this order, before the rest of the album") { Array(titles.prefix(4)) == ["Grey Coat", "Kitchen Radio", "After that, from Harbour Lights", "Salt on the Window"] }
        picture("queue")
        // Carried by its handle, at once and without waiting.
        func handle(_ i: Int) -> XCUICoordinate { queue.cells.element(boundBy: i).coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)) }
        handle(1).press(forDuration: 0.15, thenDragTo: handle(0).withOffset(CGVector(dx: 0, dy: -12)))
        until("moved up") { Array(titles.prefix(2)) == ["Kitchen Radio", "Grey Coat"] }
        handle(4).press(forDuration: 0.15, thenDragTo: handle(0).withOffset(CGVector(dx: 0, dy: -12)))
        until("from the album to the top") { Array(titles.prefix(4)) == ["The Long Pier, and Everything We Left on It", "Kitchen Radio", "Grey Coat", "After that, from Harbour Lights"] }
        picture("moved")
        queue.cells.element(boundBy: 1).swipeLeft()
        if app.buttons["Remove"].waitForExistence(timeout: 1) { app.buttons["Remove"].tap() }
        until("taken out") { Array(titles.prefix(2)) == ["The Long Pier, and Everything We Left on It", "Grey Coat"] }
        app.buttons["Next song"].firstMatch.tap()
        until("in the order of the queue") { title == "The Long Pier, and Everything We Left on It" && titles.first == "Grey Coat" }
        queue.cells.element(boundBy: 2).tap()
        until("a tap plays it, and what was added waits") { title == "Salt on the Window" && titles.first == "Grey Coat" }
        app.buttons["Clear the queue"].tap()
        until("empty") { app.staticTexts["Nothing comes after this"].exists }
        picture("empty")
        app.buttons["Undo"].tap(); until("all back") { titles.first == "Grey Coat" }
        app.buttons["Shuffle"].firstMatch.tap(); until("what was added stays first") { titles.first == "Grey Coat" }
    }

    func testPlayNextAndPlaylist() {
        start("play")
        until("plays") { app.descendants(matching: .any)["mini"].firstMatch.exists }
        row("Glasshouse").press(forDuration: 0.9)
        app.buttons["Play next"].firstMatch.tap()
        row("Grey Coat").swipeRight()
        if app.buttons["Play next"].firstMatch.waitForExistence(timeout: 1.5) { app.buttons["Play next"].firstMatch.tap() }
        open(); app.buttons["Queue"].firstMatch.tap()
        until("the last one named comes first") { Array(titles.prefix(2)) == ["Grey Coat", "Glasshouse"] }
        app.buttons["More"].firstMatch.tap(); app.buttons["Save the queue as a playlist…"].tap()
        let f = app.alerts.textFields.firstMatch; XCTAssert(f.waitForExistence(timeout: 4)); f.typeText("Evening"); app.alerts.buttons["Save"].tap()
        app.buttons["Close the player"].tap()
        app.buttons["Playlists"].tap()
        let p = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Evening'")).firstMatch
        XCTAssert(p.waitForExistence(timeout: 4)); p.tap()
        XCTAssert(row("Grey Coat").waitForExistence(timeout: 4)); picture("playlist")
        app.buttons["Shuffle"].firstMatch.tap()
        app.navigationBars.buttons["More"].tap(); app.buttons["Rename…"].tap()
        XCTAssert(f.waitForExistence(timeout: 4)); f.typeText(" out"); app.alerts.buttons["Save"].tap()
        XCTAssert(app.staticTexts["Evening out"].waitForExistence(timeout: 4))
        app.navigationBars.buttons["More"].tap(); app.buttons["Delete playlist"].tap()
        until("gone") { app.buttons["New playlist"].exists && !p.exists }
    }
}

final class Sounding: Flow {
    func testPlayWithTheSound() {
        start("play,open,sound")
        let eq = app.descendants(matching: .any)["equalizer"].firstMatch
        until("the curve is there") { eq.exists }
        app.buttons["Warm"].firstMatch.tap()
        until("the ready-made sound is on") { app.buttons["Warm"].firstMatch.isSelected }
        picture("warm")
        // Drawn with a finger: up at the left, down at the right.
        eq.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.2)).press(forDuration: 0.05, thenDragTo: eq.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.7)))
        until("a sound of one's own") { app.buttons["Save…"].exists }
        XCTAssert(play.isHittable, "the player did not close")
        picture("drawn")
        app.buttons["Save…"].tap()
        let f = app.alerts.textFields.firstMatch; XCTAssert(f.waitForExistence(timeout: 4)); f.typeText("Mine"); app.alerts.buttons["Save"].tap()
        until("kept") { app.buttons["Mine"].exists && !app.buttons["Save…"].exists }
        func tile(_ n: String) -> XCUIElement { app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ AND value != nil AND value != ''", n)).firstMatch }
        tile("Space").tap(); until("on") { tile("Space").value as? String == "40 %" }
        tile("Space").tap(); until("off") { tile("Space").value as? String == "Off" }
        let s = tile("Speed"); s.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.05, thenDragTo: s.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)))
        until("faster") { (Double((s.value as? String ?? "").dropLast()) ?? 0) > 1.2 }
        for n in ["Around", "Pitch", "Width", "Crossfade", "Even volume"] { let was = tile(n).value as? String; tile(n).tap(); until("\(n) changes") { tile(n).value as? String != was } }
        picture("tiles"); XCTAssertEqual(play.label, "Pause", "and the music goes on")
        let a = seconds; until(5, "time goes on") { seconds > a }
        app.buttons["Sound effects"].tap(); until("off") { app.buttons["Sound effects"].value as? String == "Off" }
        picture("off"); app.buttons["Sound effects"].tap()
        app.buttons["Reset the sound"].tap(); until("as recorded") { tile("Speed").value as? String == "1.00×" && tile("Width").value as? String == "100 %" }
        XCTAssert(app.buttons["Flat"].firstMatch.exists)
    }
}

final class Finding: Flow {
    func testAlbumsArtistsSearch() {
        start()
        app.buttons["Albums"].tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Harbour Lights'")).firstMatch.tap()
        XCTAssert(row("Low Tide").waitForExistence(timeout: 4)); picture("album")
        row("Low Tide").tap(); until("plays") { app.descendants(matching: .any)["mini"].firstMatch.exists }
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["Artists"].tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Tomas Lind'")).firstMatch.tap()
        XCTAssert(app.staticTexts["Tomas Lind"].firstMatch.waitForExistence(timeout: 4)); picture("artist")
        app.navigationBars.buttons.firstMatch.tap()
        let f = app.textFields["search"]; f.tap(); f.typeText("etude")
        XCTAssert(row("Étude für Zwei").waitForExistence(timeout: 4), "found without its accents"); picture("found")
        f.typeText("xyz"); XCTAssert(app.staticTexts["Nothing found"].waitForExistence(timeout: 4)); picture("nothing")
        app.buttons["End search"].tap(); XCTAssert(app.buttons["Songs"].waitForExistence(timeout: 4))
        app.buttons["Songs"].tap(); app.buttons["A to Z"].firstMatch.tap(); until("the other order") { app.buttons["Newest first"].firstMatch.exists }
        app.buttons["Newest first"].firstMatch.tap()
        // From the player to the album
        open(); app.buttons["More"].firstMatch.tap(); app.buttons["Go to the album"].tap()
        until("the album, and the player is closed") { row("Lanterns").exists && !(play.exists && play.isHittable) }
    }

    func testAddAndDelete() {
        start()
        app.buttons["Add music"].tap()
        XCTAssert(app.staticTexts["From your Mac"].waitForExistence(timeout: 4)); picture("add")
        XCTAssert(app.staticTexts["1 file cannot be played"].exists, "the broken file is named")
        app.buttons["Choose files or a folder"].tap()
        let cancel = app.buttons["Cancel"].firstMatch, other = app.navigationBars.buttons["Cancel"].firstMatch
        until(15, "Apple's file chooser and its way out") { cancel.exists || other.exists || app.navigationBars.buttons["Close"].exists }
        picture("chooser")
        (cancel.exists ? cancel : other.exists ? other : app.navigationBars.buttons["Close"].firstMatch).tap()
        sleep(1); if app.buttons["Close"].firstMatch.exists { app.buttons["Close"].firstMatch.tap() }   // our own sheet
        until("back in the library") { app.textFields["search"].isHittable }
        let gone = "Voice note 12", f = app.textFields["search"]
        f.tap(); f.typeText("voice")
        guard row(gone).waitForExistence(timeout: 3) else { return }   // an earlier run on this phone has deleted it
        row(gone).press(forDuration: 0.9); app.buttons["Delete from this iPhone…"].tap()
        XCTAssert(app.alerts.buttons["Delete"].waitForExistence(timeout: 4)); app.alerts.buttons["Delete"].tap()
        until("gone") { !row(gone).exists }
    }
}

/// Apple's own check for letters that are too small or too pale, buttons without names and places too small for a finger.
class Auditing: Flow {
    private var found: [String] = []
    func audit(_ name: String) throws {
        try app.performAccessibilityAudit(for: .all) { i in
            self.found.append("AUDIT \(name): \(i.compactDescription) | \(i.element?.label ?? "-") | \(i.element?.elementType.rawValue ?? 0)")
            return true
        }
        let a = XCTAttachment(string: found.joined(separator: "\n")); a.name = "audit \(name)"; a.lifetime = .keepAlways; add(a)
        found = []
    }
}
final class AuditLibrary: Auditing {
    func testAuditLibrary() throws { start("play"); sleep(2); try audit("songs"); app.buttons["Albums"].tap(); try audit("albums"); app.buttons["Playlists"].tap(); try audit("playlists"); app.buttons["Add music"].tap(); sleep(1); try audit("add"); app.buttons["Close"].firstMatch.tap(); sleep(1); app.buttons["Look"].tap(); sleep(1); try audit("look") }
}
final class AuditPlayer: Auditing {
    func testAuditPlayer() throws { start("play,open"); sleep(2); try audit("cover"); app.buttons["Queue"].firstMatch.tap(); sleep(1); try audit("queue") }
}
final class AuditSound: Auditing {
    func testAuditSound() throws { start("play,open,sound,look-black"); sleep(2); try audit("sound") }
}
final class Looking: Flow {
    func testLooks() {
        start("play")
        app.buttons["Look"].tap()
        func look(_ n: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", n + ". ")).firstMatch }
        XCTAssert(look("Black").waitForExistence(timeout: 4)); picture("sheet")
        for n in ["Dark", "Black", "Night", "Day", "Mono", "Hi-fi", "Cover", "Black"] { look(n).tap(); until("\(n) is chosen") { look(n).isSelected } }
        picture("sheet black")
        app.buttons["Close"].firstMatch.tap(); until("closed") { app.textFields["search"].isHittable }; picture("list black")
        open(); picture("cover black")
        app.buttons["cover"].tap(); until("a record") { app.buttons["cover"].label == "Record" }; sleep(1); picture("record black")
        XCTAssertEqual(play.label, "Pause", "and the music goes on")
        app.terminate(); app.launchArguments = ["-silent", "YES"]; app.launch(); open()
        XCTAssertEqual(app.buttons["cover"].label, "Record", "kept"); picture("again")
        app.buttons["cover"].tap(); until("the cover again") { app.buttons["cover"].label == "Cover" }
    }
    func testLargestLetters() {
        start("play", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]); sleep(1); picture("songs")
        app.buttons["Albums"].tap(); picture("albums"); app.buttons["Add music"].tap(); sleep(1); picture("add"); app.buttons["Close"].firstMatch.tap(); sleep(1)
        open(); picture("cover"); app.buttons["Sound"].firstMatch.tap(); sleep(1); picture("sound"); app.buttons["Queue"].firstMatch.tap(); sleep(1); picture("queue")
    }
}
