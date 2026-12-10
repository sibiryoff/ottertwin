import XCTest

/// Both panels start in the base class's temp fixture folder (#44), never the
/// real home folder, so the row clicks below only ever touch fixture files.
final class FileTableUITests: OtterTwinUITestCase {
    // MARK: - Content Loading

    func testLeftTableLoadsStartDirectory() {
        let table = app.tables["fileTable.left"]
        XCTAssertTrue(table.waitForExistence(timeout: 5))
        waitForRows(in: table)
        XCTAssertGreaterThan(table.tableRows.count, 0)
        assertShowsFixture(table)
    }

    func testRightTableLoadsStartDirectory() {
        let table = app.tables["fileTable.right"]
        XCTAssertTrue(table.waitForExistence(timeout: 5))
        waitForRows(in: table)
        XCTAssertGreaterThan(table.tableRows.count, 0)
        assertShowsFixture(table)
    }

    // MARK: - Row Selection

    func testClickingRowSelectsIt() {
        let table = app.tables["fileTable.left"]
        XCTAssertTrue(table.waitForExistence(timeout: 5))
        waitForRows(in: table)

        let firstRow = table.tableRows.element(boundBy: 0)
        firstRow.click()

        XCTAssertTrue(firstRow.isSelected)
    }

    func testMultipleSelectionWithCommandClick() throws {
        let table = app.tables["fileTable.left"]
        XCTAssertTrue(table.waitForExistence(timeout: 5))
        waitForRows(in: table)

        guard table.tableRows.count >= 2 else {
            throw XCTSkip("Need at least 2 rows for multi-select test")
        }

        table.tableRows.element(boundBy: 0).click()
        XCUIElement.perform(withKeyModifiers: .command) {
            table.tableRows.element(boundBy: 1).click()
        }

        XCTAssertTrue(app.buttons["toolbar.copy"].isEnabled)
    }

    func testShiftClickSelectsRange() throws {
        let table = app.tables["fileTable.left"]
        XCTAssertTrue(table.waitForExistence(timeout: 5))
        waitForRows(in: table)

        guard table.tableRows.count >= 3 else {
            throw XCTSkip("Need at least 3 rows for range-select test")
        }

        table.tableRows.element(boundBy: 0).click()
        XCUIElement.perform(withKeyModifiers: .shift) {
            table.tableRows.element(boundBy: 2).click()
        }

        XCTAssertTrue(app.buttons["toolbar.copy"].isEnabled)
    }

    // MARK: - Keyboard Navigation

    func testArrowDownMovesSelection() {
        let table = app.tables["fileTable.left"]
        XCTAssertTrue(table.waitForExistence(timeout: 5))
        waitForRows(in: table)

        table.tableRows.element(boundBy: 0).click()
        table.typeKey(.downArrow, modifierFlags: [])

        XCTAssertTrue(table.tableRows.element(boundBy: 1).isSelected)
    }

    func testArrowUpMovesSelection() throws {
        let table = app.tables["fileTable.left"]
        XCTAssertTrue(table.waitForExistence(timeout: 5))
        waitForRows(in: table)

        guard table.tableRows.count >= 2 else {
            throw XCTSkip("Need at least 2 rows for arrow-up test")
        }

        table.tableRows.element(boundBy: 1).click()
        table.typeKey(.upArrow, modifierFlags: [])

        XCTAssertTrue(table.tableRows.element(boundBy: 0).isSelected)
    }

    // MARK: - Panel Switching

    func testTabKeyTogglesFocusBetweenPanels() {
        let leftTable = app.tables["fileTable.left"]
        XCTAssertTrue(leftTable.waitForExistence(timeout: 5))

        leftTable.click()
        app.windows.firstMatch.typeKey("\t", modifierFlags: [])

        XCTAssertTrue(app.tables["fileTable.right"].exists)
    }

    // MARK: - Column Sorting

    func testClickingColumnHeaderSorts() {
        let table = app.tables["fileTable.left"]
        XCTAssertTrue(table.waitForExistence(timeout: 5))
        waitForRows(in: table)

        XCTAssertTrue(table.tableColumns["name"].exists)
        // The column element spans the rows and is not hittable; its header is
        // a button titled like the column, which XCUITest also reports as not
        // hittable (it tries to scroll it into view instead of clicking). So the
        // header's centre is clicked through a window coordinate (#45).
        let nameHeader = table.buttons["Name"]
        XCTAssertTrue(nameHeader.exists)
        let window = app.windows.firstMatch
        let header = nameHeader.frame
        window.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: header.midX - window.frame.minX, dy: header.midY - window.frame.minY))
            .click()
        XCTAssertGreaterThan(table.tableRows.count, 0)
        // The list starts sorted by name, ascending; clicking the header flips
        // it to descending (folders stay first), so the first file is gamma.txt.
        let firstFile = table.tableRows.element(boundBy: 1).staticTexts.matching(
            NSPredicate(format: "value CONTAINS 'gamma.txt' OR label CONTAINS 'gamma.txt'")
        ).firstMatch
        XCTAssertTrue(firstFile.waitForExistence(timeout: 5), "clicking Name sorts the files descending")
    }
}
