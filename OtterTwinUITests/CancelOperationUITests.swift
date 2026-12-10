import XCTest
import Darwin

/// #6: pressing Cancel in the progress sheet stops the running copy, the sheet
/// reports "Cancelled" and no destination file (final or partial) is left.
///
/// The source is a named pipe (FIFO), so the copy deterministically stays in
/// progress until Cancel is pressed — no timing races with a fast disk. The copy
/// honours a cancel at its next chunk (pull-based reads, #53), and a read blocked
/// on the FIFO only returns once a full chunk or end of file arrives. So after
/// pressing Cancel the test writes a few bytes and closes the pipe: a copy that
/// ignored the cancel would then complete with those bytes instead of reporting
/// "Cancelled" and leaving no file (#45).
/// Both panels start in a disposable temp folder (OTTERTWIN_UITEST_START_DIR),
/// never the real home folder.
final class CancelOperationUITests: OtterTwinUITestCase {
    private var tempDir: URL!
    private var destinationDir: URL!
    private var fifo: URL!
    /// The test's write end of `fifo`, or -1. Closed after writing, or in `tearDown`.
    private var writer: Int32 = -1

    override func configure(_ app: XCUIApplication) {
        let fm = FileManager.default
        // Inside the base class's disposable folder: the only place the
        // start-folder guard accepts (#59).
        tempDir = fixtureDirectory
            .appendingPathComponent("CancelOperationUITests-\(UUID().uuidString)", isDirectory: true)
        destinationDir = tempDir.appendingPathComponent("dest", isDirectory: true)
        do {
            try fm.createDirectory(at: destinationDir, withIntermediateDirectories: true)
            fifo = tempDir.appendingPathComponent("never-ending.fifo")
            guard mkfifo(fifo.path, 0o600) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        } catch {
            XCTFail("Could not create fixture: \(error)")
        }
        app.launchEnvironment["OTTERTWIN_UITEST_START_DIR"] = tempDir.path
    }

    // The base class terminates the app (ending any blocked read of the FIFO),
    // then removes fixtureDirectory, which holds tempDir.
    override func tearDown() {
        if writer >= 0 {
            Darwin.close(writer)
            writer = -1
        }
        super.tearDown()
    }

    private func destinationEntries() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: destinationDir.path)) ?? ["<unreadable>"]
    }

    /// Opens the FIFO's write end without blocking. That needs a reader, so it
    /// is retried until the app has the FIFO open (it is blocked opening or
    /// reading it while the copy is in progress).
    private func openFIFOWriter(timeout: TimeInterval = 5) -> Int32 {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            let fd = Darwin.open(fifo.path, O_WRONLY | O_NONBLOCK | O_CLOEXEC)
            if fd >= 0 || errno != ENXIO || Date() > deadline { return fd }
            usleep(100_000)
        }
    }

    func testCancelStopsTheCopyReportsCancelledAndLeavesNoDestinationFile() throws {
        // Right panel: open the empty "dest" folder (directories are listed first).
        let right = app.tables["fileTable.right"]
        XCTAssertTrue(right.waitForExistence(timeout: 5))
        waitForRows(in: right)
        let destRow = right.tableRows.element(boundBy: 0)
        guard destRow.staticTexts.matching(NSPredicate(format: "value CONTAINS 'dest' OR label CONTAINS 'dest'"))
                .firstMatch.waitForExistence(timeout: 5) else {
            XCTFail("Right panel is not showing the temp fixture folder")
            return
        }
        destRow.click()
        right.typeKey(.return, modifierFlags: [])
        let emptied = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == 0"), object: right.tableRows)
        wait(for: [emptied], timeout: 5)

        // Left panel: select the FIFO and copy it into "dest".
        let left = app.tables["fileTable.left"]
        waitForRows(in: left)
        let fifoName = NSPredicate(format: "value CONTAINS 'never-ending.fifo' OR label CONTAINS 'never-ending.fifo'")
        let fifoCell = left.staticTexts.matching(fifoName).firstMatch
        guard fifoCell.waitForExistence(timeout: 5), left.tableRows.count == 2 else {
            XCTFail("Left panel is not showing the temp fixture folder; refusing to copy")
            return
        }
        fifoCell.click()
        app.buttons["toolbar.copy"].click()

        // The copy is running: Cancel is offered and a partial file exists.
        let cancel = app.buttons["progress.cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5), "progress sheet with Cancel")
        let partialAppeared = expectation(for: NSPredicate { _, _ in
            self.destinationEntries().contains { $0.hasSuffix(".part") }
        }, evaluatedWith: NSNull())
        wait(for: [partialAppeared], timeout: 5)

        cancel.click()

        // Unblock the copy's pending open/read of the FIFO: write a few bytes and
        // close it, so its read returns them. Without the cancel the copy would
        // now complete.
        writer = openFIFOWriter()
        XCTAssertGreaterThanOrEqual(writer, 0, "could open the FIFO for writing (errno \(errno))")
        let bytes = Array("data after cancel\n".utf8)
        XCTAssertEqual(Darwin.write(writer, bytes, bytes.count), bytes.count, "wrote to the FIFO")
        XCTAssertEqual(Darwin.close(writer), 0, "closed the FIFO")
        writer = -1

        XCTAssertTrue(app.descendants(matching: .any)["progress.cancelled"].waitForExistence(timeout: 10),
                      "the sheet reports the operation as cancelled")
        let close = app.buttons["progress.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5), "the sheet stays open with a Close button")
        XCTAssertEqual(destinationEntries(), [], "no destination file and no partial file left")

        close.click()
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: close)
        wait(for: [closed], timeout: 5)
        XCTAssertEqual(destinationEntries(), [])
    }
}
