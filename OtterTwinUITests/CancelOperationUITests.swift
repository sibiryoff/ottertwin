import XCTest
import Darwin

/// #6: pressing Cancel in the progress sheet stops the running copy, the sheet
/// reports "Cancelled" and no destination file (final or partial) is left.
///
/// The source is a named pipe (FIFO), so the copy deterministically stays in
/// progress until the test decides otherwise — no timing races with a fast disk.
/// Two cases:
/// - `testCancelStopsACopyBlockedReadingItsSource`: nobody writes to the FIFO,
///   so the copy is blocked opening/reading its source when Cancel is pressed.
///   Since the pull-based reads (#53) nothing interrupts that read, so the sheet
///   stays on "Cancelling…": a known regression, #63. The test records this as
///   an expected failure (strict), so it starts failing once #63 is fixed.
/// - `testCancelStopsTheCopyAtTheNextChunk`: after Cancel the test writes a few
///   bytes and closes the FIFO, so the blocked read returns and the copy reaches
///   its next cancellation check. A copy that ignored the cancel would end as
///   Failed instead (source changed, #55: bytes copied differ from the FIFO's
///   size of 0), so the "Cancelled" assertion is what catches it.
/// Both panels start in a disposable temp folder (OTTERTWIN_UITEST_START_DIR),
/// never the real home folder.
final class CancelOperationUITests: OtterTwinUITestCase {
    private var tempDir: URL!
    private var destinationDir: URL!
    private var fifo: URL!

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

    /// Unblocks a copy still stuck on the FIFO (#63) so it can finish its
    /// cleanup, then lets the base class terminate the app and remove
    /// fixtureDirectory (which holds tempDir). Best effort and bounded:
    /// terminating the app also ends a blocked read.
    override func tearDown() {
        if fifo != nil {
            for _ in 0..<3 {
                // No reader (ENXIO): nothing is blocked on the FIFO.
                guard feedFIFOAndClose(timeout: 0) == nil else { break }
                if waitForEmptyDestination(timeout: 2) { break }
            }
        }
        super.tearDown()
    }

    private func destinationEntries() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: destinationDir.path)) ?? ["<unreadable>"]
    }

    private func waitForEmptyDestination(timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while destinationEntries() != [] {
            if Date() > deadline { return false }
            usleep(100_000)
        }
        return true
    }

    /// Opens the FIFO's write end without blocking (retrying while it has no
    /// reader yet, up to `timeout`), writes a few bytes and closes it, so a read
    /// blocked on it returns them followed by end of file. Returns nil on
    /// success, otherwise what failed.
    private func feedFIFOAndClose(timeout: TimeInterval) -> String? {
        let deadline = Date().addingTimeInterval(timeout)
        var fd: Int32 = -1
        while true {
            fd = Darwin.open(fifo.path, O_WRONLY | O_NONBLOCK | O_CLOEXEC)
            if fd >= 0 { break }
            let code = errno
            if code != ENXIO || Date() > deadline { return "open failed (errno \(code))" }
            usleep(100_000)
        }
        let bytes = Array("data after cancel\n".utf8)
        let written = Darwin.write(fd, bytes, bytes.count)
        let closed = Darwin.close(fd)
        if written != bytes.count { return "wrote \(written) of \(bytes.count) bytes" }
        if closed != 0 { return "close failed" }
        return nil
    }

    /// Opens the empty "dest" folder in the right panel, copies the FIFO from
    /// the left panel into it and waits until the copy is running (Cancel is
    /// offered and a partial file exists). Returns the Cancel button, or nil
    /// after failing the test.
    private func startCopyOfFIFO() -> XCUIElement? {
        // Right panel: open the empty "dest" folder (directories are listed first).
        let right = app.tables["fileTable.right"]
        XCTAssertTrue(right.waitForExistence(timeout: 5))
        waitForRows(in: right)
        let destRow = right.tableRows.element(boundBy: 0)
        guard destRow.staticTexts.matching(NSPredicate(format: "value CONTAINS 'dest' OR label CONTAINS 'dest'"))
                .firstMatch.waitForExistence(timeout: 5) else {
            XCTFail("Right panel is not showing the temp fixture folder")
            return nil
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
            return nil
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
        return cancel
    }

    /// The sheet reports "Cancelled", stays open with Close, and no destination
    /// file (final or partial) is left; Close dismisses it.
    private func assertCancelledAndNothingLeft() {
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

    /// The original #6 scenario: Cancel while the source read is blocked.
    func testCancelStopsACopyBlockedReadingItsSource() throws {
        guard let cancel = startCopyOfFIFO() else { return }
        cancel.click()

        // Expected to fail until #63 is fixed; strict, so it flags the fix.
        XCTExpectFailure("Cancel cannot interrupt a blocked source open/read since #53, see #63",
                         strict: true,
                         failingBlock: { assertCancelledAndNothingLeft() })
    }

    /// Cancel takes effect at the copy's next chunk: the blocked read is fed
    /// after Cancel, so only the cancel can make the copy end as "Cancelled".
    func testCancelStopsTheCopyAtTheNextChunk() throws {
        guard let cancel = startCopyOfFIFO() else { return }
        cancel.click()

        let fed = feedFIFOAndClose(timeout: 5)
        XCTAssertNil(fed, "fed the FIFO after Cancel")

        assertCancelledAndNothingLeft()
    }
}
