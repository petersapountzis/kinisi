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
    struct Turn: Encodable {
        let prompt, reply: String
        let drafts: [Session]

        init(_ request: String, _ response: PlannerReply) {
            prompt = request
            reply = response.message
            drafts = response.plans.map {
                Session(date: $0.date, kind: $0.kind, title: $0.title, sets: $0.sets.map(Target.init))
            }
        }
    }
    var conversation: [Turn] = []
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
    let id = UUID()
    let plan: Plan
}

private struct Exchange: Identifiable {
    let id = UUID()
    let turn: PlannerInput.Turn
    let drafts: [SelectedDraft]
}

struct WorkoutPlanner: View {
    @EnvironmentObject private var store: KinisiStore
    @AppStorage("weeklyMiles") private var miles = 0.0
    @AppStorage("weeklyRuns") private var runs = 0
    @AppStorage("weeklyLifts") private var lifts = 0
    @State private var prompt = ""
    @State private var messages: [Exchange] = []
    @State private var selected: SelectedDraft?
    @State private var saved = Set<UUID>()
    @State private var pending: String?
    @State private var problem = ""
    @State private var details = false
    @State private var setup = false
    @FocusState private var editing: Bool

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if messages.isEmpty && pending == nil {
                            suggestions
                        }
                        ForEach(messages) { message in
                            question(message.turn.prompt)
                            Text(message.turn.reply).textSelection(.enabled)
                            ForEach(message.drafts) { draft in
                                draftRow(draft)
                            }
                        }
                        if let pending {
                            question(pending)
                            ProgressView("Planning…")
                        }
                        if !problem.isEmpty { Text(problem).foregroundStyle(.red).font(.callout) }
                        Color.clear.frame(height: 1).id("end")
                    }.padding().frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: pending) {
                    withAnimation { proxy.scrollTo("end", anchor: .bottom) }
                }
            }
            composer
        }
        .background(Color.paper)
        .alert("What goes to OpenAI?", isPresented: $details) {
            Button("OK") {}
        } message: {
            Text("Each send includes your message, up to three previous exchanges and draft summaries, weekly goals, four weeks of completed sets and activity summaries, and the next seven days of plan titles and targets. Both periods include today. Your log notes, heart rate and routes stay private.")
        }
        .sheet(isPresented: $setup) {
            NavigationStack {
                Form { OpenAISettings { if $0 { setup = false } } }
                    .navigationTitle("OpenAI")
                    .toolbar { Button("Done") { setup = false } }
            }
        }
        .sheet(item: $selected) { draft in
            PlanEditor(plan: draft.plan, onDraftSaved: { saved.insert(draft.id) })
        }
    }

    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("What do you want to train?").font(.title2.weight(.semibold))
            ForEach(["Build today’s workout from my recent lifts", "Plan a 30-minute run", "Fit two strength sessions into my week"], id: \.self) { idea in
                Button {
                    prompt = idea
                    editing = true
                } label: {
                    HStack {
                        Text(idea).multilineTextAlignment(.leading)
                        Spacer()
                        Image(systemName: "arrow.up.left").font(.caption)
                    }
                }.font(.callout).foregroundStyle(.secondary)
            }
        }.padding(.top, editing ? 0 : 56)
    }

    private func question(_ text: String) -> some View {
        Text(text).padding(12).background(Color.iris.opacity(0.1), in: RoundedRectangle(cornerRadius: 16))
            .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func draftRow(_ draft: SelectedDraft) -> some View {
        let plan = draft.plan
        let done = saved.contains(draft.id)
        return Button { selected = draft } label: {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text(plan.title).font(.headline)
                    Text(plan.date + (done ? " · Saved" : " · Review and edit")).font(.subheadline)
                    if !plan.notes.isEmpty { Text(plan.notes).font(.footnote) }
                    if !done && store.plans.contains(where: { $0.date == plan.date && $0.status == "planned" }) {
                        Text("Already scheduled that day").font(.caption)
                    }
                }
                Spacer()
                Image(systemName: done ? "checkmark" : "chevron.right")
            }.padding().background(Color.iris.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
        }.buttonStyle(.plain).disabled(done)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button { details = true } label: {
                    Label("OpenAI · Training context", systemImage: "info.circle").font(.caption)
                }.foregroundStyle(.secondary)
                Spacer()
                if !messages.isEmpty {
                    Button("New chat", systemImage: "square.and.pencil") {
                        messages.removeAll()
                        saved.removeAll()
                        problem = ""
                        prompt = ""
                    }.labelStyle(.iconOnly).disabled(pending != nil)
                }
            }
            HStack(alignment: .bottom) {
                TextField("Ask Coach…", text: $prompt, axis: .vertical)
                    .focused($editing).lineLimit(1...6).padding(10).disabled(pending != nil)
                Button(action: send) {
                    Image(systemName: "arrow.up.circle.fill").font(.title).frame(width: 44, height: 44)
                }.accessibilityLabel("Send to OpenAI")
                    .disabled(pending != nil || prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }.padding(4).overlay(RoundedRectangle(cornerRadius: 18).stroke(.secondary.opacity(0.35)))
        }.padding()
    }

    private func send() {
        editing = false
        guard PlannerKey.saved else { setup = true; return }
        var input = PlannerInput(prompt: prompt, goals: .init(miles: miles, runs: runs, lifts: lifts),
                                 workouts: store.workouts, activities: store.activities, plans: store.plans)
        input.conversation = messages.suffix(3).map(\.turn)
        pending = prompt
        prompt = ""
        problem = ""
        Task {
            defer { pending = nil }
            do {
                let body = String(decoding: try input.encoded(), as: UTF8.self)
                let response = try await PlannerKey.generate(body)
                let reply = try PlannerReply.decode(response)
                messages.append(Exchange(turn: .init(input.prompt, reply),
                                         drafts: reply.plans.map { SelectedDraft(plan: $0) }))
            } catch {
                prompt = input.prompt
                problem = error.localizedDescription
            }
        }
    }
}
#endif
