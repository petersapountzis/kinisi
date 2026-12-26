import Foundation

// A nonoptional wrapper requires the key and preserves explicit nulls on encoding.
@propertyWrapper
struct Nullable<Value: Codable & Equatable>: Codable, Equatable {
    var wrappedValue: Value?

    init(from decoder: Decoder) throws {
        wrappedValue = try decoder.singleValueContainer().decode(Value?.self)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(wrappedValue)
    }
}

struct WorkoutProposal: Codable, Equatable {
    enum Action: String, Codable {
        case update = "update_plan", create = "create_plan", clarify, safety = "safety_stop", error
    }

    struct Prescription: Codable, Equatable {
        @Nullable var reps: Int?
        @Nullable var seconds: Int?
        @Nullable var loadKg: Double?

        enum CodingKeys: String, CodingKey { case reps, seconds, loadKg = "load_kg" }

        var valid: Bool {
            (reps == nil) != (seconds == nil) && (reps ?? seconds ?? 0) > 0 &&
                (loadKg ?? 0).isFinite && (loadKg ?? 0) >= 0
        }

        var label: String {
            let amount = reps.map { "\($0) reps" } ?? "\(seconds ?? 0) s"
            return amount + (loadKg.map { " · \($0.formatted(.number.precision(.fractionLength(0...8)))) kg" } ?? "")
        }
    }

    struct Exercise: Codable, Equatable {
        let id: String
        let sets: [Prescription]

        enum CodingKeys: String, CodingKey { case id = "exercise_id", sets }
    }

    let version: Int
    let action: Action
    @Nullable var planID: Int?
    @Nullable var date: String?
    @Nullable var title: String?
    let exercises: [Exercise]
    let message: String
    let warnings: [String]

    enum CodingKeys: String, CodingKey {
        case version, action, planID = "plan_id", date, title, exercises, message, warnings
    }

    var displayDate: String? {
        guard let date, date.utf8.count == 10 else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        guard let day = formatter.date(from: date), formatter.string(from: day) == date else { return nil }
        formatter.dateFormat = "EEEE, MMMM d, yyyy"
        return formatter.string(from: day)
    }

    var valid: Bool {
        guard version == 1, !message.isBlank else { return false }
        switch action {
        case .clarify, .error, .safety:
            return planID == nil && date == nil && title == nil && exercises.isEmpty
        case .create, .update:
            return (action == .create ? planID == nil : (planID ?? 0) > 0) &&
                displayDate != nil && title?.isBlank == false && !exercises.isEmpty &&
                Set(exercises.map(\.id)).count == exercises.count &&
                exercises.allSatisfy { !$0.id.isBlank && !$0.sets.isEmpty && $0.sets.allSatisfy(\.valid) }
        }
    }

    struct Change: Equatable {
        let id: String
        let before: [Prescription]
        let after: [Prescription]
        let oldPosition: Int?
        let newPosition: Int?
    }

    func changes(from original: WorkoutProposal?) -> [Change] {
        let old = action == .update ? original?.exercises ?? [] : []
        let proposedIDs = exercises.map(\.id)
        let ids = proposedIDs + old.map(\.id).filter { !proposedIDs.contains($0) }
        return ids.compactMap { id in
            let oldIndex = old.firstIndex { $0.id == id }
            let newIndex = exercises.firstIndex { $0.id == id }
            let before = oldIndex.map { old[$0].sets } ?? []
            let after = newIndex.map { exercises[$0].sets } ?? []
            guard oldIndex != newIndex || before != after else { return nil }
            return Change(id: id, before: before, after: after,
                          oldPosition: oldIndex.map { $0 + 1 }, newPosition: newIndex.map { $0 + 1 })
        }
    }

    func canConfirm(original: WorkoutProposal?) -> Bool {
        guard valid else { return false }
        if action == .create { return true }
        guard action == .update, let original, original.valid,
              original.planID == planID, original.date == date else { return false }
        return !changes(from: original).isEmpty
    }
}

extension String {
    var isBlank: Bool { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}
