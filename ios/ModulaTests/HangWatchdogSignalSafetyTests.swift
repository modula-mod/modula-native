import Darwin
import XCTest
@testable import Modula

/// Regression tests for the B2 crash class (audit 2026-12-18): the hang
/// watchdog's SIGUSR2 handler used to allocate a Swift Array on every
/// sample. The first allocation inside the handler triggered generic
/// metadata initialisation for the array storage type, which re-entered
/// the Objective-C runtime lock the interrupted message send was holding
/// and aborted the process with _os_unfair_lock_recursive_abort
/// (Modula-2026-12-18-141451.ips, Modula-2026-12-18-143433.ips).
/// The capture path must run entirely on storage allocated before the
/// handler is installed; these tests pin that structure.
final class HangWatchdogSignalSafetyTests: XCTestCase {

    func testPrepareBuffersAllocatesTheCaptureBufferOnce() {
        MainThreadHangWatchdog.prepareBuffers()
        let first = MainThreadHangWatchdog.framesBuffer
        XCTAssertNotNil(first)
        XCTAssertEqual(first?.count, MainThreadHangWatchdog.sampleCapacity)

        MainThreadHangWatchdog.prepareBuffers()
        let second = MainThreadHangWatchdog.framesBuffer
        XCTAssertEqual(first?.baseAddress, second?.baseAddress,
                       "capture storage must be allocated once and reused, never per sample")
    }

    func testCaptureSampleWritesBacktraceThroughPreallocatedBuffer() throws {
        MainThreadHangWatchdog.prepareBuffers()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("hang-watchdog-test-\(UUID().uuidString).txt")
        let captureFd = open(url.path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        XCTAssertGreaterThanOrEqual(captureFd, 0)
        guard captureFd >= 0 else { return }

        let previousFd = MainThreadHangWatchdog.fd
        MainThreadHangWatchdog.fd = captureFd
        MainThreadHangWatchdog.captureSample()
        MainThreadHangWatchdog.fd = previousFd
        close(captureFd)

        let contents = try String(contentsOf: url, encoding: .utf8)
        try? FileManager.default.removeItem(at: url)
        XCTAssertGreaterThan(contents.split(separator: "\n").count, 2,
                             "capture should write several symbolicated frames")
        XCTAssertTrue(contents.contains("HangWatchdogSignalSafetyTests") || contents.contains("Modula"),
                      "capture should write symbolicated frames, got: \(contents.prefix(200))")
    }
}
