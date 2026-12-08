import Foundation
import Testing
@testable import OhMyLimitCore

struct ResetTimeStyleTests {
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return calendar
    }()

    private static func seoul(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int, year: Int = 2026) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private static let now = seoul(12, 8, 10, 30)

    @Test func countdownRoundsUpToWholeMinutes() {
        let cases: [(TimeInterval, String)] = [
            (42 * 60, "42분 후 초기화"),
            (30, "1분 후 초기화"),
            (-3_600, "1분 후 초기화"),
            (59 * 60 + 30, "1시간 0분 후 초기화"),
            (15 * 3_600 + 5 * 60, "15시간 5분 후 초기화"),
            (86_400 + 20 * 3_600, "1일 20시간 후 초기화"),
            (86_400 + 20 * 3_600 + 59 * 60, "1일 20시간 후 초기화"),
            (2 * 86_400, "2일 0시간 후 초기화"),
        ]
        for (offset, expected) in cases {
            #expect(ResetTimeStyle.countdown.text(until: Self.now.addingTimeInterval(offset), from: Self.now) == expected)
        }
    }

    @Test func clockNamesTodayTomorrowOrTheDate() {
        let cases: [(Date, String)] = [
            (Self.seoul(12, 8, 11, 5), "오늘 오전 11:05 초기화"),
            (Self.seoul(12, 8, 15, 0), "오늘 오후 3:00 초기화"),
            (Self.seoul(12, 8, 23, 59), "오늘 오후 11:59 초기화"),
            (Self.seoul(12, 9, 0, 0), "내일 오전 12:00 초기화"),
            (Self.seoul(12, 9, 9, 7), "내일 오전 9:07 초기화"),
            (Self.seoul(12, 9, 12, 0), "내일 오후 12:00 초기화"),
            (Self.seoul(12, 10, 15, 0), "12월 10일 (목) 오후 3:00 초기화"),
            (Self.seoul(1, 4, 8, 30, year: 2027), "1월 4일 (월) 오전 8:30 초기화"),
        ]
        for (reset, expected) in cases {
            #expect(ResetTimeStyle.clock.text(until: reset, from: Self.now, calendar: Self.calendar) == expected)
        }
    }

    @Test func clockFollowsTheCalendarTimeZone() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        #expect(ResetTimeStyle.clock.text(until: Self.seoul(12, 9, 0, 0), from: Self.now, calendar: utc)
            == "오늘 오후 3:00 초기화")
    }
}
