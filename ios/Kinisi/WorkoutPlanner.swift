import Foundation
import CryptoKit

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
        var hold: Bool?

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

        init(_ request: String, reply: String, plans: [Plan]) {
            prompt = request
            self.reply = reply
            drafts = plans.map {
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
            // Preserve progression safeguards without sharing workout titles or unfinished sets.
            let manual = ["rehab", "therapy", "physio"].contains { workout.title.localizedCaseInsensitiveContains($0) }
            let unfinished = Set(workout.sets.filter { !$0.completed }.map { $0.exercise.lowercased() })
            let sets = workout.sets.filter(\.completed).map { row in
                var target = Target(row)
                if manual || unfinished.contains(row.exercise.lowercased()) { target.hold = true }
                return target
            }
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

struct SelectedDraft: Identifiable, Codable {
    var id = UUID()
    let plan: Plan
    var saved = false
}

struct Exchange: Identifiable, Codable {
    var id = UUID()
    let prompt, reply: String
    var drafts: [SelectedDraft]
}

struct CoachChat: Identifiable, Codable {
    var id = UUID()
    var updated: Date
    var messages: [Exchange]

    var title: String {
        let words = messages.first?.prompt.split(whereSeparator: \.isWhitespace) ?? []
        return String(words.joined(separator: " ").prefix(48))
    }
}

struct CoachHistory {
    private let file: URL
    private(set) var chats: [CoachChat] = []
    private(set) var activeID: UUID?

    init(profile: String, directory: URL = .applicationSupportDirectory) throws {
        let name = profile.trimmingCharacters(in: .whitespacesAndNewlines)
        let digest = SHA256.hash(data: Data(name.utf8)).map { String(format: "%02x", $0) }.joined()
        file = directory.appendingPathComponent("coach-\(digest).json")
        do {
            chats = try JSONDecoder().decode([CoachChat].self, from: Data(contentsOf: file))
            activeID = chats.first?.id
        } catch CocoaError.fileReadNoSuchFile {
            // First visit for this profile.
        }
    }

    private var active: CoachChat? { chats.first { $0.id == activeID } }
    var messages: [Exchange] { active?.messages ?? [] }
    var context: [PlannerInput.Turn] {
        messages.suffix(3).map {
            PlannerInput.Turn($0.prompt, reply: $0.reply, plans: $0.drafts.map(\.plan))
        }
    }

    mutating func open(_ id: UUID?) { activeID = id }

    mutating func append(_ prompt: String, reply: PlannerReply, now: Date = Date()) throws {
        // The detached planner can return after its originating Coach view closed.
        try Task.checkCancellation()
        var chat = active ?? CoachChat(updated: now, messages: [])
        chat.messages.append(Exchange(prompt: prompt, reply: reply.message,
                                      drafts: reply.plans.map { SelectedDraft(plan: $0) }))
        try update(chat, now: now)
    }

    mutating func markSaved(_ id: UUID, now: Date = Date()) throws {
        guard var chat = active else { return }
        for index in chat.messages.indices {
            if let draft = chat.messages[index].drafts.firstIndex(where: { $0.id == id }) {
                chat.messages[index].drafts[draft].saved = true
                // The calendar save already succeeded. Block repeat saves in this session.
                do { try update(chat, now: now) }
                catch {
                    if let i = chats.firstIndex(where: { $0.id == chat.id }) { chats[i] = chat }
                    throw error
                }
                return
            }
        }
    }

    private mutating func update(_ chat: CoachChat, now: Date) throws {
        var latest = chat
        latest.updated = now
        let next = [latest] + chats.filter { $0.id != latest.id }.prefix(4)
        let archive = Array(next)
        try persist(archive)
        chats = archive
        activeID = latest.id
    }

    mutating func delete(_ id: UUID) throws {
        let remaining = chats.filter { $0.id != id }
        try persist(remaining)
        chats = remaining
        if activeID == id { activeID = nil }
    }

    private func persist(_ chats: [CoachChat]) throws {
        try JSONEncoder().encode(chats).write(to: file, options: [.atomic, .completeFileProtection])
    }
}

#if canImport(UIKit) && !PLANNER_TESTS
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

struct WorkoutPlanner: View {
    @AppStorage("profileName") private var profile = ""
    var body: some View { CoachView(profile: profile).id(profile) }
}

private struct CoachView: View {
    let profile: String
    @EnvironmentObject private var store: KinisiStore
    @AppStorage("weeklyMiles") private var miles = 0.0
    @AppStorage("weeklyRuns") private var runs = 0
    @AppStorage("weeklyLifts") private var lifts = 0
    @State private var prompt = ""
    @State private var history: CoachHistory?
    @State private var showingHistory = false
    private var messages: [Exchange] { history?.messages ?? [] }
    @State private var selected: SelectedDraft?
    @State private var pending: String?
    @State private var sendTask: Task<Void, Never>?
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
                            question(message.prompt)
                            Text(message.reply).textSelection(.enabled)
                            ForEach(message.drafts) { draft in
                                draftRow(draft)
                            }
                        }
                        if let pending {
                            question(pending)
                        }
                        if !problem.isEmpty { Text(problem).foregroundStyle(.red).font(.callout) }
                        Color.clear.frame(height: 1).id("end")
                    }.padding().frame(maxWidth: .infinity, alignment: .leading)
                }
                .overlay(alignment: .center) {
                    if pending != nil {
                        ProgressView("Planning…")
                            .font(.subheadline.weight(.medium))
                            .tint(Color.iris)
                            .padding(22)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
                            .allowsHitTesting(false)
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: history?.activeID, initial: true) {
                    proxy.scrollTo("end", anchor: .bottom)
                }
                .onChange(of: pending) {
                    withAnimation { proxy.scrollTo("end", anchor: .bottom) }
                }
            }
            composer
        }
        .background(Color.paper)
        .onAppear {
            guard history == nil else { return }
            do { history = try CoachHistory(profile: profile) }
            catch { problem = "Couldn’t open Coach history. Reopen Coach to retry." }
        }
        .onDisappear {
            sendTask?.cancel()
            sendTask = nil
            if let pending { prompt = pending }
            pending = nil
        }
        .sheet(isPresented: $showingHistory) { historySheet }
        .alert("What goes to OpenAI?", isPresented: $details) {
            Button("OK") {}
        } message: {
            Text("Each send includes your message, up to three previous exchanges and draft summaries, weekly goals, four weeks of completed sets, suggested lift targets and activity summaries, and the next seven days of plan titles and targets. Both periods include today. Your log notes, heart rate and routes stay private.")
        }
        .sheet(isPresented: $setup) {
            NavigationStack {
                Form { OpenAISettings { if $0 { setup = false } } }
                    .navigationTitle("OpenAI")
                    .toolbar { Button("Done") { setup = false } }
            }
        }
        .sheet(item: $selected) { draft in
            PlanEditor(plan: draft.plan, onDraftSaved: {
                do { try history?.markSaved(draft.id) }
                catch { problem = "Workout saved, but Coach couldn’t record its saved status." }
            })
        }
    }

    private func switchChat(_ id: UUID?) {
        history?.open(id)
        prompt = ""
        problem = ""
        showingHistory = false
    }

    private var historySheet: some View {
        NavigationStack {
            List {
                ForEach(history?.chats ?? []) { chat in
                    Button { switchChat(chat.id) } label: {
                        VStack(alignment: .leading) {
                            Text(chat.title).lineLimit(1)
                            Text(chat.updated, format: .dateTime.month().day().year().hour().minute())
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .swipeActions {
                        Button("Delete", role: .destructive) {
                            let current = history?.activeID == chat.id
                            do {
                                try history?.delete(chat.id)
                                if current { switchChat(nil) }
                            } catch {
                                showingHistory = false
                                problem = "Couldn’t delete this chat."
                            }
                        }
                    }
                }
            }
            .overlay {
                if history == nil {
                    ContentUnavailableView("History unavailable", systemImage: "exclamationmark.triangle",
                                           description: Text("Reopen Coach to try again."))
                } else if history?.chats.isEmpty == true {
                    ContentUnavailableView("No chats yet", systemImage: "clock.arrow.circlepath",
                                           description: Text("After Coach replies, your five most recent chats appear here on this iPhone."))
                }
            }
            .navigationTitle("Coach history")
            .toolbar { Button("Done") { showingHistory = false } }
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
        let done = draft.saved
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
                Button("History", systemImage: "clock.arrow.circlepath") {
                    editing = false
                    showingHistory = true
                }.font(.caption.weight(.medium)).disabled(pending != nil)
                if !messages.isEmpty {
                    Button("New chat", systemImage: "square.and.pencil") {
                        switchChat(nil)
                    }.labelStyle(.iconOnly).disabled(pending != nil)
                }
            }
            HStack(alignment: .bottom) {
                TextField("Ask Coach…", text: $prompt, axis: .vertical)
                    .focused($editing).lineLimit(1...6).padding(10).disabled(pending != nil)
                Button(action: send) {
                    Image(systemName: "arrow.up.circle.fill").font(.title).frame(width: 44, height: 44)
                }.accessibilityLabel("Send to OpenAI")
                    .disabled(history == nil || pending != nil || prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }.padding(4).overlay(RoundedRectangle(cornerRadius: 18).stroke(.secondary.opacity(0.35)))
        }.padding()
    }

    private func send() {
        editing = false
        guard PlannerKey.saved else { setup = true; return }
        var input = PlannerInput(prompt: prompt, goals: .init(miles: miles, runs: runs, lifts: lifts),
                                 workouts: store.workouts, activities: store.activities, plans: store.plans)
        input.conversation = history?.context ?? []
        pending = prompt
        prompt = ""
        problem = ""
        sendTask = Task { @MainActor in
            defer {
                if !Task.isCancelled {
                    pending = nil
                    sendTask = nil
                }
            }
            do {
                let body = String(decoding: try input.encoded(), as: UTF8.self)
                let response = try await PlannerKey.generate(body)
                guard !Task.isCancelled else { return }
                let reply = try PlannerReply.decode(response)
                do { try history?.append(input.prompt, reply: reply) }
                catch {
                    prompt = input.prompt
                    problem = "Couldn’t save the reply. Your existing chats are unchanged."
                }
            } catch {
                guard !Task.isCancelled else { return }
                prompt = input.prompt
                problem = error.localizedDescription
            }
        }
    }
}
#endif
