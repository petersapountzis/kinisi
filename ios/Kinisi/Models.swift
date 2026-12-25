import SwiftUI

extension Color {
    private static func pair(_ light: Int, _ dark: Int) -> Color {
        Color(uiColor: UIColor { traits in
            let n = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(n >> 16) / 255, green: CGFloat((n >> 8) & 255) / 255, blue: CGFloat(n & 255) / 255, alpha: 1)
        })
    }
    static let paper = pair(0xFAF9F6, 0x151518)
    static let ink = pair(0x222126, 0xF4F1EC)
    static let muted = pair(0x65636B, 0xABA9B1)
    static let panel = pair(0xF0EFED, 0x242429)
    static let iris = pair(0x695495, 0xBDACDF)
    static let gold = pair(0x96601B, 0xE6BD78)
}

enum DashboardMode: Hashable { case week, month, forecast }
enum Sheet: Identifiable {
    case workout(Workout), suggestion(Suggestion), activity(Activity), plan(Plan), food(Food), settings
    var id: String {
        switch self {
        case .workout(let w): "workout-\(w.id)"
        case .suggestion(let s): "suggestion-\(s.date)"
        case .activity(let a): "activity-\(a.id)"
        case .plan(let p): "plan-\(p.id)"
        case .food(let f): "food-\(f.id)"
        case .settings: "settings"
        }
    }
}

enum Day {
    static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = .autoupdatingCurrent
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    static func key(_ date: Date = Date()) -> String { formatter.string(from: date) }
}

struct Workout: Codable, Equatable, Identifiable {
    var id: Int64 = 0
    var date, title: String
    var garminActivityId: Int64? = nil
    var sets: [LiftSet] = []
}
struct LiftSet: Codable, Equatable {
    var exercise: String
    var exerciseId: String? = nil
    var reps: Int? = nil
    var weight: Double? = nil
    var unit = "lb"
    var completed = false
}
struct ActivityType: Codable, Equatable { var typeKey: String }
struct Activity: Codable, Equatable, Identifiable {
    var id: Int64 { activityId }
    var activityId: Int64
    var activityName, startTimeLocal, notes: String
    var activityType: ActivityType
    var distance, duration, averageHR, maxHR, elevationGain: Double?
}
struct Plan: Codable, Equatable, Identifiable {
    var id: Int64 = 0
    var date, title: String
    var kind = "strength", status = "planned", notes = ""
}
struct Food: Codable, Equatable, Identifiable {
    var id: Int64 = 0
    var date, description: String
    var proteinG: Double? = nil
}
struct Muscle: Codable, Equatable { var id, name, role, group: String }
struct Exercise: Codable, Equatable, Identifiable {
    var id, name: String
    var categories, equipment: [String]
    var muscles: [Muscle]
}
struct Catalog: Decodable { var exercises: [Exercise] }
struct Suggestion: Codable, Equatable, Identifiable {
    var id: String { date }
    var date, title, reason: String
    var exercises: [Recommendation]
}
struct Recommendation: Codable, Equatable {
    var exercise, reason: String
    var sets: [LiftSet]
    var minReps, maxReps: Int
    var increment: Double
}
