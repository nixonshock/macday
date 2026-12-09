
import XCTest
@testable import MacDay

/// The corpus that keeps the parser honest. Every phrasal form the app claims to
/// understand lives here, so "improving" the parser has to survive all of them.
/// Reference date is a Wednesday, 9:00 — chosen so weekday, "next X" and
/// past-time cases all have unambiguous answers.
final class CaptureParserTests: XCTestCase {

    private var calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        cal.locale = Locale(identifier: "en_US_POSIX")
        return cal
    }()

    private var now: Date {
        date(2026, 12, 9, 9, 0)
    }

    private func date(_ y: Int, _ m: Int, _ d: Int, _ hh: Int = 0, _ mm: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: hh, minute: mm))!
    }

    private func parse(_ text: String) -> ParsedCapture {
        CaptureParser.parse(text, now: now, calendar: calendar)
    }

    // MARK: - Nothing to parse

    func testPlainTitleHasNoMetadata() {
        let result = parse("call mom")
        XCTAssertEqual(result.title, "call mom")
        XCTAssertNil(result.due)
        XCTAssertFalse(result.hasTime)
        XCTAssertEqual(result.tags, [])
        XCTAssertEqual(result.priority, .none)
        XCTAssertFalse(result.carriesMetadata)
    }

    func testEmptyInput() {
        let result = parse("   ")
        XCTAssertEqual(result.title, "")
        XCTAssertNil(result.due)
        XCTAssertFalse(result.carriesMetadata)
    }

    func testWordsThatOnlyLookLikeDates() {
        XCTAssertEqual(parse("no date").title, "no date")
        XCTAssertNil(parse("no date").due)
        XCTAssertNil(parse("may I borrow the drill").due)
    }

    // MARK: - Simple days

    func testTomorrowAtMidnight() {
        let result = parse("call mom tomorrow")
        XCTAssertEqual(result.title, "call mom")
        XCTAssertEqual(result.due, date(2026, 12, 10))
        XCTAssertFalse(result.hasTime)
    }

    func testToday() {
        XCTAssertEqual(parse("water plants today").due, date(2026, 12, 9))
    }

    func testDayAfterTomorrow() {
        XCTAssertEqual(parse("post the letter day after tomorrow").due, date(2026, 12, 11))
    }

    func testWeekdayWithTime() {
        let result = parse("friday 9am")
        XCTAssertEqual(result.due, date(2026, 12, 11, 9, 0))
        XCTAssertTrue(result.hasTime)
        XCTAssertEqual(result.title, "")
    }

    func testNextMonday() {
        XCTAssertEqual(parse("next mon").due, date(2026, 12, 14))
    }

    func testSameWeekdayMeansNextWeek() {
        // Today is Wednesday, so "wed 9am" is next Wednesday, not three hours ago.
        XCTAssertEqual(parse("wed 9am").due, date(2026, 12, 16, 9, 0))
    }

    func testTomorrowWithTime() {
        let result = parse("call mom tomorrow 9am")
        XCTAssertEqual(result.title, "call mom")
        XCTAssertEqual(result.due, date(2026, 12, 10, 9, 0))
        XCTAssertTrue(result.hasTime)
    }

    // MARK: - Offsets

    func testInThreeDays() {
        XCTAssertEqual(parse("in 3 days").due, date(2026, 12, 12))
    }

    func testInTwoWeeks() {
        XCTAssertEqual(parse("in 2 weeks").due, date(2026, 12, 23))
    }

    func testNextWeek() {
        XCTAssertEqual(parse("submit report next week").due, date(2026, 12, 16))
    }

    // MARK: - Absolute dates

    func testDayMonthThatHasPassedRollsForward() {
        // 5 Dec has already gone; the user means next year, not a reminder in the past.
        let result = parse("5 dec 3pm")
        XCTAssertEqual(result.due, date(2027, 12, 5, 15, 0))
        XCTAssertTrue(result.hasTime)
    }

    func testMonthDay() {
        XCTAssertEqual(parse("dec 5").due, date(2027, 12, 5))
    }

    func testDayMonthStillAhead() {
        XCTAssertEqual(parse("31 dec").due, date(2026, 12, 31))
    }

    func testMonthRollsIntoNextYear() {
        XCTAssertEqual(parse("1 jan").due, date(2027, 1, 1))
    }

    func testOrdinalDay() {
        XCTAssertEqual(parse("rent 5th december").due, date(2027, 12, 5))
    }

    // MARK: - Times only

    func testClockTimeLaterToday() {
        let result = parse("standup at 14:30")
        XCTAssertEqual(result.title, "standup")
        XCTAssertEqual(result.due, date(2026, 12, 9, 14, 30))
        XCTAssertTrue(result.hasTime)
    }

    func testClockTimeAlreadyPassedMovesToTomorrow() {
        let result = parse("gym at 7am")
        XCTAssertEqual(result.title, "gym")
        XCTAssertEqual(result.due, date(2026, 12, 10, 7, 0))
        XCTAssertTrue(result.hasTime)
    }

    func testTonightIsSevenPm() {
        let result = parse("tonight")
        XCTAssertEqual(result.due, date(2026, 12, 9, 19, 0))
        XCTAssertTrue(result.hasTime)
    }

    func testNoonAndMidnight() {
        XCTAssertEqual(parse("lunch 12pm").due, date(2026, 12, 9, 12, 0))
        XCTAssertEqual(parse("deploy 12am").due, date(2026, 12, 10, 0, 0))
    }

    // MARK: - Tags

    func testLeadingTag() {
        let result = parse("#work buy milk")
        XCTAssertEqual(result.tags, ["work"])
        XCTAssertEqual(result.title, "buy milk")
    }

    func testIssueNumberIsNotATag() {
        let result = parse("issue #42")
        XCTAssertEqual(result.tags, [])
        XCTAssertEqual(result.title, "issue #42")
    }

    func testNestedTagAndDuplicates() {
        let result = parse("review #work/de5 #work tomorrow")
        XCTAssertEqual(result.tags, ["work/de5", "work"])
        XCTAssertEqual(result.title, "review")
        XCTAssertEqual(result.due, date(2026, 12, 10))
    }

    func testSecondHashInOneTokenIsNotASeparateTag() {
        // "#a/#b" is not tag syntax. The first tag swallows the slash, and the
        // stray hash stays in the title rather than inventing a label.
        let result = parse("#work/#de5")
        XCTAssertEqual(result.tags, ["work"])
        XCTAssertEqual(result.title, "#de5")
    }

    func testTagInsideSentence() {
        let result = parse("buy milk #home tomorrow 8am")
        XCTAssertEqual(result.tags, ["home"])
        XCTAssertEqual(result.title, "buy milk")
        XCTAssertEqual(result.due, date(2026, 12, 10, 8, 0))
    }

    // MARK: - Priority

    func testPriorityLevels() {
        XCTAssertEqual(parse("pay rent !").priority, .low)
        XCTAssertEqual(parse("pay rent !!").priority, .medium)
        XCTAssertEqual(parse("pay rent !!!").priority, .high)
        XCTAssertEqual(parse("pay rent !!!").title, "pay rent")
    }

    func testExclamationInWordsIsNotPriority() {
        XCTAssertEqual(parse("ship it!").priority, .none)
        XCTAssertEqual(parse("ship it!").title, "ship it!")
    }

    // MARK: - Everything at once

    func testFullLine() {
        let result = parse("call mom tomorrow 9am #family !!")
        XCTAssertEqual(result.title, "call mom")
        XCTAssertEqual(result.due, date(2026, 12, 10, 9, 0))
        XCTAssertTrue(result.hasTime)
        XCTAssertEqual(result.tags, ["family"])
        XCTAssertEqual(result.priority, .medium)
        XCTAssertTrue(result.carriesMetadata)
    }

    func testMetadataWithoutATitle() {
        let result = parse("!!! #work")
        XCTAssertEqual(result.title, "")
        XCTAssertEqual(result.tags, ["work"])
        XCTAssertEqual(result.priority, .high)
    }

    func testDanglingPrepositionIsTrimmed() {
        XCTAssertEqual(parse("call mom at").title, "call mom")
    }

    // MARK: - Foundation fallback

    func testSlashDateFallsBackToFoundation() {
        let result = parse("dinner 12/20/2026")
        XCTAssertEqual(result.title, "dinner")
        XCTAssertEqual(result.due, date(2026, 12, 20))
    }
}
