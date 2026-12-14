import XCTest
@testable import FitLog

final class DurationWheelTests: XCTestCase {
    func testWheelStartsAtSavedTimeAndKeepsTheDraftSeparate() {
        let saved = DurationWheelDraft(seconds: 900, maximumSeconds: TimeFormat.maxSeconds)
        var draft = saved
        XCTAssertEqual([draft.hours, draft.minutes, draft.second], [0, 15, 0])
        draft.selectHours(1)
        draft.selectMinutes(20)
        draft.selectSeconds(12)
        XCTAssertEqual(draft.seconds, 4_812)
        XCTAssertEqual(saved.seconds, 900)
    }

    func testHourChangeRespectsPartialLastHour() {
        var draft = DurationWheelDraft(seconds: 3_599, maximumSeconds: 5_999)
        XCTAssertEqual(draft.hoursRange, 0...1)
        draft.selectHours(1)
        XCTAssertEqual(draft.minutesRange, 0...39)
        XCTAssertEqual(draft.secondsRange, 0...59)
        XCTAssertEqual(draft.seconds, 5_999)
        draft.selectMinutes(0)
        draft.selectSeconds(2)
        XCTAssertEqual(draft.seconds, 3_602)
        draft.selectHours(0)
        draft.selectSeconds(0)
        XCTAssertEqual(draft.seconds, 0)
    }

    func testPartialLastMinuteAndInvalidInputsStayInRange() {
        var draft = DurationWheelDraft(seconds: 66, maximumSeconds: 66)
        XCTAssertEqual(draft.secondsRange, 0...6)
        draft.selectSeconds(Int.max)
        XCTAssertEqual(draft.seconds, 66)
        draft.selectMinutes(-1)
        XCTAssertEqual(draft.seconds, 6)
        XCTAssertEqual(DurationWheelDraft(seconds: Int.max, maximumSeconds: Int.max).seconds,
                       TimeFormat.maxSeconds)
    }
}
