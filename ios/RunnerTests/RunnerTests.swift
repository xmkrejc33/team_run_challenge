import XCTest

@testable import Runner

class RunnerTests: XCTestCase {
  private let start = Date(timeIntervalSince1970: 1_797_747_683.5)

  func testTimestampKeepsMilliseconds() {
    XCTAssertEqual(RunUpload.timestamp(start), "2026-12-20T06:21:23.500Z")
    // Zlomek pod milisekundu se zaokrouhlí stejně jako pro otevřenou aplikaci.
    for millis in 0..<1000 {
      let date = Date(timeIntervalSince1970: 1_797_747_683 + Double(millis) / 1000 + 0.0002)
      XCTAssertEqual(
        RunUpload.timestamp(date), String(format: "2026-12-20T06:21:23.%03dZ", millis))
    }
  }

  func testRowSkipsRunsWithoutDistance() {
    let end = start.addingTimeInterval(600)
    XCTAssertEqual(RunUpload.row(start: start, end: end, meters: 3870.4)?["km"] as? Double, 3.87)
    XCTAssertNil(RunUpload.row(start: start, end: end, meters: 10))
    XCTAssertNil(RunUpload.row(start: end, end: start, meters: 1000))
  }

  func testRunWithoutOwnDistanceWaits() {
    let now = start
    XCTAssertTrue(RunUpload.isReady(end: now, hasOwnDistance: true, now: now))
    XCTAssertFalse(RunUpload.isReady(end: now.addingTimeInterval(-60), hasOwnDistance: false, now: now))
    XCTAssertTrue(RunUpload.isReady(end: now.addingTimeInterval(-900), hasOwnDistance: false, now: now))
  }
}
