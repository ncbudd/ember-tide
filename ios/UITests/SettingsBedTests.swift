import XCTest

/// The bed and household pages of the Settings tab (Side of the bed, Pets on the bed, Bed layouts, Guest mode,
/// Bed hub, Care), driven in the simulator against the server's simulated bed.
/// This phone is "Left" (p1); the partner is "Right" (p2).
final class SettingsBedTests: XCTestCase {
    private static var connected = false
    private static var dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "America/New_York")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        Bed.reachable()
        clean()
    }

    override func tearDown() {
        clean()
        if (testRun?.failureCount ?? 0) > 0 { Self.connected = false }
        super.tearDown()
    }

    private func clean() {
        Bed.post("/api/sim", ["speed": 1, "clear_faults": true, "low_water": false, "echo": true, "blips": true,
                              "presence": ["left": false, "right": false]])
        Bed.post("/api/guest/both/stop")
        Bed.put("/api/layout", ["usual": "sides"])
        Bed.put("/api/bed-orientation", ["from_foot": false])
        Bed.put("/api/pets", ["pets": [], "ignore": true])
        Bed.put("/api/hub/fan", ["quiet": true])
        Bed.put("/api/hub/light", ["brightness": 20, "rgb": [226, 168, 120]])

        // Put p1 back on the left side if a test swapped sides.
        if person("p1")["zone"] as? String != "left" {
            Bed.post("/api/household/swap-sides")
        }

        // Clean up custom care jobs and restore built-in defaults.
        for job in careTasks() {
            guard let id = job["id"] as? String else { continue }
            if job["custom"] as? Bool == true {
                Bed.delete("/api/care/\(id)")
            } else {
                var reset: [String: Any] = ["enabled": true]
                if let def = job["default_interval_days"] as? Int { reset["interval_days"] = def }
                Bed.put("/api/care/\(id)", reset)
            }
        }
    }

    // MARK: Server helpers

    private func snapshot() -> [String: Any] {
        Bed.get("/api/snapshot") as? [String: Any] ?? [:]
    }

    private func person(_ id: String) -> [String: Any] {
        let people = snapshot()["people"] as? [[String: Any]] ?? []
        return people.first { $0["id"] as? String == id } ?? [:]
    }

    private func careTasks() -> [[String: Any]] {
        (Bed.get("/api/care") as? [String: Any])?["tasks"] as? [[String: Any]] ?? []
    }

    private func until(_ what: String, within: TimeInterval = 20, _ ready: () -> Bool,
                       file: StaticString = #filePath, line: UInt = #line) {
        let end = Date().addingTimeInterval(within)
        while Date() < end {
            if ready() { return }
            Thread.sleep(forTimeInterval: 0.3)
        }
        XCTFail("never happened: \(what)", file: file, line: line)
    }

    // MARK: App helpers

    private func open(file: StaticString = #filePath, line: UInt = #line) -> XCUIApplication {
        if !Self.connected {
            let first = freshApp()
            connect(first, file: file, line: line)
            first.terminate()
            Self.connected = true
        }
        let app = XCUIApplication()
        app.launch()
        XCTAssertTrue(app.staticTexts["tonight-state"].waitForExistence(timeout: 30), "Tonight", file: file, line: line)
        app.tabBars.buttons["Settings"].tap()
        XCTAssertTrue(app.buttons["settings-you"].waitForExistence(timeout: 15), "Settings", file: file, line: line)
        return app
    }

    private func reveal(_ element: XCUIElement, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "\(element) exists", file: file, line: line)
        let screen = app.frame.height
        let tabs = app.tabBars.firstMatch.exists ? app.tabBars.firstMatch.frame.minY : screen
        let low = tabs - 70
        let high: CGFloat = 110
        var last: CGRect?
        for _ in 0..<24 {
            settle(element)
            let f = element.frame
            let over = f.maxY > low ? f.maxY - low + 30 : f.minY < high && f.height < low - high ? f.minY - high - 30 : 0
            if over == 0 { return }
            if let last, abs(last.minY - f.minY) < 2, f.maxY <= tabs, f.minY > 60 { return }
            last = f
            let part = -max(-0.4, min(0.4, over / screen))
            let clamped = abs(part) < 0.05 ? (part < 0 ? -0.05 : 0.05) : part
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5))
            from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5 + clamped)),
                       withVelocity: .default, thenHoldForDuration: 0.1)
        }
        XCTFail("could not scroll to \(element)", file: file, line: line)
    }

    private func tap(_ id: String, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons[id].firstMatch
        reveal(button, app, file: file, line: line)
        button.tap()
    }

    private func flip(_ id: String, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let toggle = app.switches[id].firstMatch
        reveal(toggle, app, file: file, line: line)
        let before = toggle.value as? String
        toggle.coordinate(withNormalizedOffset: CGVector(dx: toggle.frame.width < 100 ? 0.5 : 0.93, dy: 0.5)).tap()
        waitFor(toggle, "value != '\(before ?? "")'", file: file, line: line)
    }

    private func openPage(_ id: String, _ title: String, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        tap("settings-\(id)", app, file: file, line: line)
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 10), "page \(title)", file: file, line: line)
    }

    private func back(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["settings-you"].waitForExistence(timeout: 10), "back to Settings", file: file, line: line)
        settle(app.buttons["settings-you"])
    }

    private func waitToast(_ expected: String, _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let el = app.staticTexts["toast"].firstMatch
        let pred = NSPredicate(format: "label == %@", expected)
        let exp = XCTNSPredicateExpectation(predicate: pred, object: el)
        XCTAssertEqual(XCTWaiter().wait(for: [exp], timeout: 15), .completed,
                       "toast \(expected), got \(el.exists ? el.label : "none")", file: file, line: line)
    }

    private func replaceText(_ field: XCUIElement, with text: String) {
        field.tap()
        let existing = (field.value as? String) ?? ""
        if !existing.isEmpty {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: existing.count + 4))
        }
        field.typeText(text)
    }

    // MARK: 1. Side of the bed

    func testSidePickerSwapAndOrientation() {
        Bed.sim(time: "14:00", left: false, right: false)
        let app = open()
        openPage("side", "Side of the bed", app)
        XCTAssertTrue(app.buttons["bed-side-left"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["bed-side-left"].isSelected)
        shot("sb01-side", app)

        // Tapping the partner's side asks to swap sides.
        tap("bed-side-right", app)
        XCTAssertTrue(app.staticTexts["swap-desc"].waitForExistence(timeout: 10))
        shot("sb02-swap-confirm", app)
        app.buttons["swap-confirm"].tap()
        waitToast("Sides swapped", app)
        until("p1 on right") { self.person("p1")["zone"] as? String == "right" }
        waitFor(app.buttons["bed-side-right"], "isSelected == true")

        // Swap back using the Swap sides pill.
        tap("side-swap", app)
        XCTAssertTrue(app.buttons["swap-confirm"].waitForExistence(timeout: 10))
        app.buttons["swap-confirm"].tap()
        until("p1 back on left") { self.person("p1")["zone"] as? String == "left" }

        // Orientation toggle (owner only).
        tap("orientation-foot", app)
        waitFor(app.buttons["orientation-foot"], "isSelected == true")
        until("from_foot true") { (Bed.get("/api/bed-orientation") as? [String: Any])?["from_foot"] as? Bool == true }
        shot("sb03-orientation-foot", app)

        back(app)
        waitFor(app.buttons["settings-side"], "label CONTAINS 'Right side'")

        openPage("side", "Side of the bed", app)
        tap("orientation-lie", app)
        until("from_foot false") { (Bed.get("/api/bed-orientation") as? [String: Any])?["from_foot"] as? Bool == false }
    }

    func testSideCheckLivePresence() {
        Bed.post("/api/sim", ["jump_to": "\(TestServer.day)T14:00", "speed": 1, "echo": false, "blips": false,
                              "presence": ["left": false, "right": false]])
        let app = open()
        openPage("side", "Side of the bed", app)

        tap("side-check", app)
        let msg = app.staticTexts["sidecheck-msg"]
        XCTAssertTrue(msg.waitForExistence(timeout: 10))
        waitFor(msg, "label BEGINSWITH 'Lie on your side (left side)'")
        shot("sb04-sidecheck-wait", app)

        // Lie on the opposite side -> wrong-side prompt with one-tap fix.
        Bed.post("/api/sim", ["presence": ["left": false, "right": true]])
        XCTAssertTrue(app.buttons["sidecheck-fix"].waitForExistence(timeout: 20))
        shot("sb05-sidecheck-wrong", app)

        app.buttons["sidecheck-fix"].tap()
        waitFor(msg, "label == 'We see you on the right side ✓'")
        shot("sb06-sidecheck-ok", app)
        app.buttons["sidecheck-done"].tap()
        XCTAssertTrue(msg.waitForNonExistence(timeout: 10))

        // Both sides taken right from the start -> explains to wait for one side to be empty.
        Bed.post("/api/sim", ["presence": ["left": true, "right": true]])
        until("both occupied") {
            let zones = self.snapshot()["zones"] as? [String: [String: Any]]
            return zones?["left"]?["present"] as? Bool == true && zones?["right"]?["present"] as? Bool == true
        }
        tap("side-check", app)
        XCTAssertTrue(msg.waitForExistence(timeout: 10))
        waitFor(msg, "label BEGINSWITH 'Both sides look taken'")
        shot("sb07-sidecheck-both", app)
        app.buttons["sidecheck-skip"].tap()
    }

    // MARK: 2. Pets on the bed

    func testPetsEditorIgnoreAndLearned() {
        Bed.sim(time: "14:00", left: false, right: false)
        let app = open()
        openPage("pets", "Pets on the bed", app)
        XCTAssertTrue(app.buttons["pet-add"].waitForExistence(timeout: 10))
        shot("sb08-pets-empty", app)

        // Add a pet.
        tap("pet-add", app)
        let name = app.textFields["pet-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        name.tap()
        name.typeText("Biscuit")
        let weight = app.textFields["pet-weight"]
        reveal(weight, app)
        weight.tap()
        weight.typeText("22")
        tap("pet-save", app)

        XCTAssertTrue(app.staticTexts["pet-name-0"].waitForExistence(timeout: 15))
        XCTAssertEqual(app.staticTexts["pet-name-0"].label, "Biscuit")
        XCTAssertTrue(app.switches["pets-ignore"].waitForExistence(timeout: 10))
        let petId = ((Bed.get("/api/pets") as? [String: Any])?["pets"] as? [[String: Any]])?.first?["id"] as? String ?? ""
        XCTAssertFalse(petId.isEmpty)
        let learnedText = app.staticTexts["pet-learned-\(petId)"]
        reveal(learnedText, app)
        XCTAssertTrue(learnedText.label.contains("Nothing learned yet"))
        shot("sb09-pets-added", app)

        // Flip the ignore toggle and check the server.
        flip("pets-ignore", app)
        until("ignore false") { (Bed.get("/api/pets") as? [String: Any])?["ignore"] as? Bool == false }

        // Edit the pet and confirm ignore stays false.
        tap("pet-edit-0", app)
        let editName = app.textFields["pet-name"]
        XCTAssertTrue(editName.waitForExistence(timeout: 10))
        replaceText(editName, with: "Mochi")
        tap("pet-save", app)
        waitFor(app.staticTexts["pet-name-0"], "label == 'Mochi'")
        XCTAssertEqual((Bed.get("/api/pets") as? [String: Any])?["ignore"] as? Bool, false)

        // Remove the pet.
        tap("pet-remove-0", app)
        tap("pet-remove-yes-0", app)
        until("no pets left") { ((Bed.get("/api/pets") as? [String: Any])?["pets"] as? [[String: Any]])?.isEmpty == true }
    }

    // MARK: 3. Bed layouts

    func testBedLayouts() {
        Bed.sim(time: "14:00", left: false, right: false)
        let app = open()
        openPage("layout", "Bed layouts", app)
        XCTAssertTrue(app.buttons["layout-usual-sides"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["layout-usual-sides"].isSelected)
        shot("sb10-layout-sides", app)

        // Switch to Whole bed.
        tap("layout-usual-whole", app)
        waitFor(app.buttons["layout-usual-whole"], "isSelected == true")
        XCTAssertTrue(app.staticTexts["layout-off-help"].waitForExistence(timeout: 10))
        until("whole saved") { (Bed.get("/api/layout") as? [String: Any])?["usual"] as? String == "whole" }
        shot("sb11-layout-whole-off", app)

        // Switch Split other side to Own temperature and bump warmer.
        tap("layout-other-own_temp", app)
        XCTAssertTrue(app.buttons["layout-temp-more"].waitForExistence(timeout: 10))
        let beforeTemp = ((Bed.get("/api/layout") as? [String: Any])?["split_temp_c"] as? NSNumber)?.doubleValue ?? 21.1
        tap("layout-temp-more", app)
        until("split temp bumped") {
            let now = ((Bed.get("/api/layout") as? [String: Any])?["split_temp_c"] as? NSNumber)?.doubleValue ?? 0
            return now > beforeTemp + 0.2
        }
        shot("sb12-layout-own-temp", app)

        // Toggle Back to Whole bed in the morning.
        flip("layout-back", app)
        until("back_to_whole false") { (Bed.get("/api/layout") as? [String: Any])?["back_to_whole"] as? Bool == false }

        // Switch back to A side each.
        tap("layout-usual-sides", app)
        until("sides saved") { (Bed.get("/api/layout") as? [String: Any])?["usual"] as? String == "sides" }
    }

    // MARK: 4. Guest mode

    func testGuestMode() {
        Bed.sim(time: "14:00", left: false, right: false)
        let app = open()
        openPage("guest", "Guest mode", app)
        XCTAssertTrue(app.buttons["guest-start"].waitForExistence(timeout: 10))
        shot("sb13-guest-off", app)

        // Start guest mode on the default (partner's) side.
        tap("guest-start", app)
        XCTAssertTrue(app.buttons["guest-end-right"].waitForExistence(timeout: 15))
        until("guest on right") { (Bed.get("/api/guest") as? [String: Any])?["right"] != nil }
        shot("sb14-guest-on", app)

        // End guest mode from the active row.
        tap("guest-end-right", app)
        XCTAssertTrue(app.buttons["guest-end-right"].waitForNonExistence(timeout: 15))
        until("no guest") { (Bed.get("/api/guest") as? [String: Any])?.isEmpty == true }

        // Whole bed guest mode.
        tap("bed-both", app)
        tap("guest-start", app)
        XCTAssertTrue(app.buttons["guest-end-left"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["guest-end-right"].waitForExistence(timeout: 15))
        shot("sb15-guest-both", app)
        tap("guest-end-left", app)
        tap("guest-end-right", app)
        until("both ended") { (Bed.get("/api/guest") as? [String: Any])?.isEmpty == true }
    }

    // MARK: 5. Bed hub

    func testBedHubControlsFaultsAndMaintenance() {
        Bed.sim(time: "14:00", left: false, right: false)
        let app = open()
        openPage("hub", "Bed hub", app)
        let status = app.staticTexts["hub-status"]
        XCTAssertTrue(status.waitForExistence(timeout: 10))
        XCTAssertEqual(status.label, "All good")
        shot("sb16-hub-ok", app)

        // Colour preset & Off.
        tap("hub-color-warm", app)
        until("rgb warm") {
            let sys = self.snapshot()["system"] as? [String: Any]
            return sys?["rgb"] as? [Int] == [255, 160, 80]
        }
        tap("hub-color-off", app)
        until("brightness 0") {
            let sys = self.snapshot()["system"] as? [String: Any]
            return (sys?["brightness"] as? NSNumber)?.intValue == 0
        }

        // Quiet fan toggle.
        flip("hub-quiet-fan", app)
        until("quiet fan off") {
            let sys = self.snapshot()["system"] as? [String: Any]
            return sys?["quiet"] as? Bool == false
        }

        // Owner details fold.
        tap("fold-settings.hub.details", app)
        shot("sb17-hub-details", app)

        // Inject a hub fault and verify status + advice.
        Bed.post("/api/sim", ["fault": "water_flow"])
        waitFor(status, "label == \"Water isn't flowing\"")
        // Re-open the page so /api/hub fetches the fault advice immediately instead of waiting for the 15s poll.
        back(app)
        openPage("hub", "Bed hub", app)
        XCTAssertTrue(app.descendants(matching: .any)["hub-fault-water_flow"].firstMatch.waitForExistence(timeout: 15))
        shot("sb18-hub-fault", app)
        Bed.post("/api/sim", ["clear_faults": true])
        waitFor(status, "label == 'All good'")

        // Add water fill mode confirmation sheet.
        tap("hub-fill-btn", app)
        XCTAssertTrue(app.buttons["hub-fill-confirm"].waitForExistence(timeout: 10))
        shot("sb19-hub-fill", app)
        app.buttons["hub-fill-confirm"].tap()
        waitToast("Fill mode started.", app)

        // Restart confirmation sheet.
        tap("hub-restart-btn", app)
        XCTAssertTrue(app.buttons["hub-restart-confirm"].waitForExistence(timeout: 10))
        shot("sb20-hub-restart", app)
        app.buttons["hub-restart-confirm"].tap()
        waitToast("Restarting the hub. It's back in about a minute.", app)

        // Advance past the 60s simulated boot window so subsequent tests see the bed online.
        Bed.sim(time: "14:05", left: false, right: false)
    }

    // MARK: 6. Care

    func testCareListActionsAddEditDelete() {
        Bed.sim(time: "14:00", left: false, right: false)
        let now = snapshot()["now"] as? Double ?? Date().timeIntervalSince1970
        let twoDaysAgo = Self.dayFormatter.string(from: Date(timeIntervalSince1970: now - 2 * 86400))
        let created = Bed.post("/api/care", ["title": "Clean the screen", "interval_days": 1, "last_done": twoDaysAgo]) as? [String: Any]
        let overdueId = created?["id"] as? String ?? ""
        XCTAssertFalse(overdueId.isEmpty)

        let app = open()
        openPage("care", "Care", app)
        XCTAssertTrue(app.buttons["care-row-\(overdueId)"].waitForExistence(timeout: 15))
        shot("sb21-care-list", app)

        // Add a custom job.
        tap("care-add", app)
        let titleField = app.textFields["care-add-title"]
        XCTAssertTrue(titleField.waitForExistence(timeout: 10))
        titleField.tap()
        titleField.typeText("Wash the topper cover")
        replaceText(app.textFields["care-add-days"], with: "45")
        shot("sb22-care-add", app)
        tap("care-add-save", app)
        waitToast("Added.", app)

        var customId = ""
        until("custom job saved") {
            if let hit = self.careTasks().first(where: { $0["title"] as? String == "Wash the topper cover" }),
               let id = hit["id"] as? String {
                customId = id
                return true
            }
            return false
        }

        // Open detail sheet, edit interval, snooze.
        tap("care-row-\(customId)", app)
        XCTAssertTrue(app.textFields["care-edit-days"].waitForExistence(timeout: 10))
        shot("sb23-care-detail", app)
        replaceText(app.textFields["care-edit-days"], with: "60")
        tap("care-edit-days-save", app)
        XCTAssertTrue(app.staticTexts["care-sheet-notice"].waitForExistence(timeout: 10))
        until("interval 60") {
            self.careTasks().first { $0["id"] as? String == customId }?["interval_days"] as? Int == 60
        }
        tap("care-sheet-snooze", app)
        waitToast("OK, I'll remind you next week.", app)

        // Re-open, disable, then delete the custom job.
        tap("care-row-\(customId)", app)
        flip("care-edit-enabled", app)
        until("disabled") {
            self.careTasks().first { $0["id"] as? String == customId }?["enabled"] as? Bool == false
        }
        tap("care-delete", app)
        XCTAssertTrue(app.buttons["care-delete-confirm"].waitForExistence(timeout: 10))
        shot("sb24-care-delete", app)
        app.buttons["care-delete-confirm"].tap()
        waitToast("Removed.", app)
        until("deleted") { !self.careTasks().contains { $0["id"] as? String == customId } }

        // Mark the overdue job done directly from the list.
        tap("care-done-\(overdueId)", app)
        waitToast("Marked as done.", app)
        until("overdue cleared") {
            self.careTasks().first { $0["id"] as? String == overdueId }?["due_now"] as? Bool == false
        }

        // Low water triggers the hub_water care job immediately.
        Bed.post("/api/sim", ["low_water": true])
        waitFor(app.buttons["care-row-water"], "label CONTAINS 'Needs water now'")
        shot("sb25-care-water", app)
    }
}
