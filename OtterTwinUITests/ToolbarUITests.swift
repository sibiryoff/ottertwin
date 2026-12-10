import XCTest

final class ToolbarUITests: OtterTwinUITestCase {
    // MARK: - No selection

    // The active panel selects its first row whenever it lists a folder, so the
    // app never starts without a selection. These tests clear it first (#45).

    func testCopyButtonDisabledWithoutSelection() {
        clearLeftPanelSelection()
        XCTAssertTrue(app.buttons["toolbar.copy"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["toolbar.copy"].isEnabled)
    }

    func testMoveButtonDisabledWithoutSelection() {
        clearLeftPanelSelection()
        XCTAssertTrue(app.buttons["toolbar.move"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["toolbar.move"].isEnabled)
    }

    func testDeleteButtonDisabledWithoutSelection() {
        clearLeftPanelSelection()
        XCTAssertTrue(app.buttons["toolbar.delete"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["toolbar.delete"].isEnabled)
    }

    /// Waits for the left (active) panel to list the fixture, then Command-clicks
    /// every selected row so the panel has no selection left.
    private func clearLeftPanelSelection() {
        let table = app.tables["fileTable.left"]
        guard assertShowsFixture(table) else { return }
        let selectedRows = table.tableRows.matching(NSPredicate(format: "selected == true"))
        // The first row is selected asynchronously after the listing appears;
        // clearing it before it arrives would leave a selection behind.
        let autoSelected = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "count > 0"),
                                                                            object: selectedRows)],
                                            timeout: 5)
        XCTAssertEqual(autoSelected, .completed, "the active panel selected its first row")
        for _ in Self.fixtureEntries where selectedRows.count > 0 {
            let row = selectedRows.element(boundBy: 0)
            XCUIElement.perform(withKeyModifiers: .command) { row.click() }
        }
        XCTAssertEqual(selectedRows.count, 0, "the left panel has no selected row")
    }

    func testRefreshButtonIsEnabled() {
        XCTAssertTrue(app.buttons["toolbar.refresh"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["toolbar.refresh"].isEnabled)
    }

    func testSettingsButtonIsEnabled() {
        XCTAssertTrue(app.buttons["toolbar.settings"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["toolbar.settings"].isEnabled)
    }

    // MARK: - With Selection

    func testOperationButtonsEnabledAfterSelection() {
        let table = app.tables["fileTable.left"]
        XCTAssertTrue(table.waitForExistence(timeout: 5))
        waitForRows(in: table)

        table.tableRows.element(boundBy: 0).click()

        XCTAssertTrue(app.buttons["toolbar.copy"].isEnabled)
        XCTAssertTrue(app.buttons["toolbar.move"].isEnabled)
        XCTAssertTrue(app.buttons["toolbar.delete"].isEnabled)
    }

    // MARK: - Keyboard Shortcut

    func testRefreshKeyboardShortcutCmdR() {
        XCTAssertTrue(app.buttons["toolbar.refresh"].waitForExistence(timeout: 5))
        app.windows.firstMatch.typeKey("r", modifierFlags: .command)
        XCTAssertTrue(app.tables["fileTable.left"].waitForExistence(timeout: 5))
    }
}
