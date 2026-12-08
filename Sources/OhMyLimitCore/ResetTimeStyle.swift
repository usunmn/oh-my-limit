import Foundation

/// How the popover words a quota reset: "1일 20시간 후 초기화" or "내일 오후 3:00 초기화".
public enum ResetTimeStyle: String, CaseIterable, Sendable {
    case countdown, clock

    public static let storageKey = "resetTimeStyle"

    public func text(until reset: Date, from now: Date, calendar: Calendar = .current) -> String {
        switch self {
        case .countdown:
            let remaining = max(1, Int(ceil(reset.timeIntervalSince(now) / 60)))
            let duration: String
            if remaining >= 1_440 {
                duration = "\(remaining / 1_440)일 \((remaining % 1_440) / 60)시간"
            } else if remaining >= 60 {
                duration = "\(remaining / 60)시간 \(remaining % 60)분"
            } else {
                duration = "\(remaining)분"
            }
            return "\(duration) 후 초기화"
        case .clock:
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "ko_KR")
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            if calendar.isDate(reset, inSameDayAs: now) {
                formatter.dateFormat = "'오늘' a h:mm"
            } else if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
                      calendar.isDate(reset, inSameDayAs: tomorrow) {
                formatter.dateFormat = "'내일' a h:mm"
            } else {
                formatter.dateFormat = "M월 d일 (E) a h:mm"
            }
            return formatter.string(from: reset) + " 초기화"
        }
    }
}
