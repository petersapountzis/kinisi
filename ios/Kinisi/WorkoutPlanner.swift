import Foundation

// Deliberately exclude personal notes, workout IDs, GPS, biometrics and provider names.
struct PlannerInput: Encodable {
    struct Goals: Encodable {
        let miles: Double
        let runs, lifts: Int
    }
    struct Target: Encodable {
        let exercise: String
        let exerciseId: String?
        let reps, durationSeconds: Int?
        let weight: Double?
        let unit: String
        let rir: Int?

        init(_ set: LiftSet) {
            exercise = set.exercise
            exerciseId = set.exerciseId
            reps = set.reps
            durationSeconds = set.durationSeconds
            weight = set.weight
            unit = set.unit
            rir = set.rir
        }
    }
    struct Session: Encodable {
        let date, kind: String
        var title: String?
        var sets: [Target] = []
        var meters, seconds: Double?
    }
    let prompt, today: String
    let weeklyGoals: Goals
    let history, upcoming: [Session]

    init(prompt: String, now: Date = Date(), goals: Goals, workouts: [Workout], activities: [Activity], plans: [Plan]) {
        self.prompt = prompt
        weeklyGoals = goals
        let day = Day.key(now)
        today = day
        let calendar = Calendar(identifier: .gregorian)
        let start = Day.key(calendar.date(byAdding: .day, value: -27, to: now)!)
        let end = Day.key(calendar.date(byAdding: .day, value: 6, to: now)!)
        var linked = Set<Int64>()
        var recent = [Session]()
        for workout in workouts where (start...day).contains(workout.date) {
            let sets = workout.sets.filter(\.completed).map(Target.init)
            guard !sets.isEmpty else { continue }
            if let id = workout.garminActivityId { linked.insert(id) }
            recent.append(Session(date: workout.date, kind: "strength", sets: sets))
        }
        for activity in activities where (start...day).contains(activity.localDay) && !activity.linked(to: linked) {
            recent.append(Session(date: activity.localDay, kind: activity.activityType.typeKey,
                                  meters: activity.distance, seconds: activity.duration))
        }
        history = recent.sorted { $0.date > $1.date }
        upcoming = plans.filter { $0.status == "planned" && (day...end).contains($0.date) }
            .map { Session(date: $0.date, kind: $0.kind, title: $0.title, sets: $0.sets.map(Target.init)) }
            .sorted { $0.date < $1.date }
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        return try encoder.encode(self)
    }
}

struct PlannerReply: Decodable {
    let action, message: String
    let plans: [Plan]

    static func decode(_ data: Data) throws -> Self {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let result = try decoder.decode(Self.self, from: data)
        guard !result.message.isEmpty,
              result.plans.isEmpty ? ["clarify", "safety_stop"].contains(result.action) : result.action == "propose",
              result.plans.count <= 7,
              result.plans.allSatisfy({ plan in
                  plan.id == 0 && plan.status == "planned" && Day.formatter.date(from: plan.date) != nil &&
                  (plan.kind == "run" ? plan.sets.isEmpty : plan.kind == "strength" && !plan.sets.isEmpty) &&
                  plan.sets.count <= 100 && plan.sets.allSatisfy { !$0.completed && $0.exerciseId != nil }
              }) else { throw URLError(.cannotParseResponse) }
        return result
    }
}

#if canImport(UIKit)
import SwiftUI
import Mobile

private enum PlannerKey {
    static let account = "OpenAI"
    static var saved: Bool { (try? Credentials.readData(account: account)) != nil }

    static func generate(_ request: String) async throws -> Data {
        guard let data = try Credentials.readData(account: account),
              let key = String(data: data, encoding: .utf8), !key.isEmpty else {
            throw NSError(domain: "Kinisi", code: 1, userInfo: [NSLocalizedDescriptionKey: "Add your API key in Profile → OpenAI."])
        }
        return try await Task.detached(priority: .userInitiated) {
            var error: NSError?
            let response = MobileGenerateWorkouts(key, request, &error)
            if let error { throw error }
            return Data(response.utf8)
        }.value
    }
}

struct OpenAISettings: View {
    @State private var saved = PlannerKey.saved
    @State private var entry = ""
    @State private var problem = ""
    var changed: (Bool) -> Void = { _ in }

    var body: some View {
        Section {
            if saved {
                Label("API key saved", systemImage: "checkmark.circle.fill").foregroundStyle(.secondary)
            }
            SecureField(saved ? "Replace API key" : "OpenAI API key", text: $entry)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            Button(saved ? "Replace key" : "Save key") {
                let key = entry.trimmingCharacters(in: .whitespacesAndNewlines)
                guard key.hasPrefix("sk-"), key.count > 3, !key.contains(where: \.isWhitespace) else {
                    problem = "Paste an OpenAI API key beginning with sk-."
                    return
                }
                update(Data(key.utf8))
            }.disabled(entry.isEmpty)
            if saved {
                Button("Remove key", role: .destructive) { update(nil) }
            }
            Link("Manage OpenAI API keys", destination: URL(string: "https://platform.openai.com/api-keys")!)
            if !problem.isEmpty { Text(problem).foregroundStyle(.red) }
        } header: {
            Text("OpenAI")
        } footer: {
            Text("Your personal key stays in this iPhone’s Keychain and is used only for requests to OpenAI. Generating workouts uses your API account. Saving the key doesn’t send anything.")
        }
    }

    private func update(_ data: Data?) {
        do {
            try Credentials.write(data, account: PlannerKey.account)
            entry = ""
            problem = ""
            saved = data != nil
            changed(saved)
        } catch {
            problem = "Couldn’t update Keychain. Unlock your iPhone and try again."
        }
    }
}

private struct SelectedDraft: Identifiable {
    let id: Int
    let plan: Plan
}

struct WorkoutPlanner: View {
    @EnvironmentObject private var store: KinisiStore
    @Environment(\.dismiss) private var dismiss
    @State private var configured = PlannerKey.saved
    @AppStorage("weeklyMiles") private var miles = 0.0
    @AppStorage("weeklyRuns") private var runs = 0
    @AppStorage("weeklyLifts") private var lifts = 0
    @State private var prompt = ""
    @State private var reply: PlannerReply?
    @State private var selected: SelectedDraft?
    @State private var saved = Set<Int>()
    @State private var busy = false
    @State private var problem = ""

    private var context: PlannerInput {
        PlannerInput(prompt: prompt, goals: .init(miles: miles, runs: runs, lifts: lifts),
                     workouts: store.workouts, activities: store.activities, plans: store.plans)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("What would you like to train?") {
                    TextField("Give me a 45-minute upper body workout for tomorrow", text: $prompt, axis: .vertical)
                        .lineLimit(3...8)
                        .onChange(of: prompt) { reply = nil; problem = "" }
                }
                if !configured {
                    OpenAISettings { configured = $0 }
                }
                Section {
                    let input = context
                    LabeledContent("Previous 28 days", value: "\(input.history.count) sessions")
                    LabeledContent("Next 7 days", value: "\(input.upcoming.count) plans")
                    Button {
                        busy = true
                        Task { await generate(input) }
                    } label: {
                        if busy { ProgressView("Planning…") }
                        else { Label("Send and generate", systemImage: "sparkles") }
                    }
                    .disabled(!configured || prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || busy)
                } footer: {
                    Text("Sending shares your request, weekly goals, completed sets, activity dates, types, distances and durations, and upcoming plan titles and targets directly with OpenAI. Notes, heart rate and routes stay on your phone.")
                }
                if !problem.isEmpty { Text(problem).foregroundStyle(.red) }
                if let reply {
                    Section {
                        Text(reply.message)
                        ForEach(reply.plans.indices, id: \.self) { index in
                            let plan = reply.plans[index]
                            Button {
                                selected = SelectedDraft(id: index, plan: plan)
                            } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(plan.title).font(.headline)
                                    Text(plan.date + " · " + (saved.contains(index) ? "Saved" : "Review and edit"))
                                    if !plan.notes.isEmpty { Text(plan.notes).font(.footnote).foregroundStyle(.secondary) }
                                    if store.plans.contains(where: { $0.date == plan.date && $0.status == "planned" }) && !saved.contains(index) {
                                        Text("Already scheduled that day").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }.disabled(saved.contains(index))
                        }
                    } header: { Text(reply.action == "propose" ? "Your draft" : "Planner response") } footer: {
                        if !reply.plans.isEmpty { Text("Open each draft to edit it. Only Save adds it to your calendar.") }
                    }
                }
            }
            .disabled(busy)
            .navigationTitle("Plan a workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() }.disabled(busy) }
            .sheet(item: $selected) { draft in
                PlanEditor(plan: draft.plan, onDraftSaved: { saved.insert(draft.id) })
            }
        }.interactiveDismissDisabled(busy)
    }

    private func generate(_ input: PlannerInput) async {
        defer { busy = false }
        problem = ""
        reply = nil
        saved.removeAll()
        do {
            let body = String(decoding: try input.encoded(), as: UTF8.self)
            let response = try await PlannerKey.generate(body)
            reply = try PlannerReply.decode(response)
        } catch {
            configured = PlannerKey.saved
            problem = error.localizedDescription
        }
    }
}
#endif
