import XCTest

/// Drives the app end to end in the simulator: scan the sample library, open a group, draft a
/// note and keep the photos. The simulator has no on-device model, so the placeholder judge
/// stands in; this checks the plumbing, not the judgment.
final class ScanSmokeTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testScanGroupNoteAndKeep() throws {
        let app = XCUIApplication()
        app.launchEnvironment["CULLKIT_PLACEHOLDER_JUDGE"] = "1"
        app.launch()

        let scan = app.buttons["Scan"]
        let allow = app.buttons["Allow photo access"]
        if !scan.waitForExistence(timeout: 10), allow.exists {
            allow.tap()
            let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            for label in ["Allow Full Access", "Allow Access to All Photos", "OK"] {
                let button = springboard.buttons[label]
                if button.waitForExistence(timeout: 3) {
                    button.tap()
                    break
                }
            }
        }
        XCTAssertTrue(scan.waitForExistence(timeout: 15), "Scan should be offered once photo access is granted")
        snapshot("1-ready")

        scan.tap()
        let stop = app.buttons["Stop"]
        _ = stop.waitForExistence(timeout: 5)
        let finished = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: stop)
        XCTAssertEqual(XCTWaiter.wait(for: [finished], timeout: 300), .completed, "The scan should finish")

        let firstGroup = app.staticTexts.matching(identifier: "group-title").firstMatch
        XCTAssertTrue(firstGroup.waitForExistence(timeout: 20), "A scan of the sample library should produce a group")
        snapshot("2-groups")

        app.buttons["Summary"].tap()
        let report = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'CullKit summary'")).firstMatch
        XCTAssertTrue(report.waitForExistence(timeout: 10))
        print("=== REPORT ===\n\(report.label)\n=== END REPORT ===")
        snapshot("3-summary")
        app.buttons["Done"].tap()

        firstGroup.tap()
        let notes = app.buttons["Notes"]
        XCTAssertTrue(notes.waitForExistence(timeout: 10), "The group screen should offer the three decisions")
        snapshot("4-group")

        notes.tap()
        let keepPhotos = app.buttons["Keep photos"]
        XCTAssertTrue(keepPhotos.waitForExistence(timeout: 30), "The note draft should finish")
        snapshot("5-note")

        keepPhotos.tap()
        XCTAssertTrue(app.staticTexts["Group cleared"].waitForExistence(timeout: 10), "Kept photos should leave the group")
        snapshot("6-cleared")
    }

    @MainActor
    private func snapshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
