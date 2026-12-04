import Foundation

func classTime(_ date: Date, timeZone: TimeZone) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = timeZone
    formatter.dateFormat = "HH:mm"
    return formatter.string(from: date)
}

enum ClassAvailability: Equatable {
    case available(Int)
    case full
    case unknown

    init(schedule: JSON) {
        guard let capacity = schedule["lesson_availability"].double,
              let reserved = schedule["reservations"].double,
              capacity.isFinite, reserved.isFinite,
              capacity >= 0, reserved >= 0,
              capacity <= Double(Int32.max), reserved <= Double(Int32.max),
              capacity.rounded() == capacity, reserved.rounded() == reserved else {
            self = .unknown
            return
        }
        let remaining = max(0, Int(capacity) - Int(reserved))
        self = remaining == 0 ? .full : .available(remaining)
    }

    var label: String {
        switch self {
        case .available(1): return "1 lugar"
        case .available(let count): return "\(count) lugares"
        case .full: return "Agotada"
        case .unknown: return "Cupo por confirmar"
        }
    }
}
