import SwiftUI

// ContinuousClock advances during device sleep. UI ticks only redraw the countdown.
struct SetCountdown: Identifiable {
    typealias Instant = ContinuousClock.Instant
    enum Phase {
        case running(Instant)
        case paused(Duration)
        case review
        case ended
    }

    let id: UUID
    let target: Int
    private(set) var phase: Phase
    var seconds = ""

    init?(_ row: DraftSet, at now: Instant) {
        guard row.timed, !row.completed, row.validCount, let count = row.count else { return nil }
        id = row.id
        target = count
        phase = .running(now + .seconds(count))
    }

    func remaining(at now: Instant) -> Int {
        let duration: Duration
        switch phase {
        case .running(let deadline): duration = max(.zero, now.duration(to: deadline))
        case .paused(let left): duration = left
        default: return 0
        }
        let parts = duration.components
        return Int(parts.seconds) + (parts.attoseconds > 0 ? 1 : 0)
    }

    mutating func refresh(at now: Instant) {
        if case .running(let deadline) = phase, now >= deadline { stop(at: now) }
    }

    mutating func pause(at now: Instant) {
        refresh(at: now)
        guard case .running(let deadline) = phase else { return }
        phase = .paused(now.duration(to: deadline))
    }

    mutating func resume(at now: Instant) {
        guard case .paused(let left) = phase else { return }
        phase = .running(now + left)
    }

    mutating func stop(at now: Instant) {
        switch phase {
        case .running, .paused:
            seconds = String(target - remaining(at: now))
            phase = .review
        default: break
        }
    }

    mutating func cancel() { phase = .ended }

    mutating func complete(_ rows: inout [DraftSet]) -> Bool {
        guard case .review = phase, let index = rows.firstIndex(where: { $0.id == id }),
              rows[index].timed, !rows[index].completed else { return false }
        var result = rows[index]
        result.reps = seconds
        guard result.canFinish else { return false }
        result.rir = nil
        result.completed = true
        rows[index] = result
        phase = .ended
        return true
    }
}

// Keep partial keyboard input intact until the user saves (including a trailing decimal).
struct DraftSet: Identifiable, Equatable {
    let id = UUID()
    var reps = ""
    var timed = false
    var weight = ""
    var unit = "lb"
    var completed = false
    var rir: Int? = nil

    var load: Double? { Double(weight.replacingOccurrences(of: ",", with: ".")) }
    var count: Int? { Int(reps) }
    var validCount: Bool { count.map { (1...(timed ? 86_400 : 1_000)).contains($0) } ?? false }
    var validWeight: Bool { load.map { (0...10000).contains($0) } ?? false }
    static let ratings = 0...5
    var canFinish: Bool {
        validCount && (validWeight || (timed && weight.isEmpty)) &&
            (timed || rir.map { Self.ratings.contains($0) } ?? true)
    }

    var logDraft: DraftSet {
        var draft = self
        if !completed { draft.reps = "" }
        draft.completed = true
        return draft
    }

    var effortLabel: String {
        rir.map { $0 == 5 ? "5+" : String($0) } ?? "Optional"
    }

    var valid: Bool {
        (reps.isEmpty || validCount) && (weight.isEmpty || validWeight) && (!completed || canFinish)
    }

    func copyTargets() -> DraftSet { DraftSet(reps: reps, timed: timed, weight: weight, unit: unit) }
}

struct DraftMove: Identifiable, Equatable {
    let id = UUID()
    var name: String
    var catalogID: String?
    var rows: [DraftSet]
    var reason = ""
    var repRange = ""
    var increment: Double = 0

    var basis: String? {
        switch name.lowercased() {
        case "dumbbell bench press", "db bench", "db bench press", "dumbbell bench":
            return "Weight per dumbbell"
        case "bulgarian split squat with dumbbells", "bulgarian split squat", "bss":
            return "Combined weight of both dumbbells"
        default: return nil
        }
    }

    mutating func adjust(_ delta: Double) {
        for i in rows.indices where !rows[i].completed {
            if let load = rows[i].load { rows[i].weight = loadText(load + delta) }
        }
    }

    var timed: Bool {
        get { rows.first?.timed ?? false }
        set {
            guard timed != newValue, !rows.contains(where: \.completed) else { return }
            for i in rows.indices {
                rows[i].timed = newValue
                rows[i].reps = ""
                rows[i].rir = nil
            }
        }
    }

    mutating func usePrevious(_ history: [LiftSet]) {
        if let first = history.first { timed = first.durationSeconds != nil }
        let matching = history.filter { ($0.durationSeconds != nil) == timed }
        for (i, set) in zip(rows.indices, matching) where !rows[i].completed {
            rows[i].weight = set.weight.map(loadText) ?? ""
            rows[i].reps = (set.durationSeconds ?? set.reps).map(String.init) ?? ""
            rows[i].unit = set.unit
        }
    }

    var lastEntered: DraftSet? {
        rows.last(where: \.completed) ?? rows.last { !$0.reps.isEmpty || !$0.weight.isEmpty }
    }

    // Preserve completed work and keep effort ratings specific to each set.
    mutating func applyTargets(_ source: DraftSet?) {
        guard let source else { return }
        for i in rows.indices where !rows[i].completed && rows[i].id != source.id {
            if !source.reps.isEmpty { rows[i].reps = source.reps }
            if !source.weight.isEmpty || source.timed {
                rows[i].weight = source.weight
                rows[i].unit = source.unit
            }
        }
    }
}

private struct ExerciseSelection: Identifiable {
    let id = UUID()
    var replacing: UUID? = nil
}

private func loadText(_ weight: Double) -> String {
    let text = String(weight)
    return text.hasSuffix(".0") ? String(text.dropLast(2)) : text
}

private extension DraftSet {
    init(_ set: LiftSet) {
        let count = set.durationSeconds ?? set.reps
        self.init(reps: count.flatMap { $0 > 0 ? String($0) : nil } ?? "",
                  timed: set.durationSeconds != nil,
                  weight: set.weight.map(loadText) ?? "",
                  unit: set.unit, completed: set.completed, rir: set.rir)
    }
}

extension DraftMove {
    static func make(_ sets: [LiftSet], suggestion: Suggestion?) -> [DraftMove] {
        var moves: [DraftMove] = []
        for (index, set) in sets.enumerated() {
            if index > 0, set.continuesCard(after: sets[index - 1]) {
                moves[moves.count - 1].rows.append(DraftSet(set))
            } else {
                var move = DraftMove(name: set.exercise, catalogID: set.exerciseId, rows: [DraftSet(set)])
                if let rec = suggestion?.exercises.first(where: { $0.exercise == set.exercise }) {
                    move.reason = rec.reason
                    if rec.minReps > 0 { move.repRange = "\(rec.minReps)–\(rec.maxReps) reps" }
                    move.increment = rec.increment
                }
                moves.append(move)
            }
        }
        return moves
    }

    var sets: [LiftSet] {
        rows.map {
            LiftSet(exercise: name, exerciseId: catalogID, reps: $0.timed ? nil : $0.count, weight: $0.load,
                    unit: $0.unit, completed: $0.completed, rir: $0.completed && !$0.timed ? $0.rir : nil,
                    durationSeconds: $0.timed ? ($0.count ?? 0) : nil)
        }
    }
}

struct SessionDraft: Equatable {
    var workout: Workout
    var moves: [DraftMove]

    mutating func reorder(from offsets: IndexSet, to destination: Int) {
        moves.move(fromOffsets: offsets, toOffset: destination)
    }

    var payload: Workout {
        var result = workout
        result.title = result.title.trimmingCharacters(in: .whitespacesAndNewlines)
        result.sets = []
        for move in moves {
            var sets = move.sets
            // Only adjacent matching cards need an explicit boundary in the flat session.
            if let previous = result.sets.last, let first = sets.first, first.continuesCard(after: previous) {
                sets[0].startsCard = true
            }
            result.sets.append(contentsOf: sets)
        }
        return result
    }
    var issue: String? {
        guard total > 0 else { return "Add an exercise before saving." }
        let name = workout.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return "Give this workout a name." }
        guard name.utf8.count <= 100 else { return "Shorten the workout name." }
        for move in moves {
            if let index = move.rows.firstIndex(where: { !$0.valid }) {
                if move.timed {
                    return "\(move.name), set \(index + 1). Enter 1–86,400 seconds. Weight is optional (0–10,000)."
                }
                return "\(move.name), set \(index + 1). Enter 1–1000 reps and a weight from 0 to 10,000. Only unfinished sets can have blank values."
            }
        }
        return nil
    }

    mutating func choose(_ name: String, catalogID: String?, replacing id: UUID?) {
        if let id, let i = moves.firstIndex(where: { $0.id == id }) {
            // Never relabel completed sets or carry a different movement's load forward.
            let pending = moves[i].rows.filter { !$0.completed }
            guard !pending.isEmpty else { return }
            let replacement = DraftMove(name: name, catalogID: catalogID,
                                        rows: pending.map { DraftSet(unit: $0.unit) })
            moves[i].rows.removeAll { !$0.completed }
            if moves[i].rows.isEmpty { moves[i] = replacement }
            else { moves.insert(replacement, at: i + 1) }
        } else {
            if workout.id == 0 && payload.title.isEmpty { workout.title = "Strength" }
            let count = min(3, 100 - total)
            moves.append(DraftMove(name: name, catalogID: catalogID, rows: (0..<count).map { _ in DraftSet() }))
        }
    }

    var total: Int { moves.reduce(0) { $0 + $1.rows.count } }
    var done: Int { moves.reduce(0) { $0 + $1.rows.filter(\.completed).count } }
}

#if canImport(UIKit)
private enum EditorPrompt: Identifiable {
    case discard, delete, finish, remove(UUID), problem(String)
    var id: String { String(describing: self) }
}

struct WorkoutEditor: View {
    @EnvironmentObject private var store: KinisiStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft: SessionDraft
    @State private var baseline: SessionDraft
    @State private var suggestion: Suggestion?
    @State private var picker: ExerciseSelection?
    @State private var prompt: EditorPrompt?
    @State private var busy = false
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var debounce: Task<Void, Never>?
    @State private var saving = false
    @State private var saveError: String?
    @State private var history: [String: [LiftSet]] = [:]
    @State private var barbells: Set<String> = []
    @State private var initialScroll: UUID?
    @State private var appeared = false
    @State private var countdown: SetCountdown?
    @State private var reordering = false
    @State private var logging: DraftSet?

    init(workout: Workout, suggestion: Suggestion? = nil) {
        var initial = workout
        if let suggestion {
            initial.sets = suggestion.exercises.flatMap(\.sets)
            for index in initial.sets.indices { initial.sets[index].completed = false }
        }
        let value = SessionDraft(workout: initial, moves: DraftMove.make(initial.sets, suggestion: suggestion))
        _draft = State(initialValue: value)
        _baseline = State(initialValue: value)
        _suggestion = State(initialValue: suggestion)
    }

    private var changed: Bool { draft != baseline }
    private var reviewing: Bool { suggestion != nil }
    private var saved: Bool { draft.workout.id > 0 }
    private var dateBinding: Binding<Date> {
        Binding(get: {
            Day.formatter.date(from: draft.workout.date) ?? Date()
        }, set: { date in
            let next = Day.key(date)
            if next != draft.workout.date { draft.workout.garminActivityId = nil }
            draft.workout.date = next
        })
    }

    private var matches: [Activity] {
        store.imports.all.filter {
            $0.activityId == draft.workout.garminActivityId ||
            ($0.startTimeLocal.hasPrefix(draft.workout.date) &&
             ["strength_training", "fitness_equipment"].contains($0.activityType.typeKey.lowercased()))
        }
    }

    private func loadHistory() {
        // Workouts are ordered by date and id. Keep the latest completed
        // session per movement, including only the rows actually performed.
        var latest: [String: [LiftSet]] = [:]
        for workout in store.workouts where workout.date <= draft.workout.date && workout.id != draft.workout.id {
            if saved && workout.date == draft.workout.date && workout.id > draft.workout.id { continue }
            let rows = workout.sets.filter(\.completed)
            for (key, entries) in Dictionary(grouping: rows, by: { $0.exercise.lowercased() }) {
                latest[key] = entries
            }
        }
        history = latest
    }

    private var live: Bool {
        draft.workout.date == Day.key() && !store.sessions.isFinished(draft.workout)
    }

    private func startEditor() {
        guard !appeared else { return }
        appeared = true
        barbells = Set(store.exercises.filter { $0.equipment.contains("barbell") || $0.equipment.contains("trap_bar") }.map(\.id))
        loadHistory()
        guard saved else { return }
        if let source = store.acceptedSuggestion(for: draft.workout.id) {
            draft.moves = DraftMove.make(draft.workout.sets, suggestion: source)
            baseline = draft
        }
        store.track(draft.workout)
        if draft.done > 0 && draft.done < draft.total {
            initialScroll = draft.moves.first { $0.rows.contains { !$0.completed } }?.id
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let suggestion {
                        Label("Suggested workout", systemImage: "sparkles")
                            .font(.headline).foregroundStyle(Color.iris)
                        Text(suggestion.reason).font(.subheadline).foregroundStyle(Color.muted)
                    }
                    sessionInfo
                    if live && !reviewing && draft.moves.count > 1 {
                        Button {
                            hideKeyboard()
                            reordering = true
                        } label: {
                            Label("Reorder exercises", systemImage: "arrow.up.arrow.down")
                                .frame(minHeight: 44)
                        }
                    }
                    ForEach($draft.moves) { $move in
                        let id = move.id
                        ExerciseBlock(move: $move, reviewing: reviewing,
                                      canAdd: draft.total < 100,
                                      previous: history[move.name.lowercased()] ?? [],
                                      barbell: barbells.contains(move.catalogID ?? ""),
                                      live: live, startTimer: { countdown = $0 },
                                      canComplete: {
                                          if let issue = draft.issue { prompt = .problem(issue); return false }
                                          return true
                                      },
                                      swap: { picker = ExerciseSelection(replacing: id) },
                                      remove: { prompt = .remove(id) })
                            .padding(.vertical, 3)
                            .id(id)
                    }
                    AddExerciseButton { picker = ExerciseSelection() }
                        .disabled(draft.total >= 100)
                    Text(draft.total >= 100 ? "100-set limit reached." : "For bodyweight movements enter 0. Targets can stay blank until you train.")
                        .font(.footnote).foregroundStyle(Color.muted)
                    if saved {
                        Button("Delete workout", role: .destructive) { prompt = .delete }.disabled(saving)
                            .frame(maxWidth: .infinity, minHeight: 48)
                    }
                }
                .padding(16)
                .scrollTargetLayout()
            }
            .scrollPosition(id: $initialScroll, anchor: .top)
            .scrollDismissesKeyboard(.interactively)
            .background(Color.paper)
            .navigationTitle(reviewing ? "Review" : saved ? "Workout" : "New workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        close()
                    }.disabled(saving)
                }
                if saved && draft.done > 0 && draft.done < draft.total && live {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Finish") { prompt = .finish }.disabled(changed || saving)
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { hideKeyboard() }
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) { RestBanner() }
            .safeAreaInset(edge: .bottom, spacing: 0) { saveBar }
            .disabled(busy)
        }
        .tint(Color.iris)
        .interactiveDismissDisabled(changed || busy || saving)
        .onAppear { startEditor() }
        .onChange(of: draft) { old, new in
            if old.workout.date != new.workout.date { loadHistory() }
            scheduleSave(immediately: old.done != new.done || old.total != new.total)
        }
        .onChange(of: phase) { _, phase in
            if phase != .active { scheduleSave(immediately: true) }
        }
        .onDisappear {
            debounce?.cancel()
            store.closeEditor(draft.workout.id)
            if saved { Task { await store.reload() } }
        }
        .onReceive(RestTimer.shared.$logRequest.compactMap { $0 }.receive(on: RunLoop.main)) { key in
            guard countdown == nil, RestTimer.shared.logRequest == key, !reviewing, live,
                  let next = draft.payload.upcomingSet, next.key == key, next.seconds == nil,
                  let row = draft.moves.lazy.flatMap({ $0.rows }).first(where: { !$0.completed }) else { return }
            RestTimer.shared.logRequest = nil
            logging = row
        }
        .sheet(isPresented: $reordering) {
            NavigationStack {
                List {
                    ForEach(draft.moves) { move in
                        HStack {
                            Text(move.name)
                            Spacer()
                            Text("\(move.rows.filter(\.completed).count)/\(move.rows.count) done")
                                .font(.subheadline).monospacedDigit().foregroundStyle(Color.muted)
                        }
                        .frame(minHeight: 44)
                        .listRowBackground(Color.panel)
                    }
                    .onMove { draft.reorder(from: $0, to: $1) }
                }
                .environment(\.editMode, .constant(.active))
                .scrollContentBackground(.hidden)
                .background(Color.paper)
                .navigationTitle("Reorder exercises")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { reordering = false }
                    }
                }
            }
            .tint(Color.iris)
        }
        .sheet(item: $countdown) { timer in
            if let move = draft.moves.first(where: { $0.rows.contains { $0.id == timer.id } }),
               let index = move.rows.firstIndex(where: { $0.id == timer.id }) {
                CountdownSheet(timer: timer, title: "\(move.name) · Set \(index + 1)") { clock in
                    guard let i = draft.moves.firstIndex(where: { $0.id == move.id }),
                          clock.complete(&draft.moves[i].rows) else { return "Check seconds and weight." }
                    if live { RestTimer.shared.start() }
                    return nil
                }
            }
        }
        .sheet(item: $logging) { row in
            if let next = draft.payload.upcomingSet {
                LogSetForm(exercise: next.exercise, number: next.number, target: next.reps, row: row) { result in
                    guard let i = draft.moves.firstIndex(where: { $0.rows.contains { $0.id == row.id } }),
                          let j = draft.moves[i].rows.firstIndex(where: { $0.id == row.id }),
                          !draft.moves[i].rows[j].completed else { return }
                    draft.moves[i].rows[j] = result
                    if draft.done < draft.total { RestTimer.shared.start() }
                }
            }
        }
        .sheet(item: $picker) { selection in
            let current = draft.moves.first { $0.id == selection.replacing }
            ExerciseSearch(catalog: store.exercises, replacing: current, recent: Set(history.keys)) { name, catalogID in
                draft.choose(name, catalogID: catalogID, replacing: selection.replacing)
                picker = nil
            }
        }
        .alert(item: $prompt) { item in
            switch item {
            case .discard:
                return Alert(title: Text("Discard unsaved edits?"),
                             primaryButton: .destructive(Text("Discard")) { dismiss() },
                             secondaryButton: .cancel())
            case .finish:
                return Alert(title: Text("Finish this workout?"),
                             message: Text("Only the \(draft.done) completed sets will count. You can edit the remaining sets later."),
                             primaryButton: .default(Text("Finish")) {
                                 store.finish(draft.workout)
                                 dismiss()
                             }, secondaryButton: .cancel())
            case .delete:
                return Alert(title: Text("Delete this workout and all its sets?"),
                             primaryButton: .destructive(Text("Delete")) { deleteWorkout() },
                             secondaryButton: .cancel())
            case .remove(let id):
                return Alert(title: Text("Remove exercise and all its sets?"),
                             primaryButton: .destructive(Text("Remove")) { draft.moves.removeAll { $0.id == id } },
                             secondaryButton: .cancel())
            case .problem(let message):
                return Alert(title: Text("Workout not saved"), message: Text(message), dismissButton: .default(Text("OK")))
            }
        }
    }

    private var sessionInfo: some View {
        VStack(spacing: 10) {
            TextField("Workout name", text: $draft.workout.title)
                .font(.title2.bold()).textInputAutocapitalization(.words).frame(minHeight: 44)
            DatePicker("Date", selection: dateBinding, displayedComponents: .date)
            if draft.total > 0 {
                SaveRoutineButton(workout: draft.payload).disabled(draft.issue != nil)
            }
            if let notes = draft.workout.notes, !notes.isEmpty {
                Text(notes).frame(maxWidth: .infinity, alignment: .leading)
                    .font(.subheadline).foregroundStyle(Color.muted)
            }
            if saved && !reviewing && draft.done == 0 && draft.workout.date > Day.key() {
                StartPlanButton(date: draft.workout.date) {
                    dateBinding.wrappedValue = Date()
                    scheduleSave(immediately: true)
                }.disabled(saving || draft.issue != nil)
            }
            if !matches.isEmpty || draft.workout.garminActivityId != nil {
                Picker("Activity", selection: $draft.workout.garminActivityId) {
                    Text("Automatic").tag(nil as Int64?)
                    ForEach(matches, id: \.activityId) { match in
                        Text("\(match.activityName) · \(String(match.startTimeLocal.dropFirst(11).prefix(5)))")
                            .tag(Optional(match.activityId))
                    }
                    if let linked = draft.workout.garminActivityId, !matches.contains(where: { $0.activityId == linked }) {
                        Text("Linked activity").tag(Optional(linked))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(16)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: 20))
    }

    private var status: String {
        if saving { return "Saving…" }
        if reviewing { return "Starts unchecked" }
        if saveError != nil { return "Save failed" }
        if changed { return draft.issue == nil ? "Saving…" : "Check fields" }
        return saved ? "Saved" : "Draft"
    }

    private var action: String {
        if reviewing { return draft.workout.date == Day.key() ? "Start workout" : "Save plan" }
        if saveError != nil { return "Retry" }
        if changed && draft.issue != nil { return "Review" }
        if draft.done < draft.total && draft.workout.date == Day.key() { return "Save & close" }
        return "Finish"
    }

    private var saveBar: some View {
        HStack(spacing: 12) {
            if !reviewing && draft.total > 0 {
                ZStack {
                    Circle().stroke(Color.iris.opacity(0.2), lineWidth: 4)
                    Circle().trim(from: 0, to: CGFloat(draft.done) / CGFloat(draft.total))
                        .stroke(Color.iris, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: 26, height: 26).accessibilityHidden(true)
                .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: draft.done)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(reviewing ? "\(draft.total) sets" : "\(draft.done)/\(draft.total) done")
                    .font(.subheadline.bold()).monospacedDigit()
                    .contentTransition(.numericText())
                Text(status)
                    .font(.caption).foregroundStyle(Color.muted)
            }
            Spacer()
            Button {
                if reviewing || saveError != nil || draft.issue != nil { persist() }
                else {
                    if draft.done == draft.total && live { RestTimer.shared.stop() }
                    close()
                }
            } label: {
                Text(action)
                    .font(.headline).foregroundStyle(Color.paper)
                    .padding(.horizontal, 18).frame(minWidth: 96, minHeight: 46)
                    .background(Color.iris, in: Capsule())
            }
            .disabled(saving || draft.total == 0)
            .opacity(draft.total == 0 ? 0.55 : 1)
        }
        .padding(.horizontal, 18).padding(.vertical, 10)
        .background(Color.panel).overlay(alignment: .top) { Divider() }
    }

    private func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func close() {
        guard !busy, !saving else { return }
        if !changed { dismiss() }
        else if reviewing || draft.issue != nil || saveError != nil { prompt = .discard }
        else { persist(andClose: true) }
    }

    private func deleteWorkout() {
        debounce?.cancel()
        busy = true
        Task {
            defer { busy = false }
            do {
                try await store.delete(draft.workout.id)
                dismiss()
            } catch { prompt = .problem(error.localizedDescription) }
        }
    }

    private func scheduleSave(immediately: Bool) {
        debounce?.cancel()
        guard !saving, !busy, !reviewing else { return }
        saveError = nil
        guard changed, draft.issue == nil else { return }
        if immediately { persist() }
        else {
            debounce = Task {
                do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
                persist()
            }
        }
    }

    private func persist(andClose: Bool = false) {
        guard !busy, !saving, reviewing || changed else { return }
        if let issue = draft.issue { prompt = .problem(issue); return }
        debounce?.cancel()
        if reviewing || andClose { hideKeyboard(); busy = true }
        saving = true
        saveError = nil
        Task {
            defer { saving = false; busy = false }
            do {
                // One in-flight write. Apply the assigned ID to both snapshots,
                // then drain newer edits without replacing live field contents.
                while reviewing || changed {
                    guard draft.issue == nil else { break }
                    var snapshot = draft
                    let result = try await store.save(snapshot.payload, accepting: suggestion)
                    snapshot.workout.id = result.id
                    draft.workout.id = result.id
                    snapshot.workout.sourcePlanId = nil
                    draft.workout.sourcePlanId = nil
                    baseline = snapshot
                    if reviewing {
                        suggestion = nil
                        if result.date != Day.key() { dismiss() }
                    }
                }
                if andClose && !changed { dismiss() }
            } catch {
                saveError = error.localizedDescription
                prompt = .problem(error.localizedDescription)
            }
        }
    }
}

private func effortChoices(_ row: Binding<DraftSet>) -> some View {
    Picker("How many more reps could you have done?", selection: row.rir) {
        Text("Unrated").tag(nil as Int?)
        ForEach(DraftSet.ratings, id: \.self) { count in
            Text(["0 · No more reps", "1 more rep", "2 more reps", "3 more reps",
                  "4 more reps", "5 or more reps"][count]).tag(Optional(count))
        }
    }.pickerStyle(.inline)
}

private struct LogSetForm: View {
    let exercise: String
    let number: Int
    let target: Int?
    let save: (DraftSet) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var result: DraftSet

    init(exercise: String, number: Int, target: Int? = nil, row: DraftSet, save: @escaping (DraftSet) -> Void) {
        self.exercise = exercise
        self.number = number
        self.target = target
        self.save = save
        _result = State(initialValue: row.logDraft)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Reps completed") {
                        TextField("Reps", text: $result.reps).keyboardType(.numberPad).focused($focused)
                    }
                    LabeledContent("Weight (\(result.unit))") {
                        TextField("0 for bodyweight", text: $result.weight).keyboardType(.decimalPad)
                    }
                    if !result.timed {
                        LabeledContent("Reps in reserve (RIR)") {
                            Menu(result.effortLabel) { effortChoices($result) }
                                .tint(Color.iris)
                                .sensoryFeedback(.selection, trigger: result.rir)
                        }
                    }
                } header: { Text("Set \(number)") } footer: {
                    if let target { Text("Planned · \(target) reps") }
                }
            }
            .multilineTextAlignment(.trailing)
            .navigationTitle(exercise)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save set") { save(result); dismiss() }.disabled(!result.canFinish)
                }
            }
            .onAppear { focused = true }
        }
    }
}

private struct CountdownSheet: View {
    @State var timer: SetCountdown
    let title: String
    let confirm: (inout SetCountdown) -> String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scene
    @State private var error: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Text(title).font(.headline)
                switch timer.phase {
                case .running(let deadline):
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        display("Remaining")
                    }
                    .task(id: deadline) {
                        do { try await ContinuousClock().sleep(until: deadline) }
                        catch { return }
                        timer.refresh(at: .now)
                    }
                    controls("Pause") { timer.pause(at: .now) }
                case .paused:
                    display("Paused")
                    controls("Resume") { timer.resume(at: .now) }
                case .review:
                    Text("Target \(timer.target) sec")
                    HStack {
                        Text("Actual seconds")
                        TextField("Seconds", text: $timer.seconds)
                            .keyboardType(.numberPad).textFieldStyle(.roundedBorder)
                            .monospacedDigit().frame(width: 100)
                            .accessibilityLabel("Actual seconds")
                    }
                    if let error { Text(error).foregroundStyle(.red) }
                    Button {
                        error = confirm(&timer)
                        if error == nil { dismiss() }
                    } label: {
                        Label("Complete set", systemImage: "checkmark").frame(minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!(1...86_400).contains(Int(timer.seconds) ?? 0))
                case .ended:
                    EmptyView()
                }
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.paper)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        timer.cancel()
                        dismiss()
                    }
                }
            }
        }
        .tint(Color.iris)
        .interactiveDismissDisabled()
        .onChange(of: scene) { _, phase in
            if phase == .active { timer.refresh(at: .now) }
        }
    }

    private func display(_ status: String) -> some View {
        VStack {
            Text(status)
            Text("\(timer.remaining(at: .now)) sec").font(.largeTitle.bold()).monospacedDigit()
        }
    }

    private func controls(_ label: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 20) {
            Button(action: action) { Text(label).frame(minWidth: 80, minHeight: 44) }
            Button { timer.stop(at: .now) } label: { Text("Stop").frame(minWidth: 80, minHeight: 44) }
        }
        .buttonStyle(.bordered)
    }
}

private struct AddExerciseButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "plus.circle.fill")
                Text("Add exercise")
            }
            .font(.headline)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Color.iris.opacity(0.12), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .tint(Color.iris)
    }
}

private struct ExerciseBlock: View {
    @Binding var move: DraftMove
    let reviewing: Bool
    let canAdd: Bool
    let previous: [LiftSet]
    let barbell: Bool
    let live: Bool
    let startTimer: (SetCountdown) -> Void
    let canComplete: () -> Bool
    let swap: () -> Void
    let remove: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var editingSet: DraftSet?
    @State private var removing: UUID?
    @State private var needsValues = false

    private var hasCompleted: Bool { move.rows.contains(where: \.completed) }
    private var pending: [DraftSet] { move.rows.filter { !$0.completed } }
    private var step: Double {
        if pending.first?.unit == "kg" { return 2.5 }
        if move.increment > 0 { return move.increment }
        let name = move.name.lowercased()
        if barbell || name.contains("barbell") || name.hasPrefix("bb ") ||
            name.contains("bulgarian split squat") || ["bss", "bench", "bench press", "squat", "deadlift"].contains(name) {
            return 10
        }
        return 5
    }

    private var lastPerformance: String {
        previous.compactMap { row in
            if let seconds = row.durationSeconds {
                let extra = row.weight.map { " × \(loadText($0)) \(row.unit)" } ?? ""
                return "\(seconds) sec" + extra
            }
            guard let weight = row.weight, let reps = row.reps else { return nil }
            return "\(reps) × \(loadText(weight)) \(row.unit)"
        }.joined(separator: "  ·  ")
    }

    @ViewBuilder private var adjustments: some View {
        if let unit = pending.first?.unit, pending.allSatisfy({ $0.validWeight && $0.unit == unit }) {
            HStack(spacing: 10) {
                Text(hasCompleted ? "Remaining" : "All sets")
                    .font(.footnote.weight(.medium)).foregroundStyle(Color.muted)
                Spacer()
                ForEach([-1, 1], id: \.self) { sign in
                    let delta = Double(sign) * step
                    Button("\(sign == -1 ? "−" : "+")\(loadText(step)) \(unit)") { move.adjust(delta) }
                        .font(.subheadline.bold()).buttonStyle(.bordered).buttonBorderShape(.capsule)
                        .frame(minHeight: 44)
                        .disabled(pending.contains { !(0...10000).contains(($0.load ?? 0) + delta) })
                }
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(move.name).font(.headline).foregroundStyle(Color.ink)
                Spacer(minLength: 0)
                if !pending.isEmpty {
                    Button("Swap", action: swap).frame(minHeight: 44)
                        .accessibilityHint("Changes unfinished sets only")
                }
                Menu {
                    Button("Remove exercise", systemImage: "trash", role: .destructive, action: remove)
                } label: {
                    Image(systemName: "ellipsis").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Options for \(move.name)")
            }
            if !move.reason.isEmpty {
                Label(move.reason, systemImage: "sparkles").font(.subheadline).foregroundStyle(Color.iris)
            }
            if !move.timed && !move.repRange.isEmpty {
                Text("Target \(move.repRange)").font(.footnote.bold()).foregroundStyle(Color.iris)
            }
            if let basis = move.basis {
                Text(basis).font(.footnote).foregroundStyle(Color.muted)
            }
            if !previous.isEmpty {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Last time").font(.caption.weight(.semibold)).foregroundStyle(Color.muted)
                        Text(lastPerformance).font(.footnote).monospacedDigit()
                    }
                    Spacer(minLength: 2)
                    if !pending.isEmpty && (!hasCompleted || previous.contains { ($0.durationSeconds != nil) == move.timed }) {
                        Button("Use last") { move.usePrevious(previous) }
                            .font(.footnote.bold()).frame(minHeight: 44)
                            .accessibilityHint("Copies previous targets to corresponding unfinished sets")
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(Color.paper.opacity(0.72), in: RoundedRectangle(cornerRadius: 13))
            }
            if !hasCompleted {
                Picker("Measure sets by", selection: $move.timed) {
                    Text("Reps").tag(false)
                    Text("Time").tag(true)
                }.pickerStyle(.segmented)
            }
            if move.timed {
                Text("Enter seconds. Weight is optional.").font(.footnote).foregroundStyle(Color.muted)
            }
            adjustments
            HStack(spacing: 6) {
                Text("Set").frame(width: 24)
                Text(move.timed ? "Sec" : "Reps").frame(maxWidth: .infinity)
                Text("Weight").frame(maxWidth: .infinity)
                Text("Unit").frame(width: 44)
                if !reviewing { Text("Done").frame(width: 44) }
                Color.clear.frame(width: 44, height: 1)
            }
            .font(.caption.weight(.medium)).foregroundStyle(Color.muted)
            ForEach($move.rows) { $row in
                let index = (move.rows.firstIndex(where: { $0.id == row.id }) ?? 0) + 1
                rowFields($row, index: index)
                if live && !reviewing && row.timed && !row.completed {
                    Button {
                        if let timer = SetCountdown(row, at: .now), canComplete() { startTimer(timer) }
                    } label: {
                        Label("Start timer", systemImage: "timer").frame(minHeight: 44)
                    }
                    .disabled(!row.validCount)
                    .accessibilityLabel("Start timer for set \(index), \(row.reps) seconds")
                }
                if !reviewing && row.completed && !row.timed {
                    Menu {
                        Button("Edit set", systemImage: "pencil") { editingSet = row }
                        Divider()
                        effortChoices($row)
                    } label: {
                        HStack {
                            Image(systemName: "gauge.with.dots.needle.50percent")
                            Text("Reps left in reserve")
                            Spacer()
                            Text(row.effortLabel)
                                .fontWeight(.semibold)
                            Image(systemName: "chevron.up.chevron.down").font(.caption2)
                        }
                        .font(.footnote).padding(.horizontal, 12).frame(minHeight: 44)
                        .foregroundStyle(row.rir == nil ? Color.muted : Color.iris)
                        .background(Color.iris.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
                    }
                    .accessibilityLabel("Set \(index) reps in reserve")
                    .accessibilityValue(row.rir.map(String.init) ?? "Unrated")
                    .sensoryFeedback(.selection, trigger: row.rir)
                }
            }
            HStack {
                Button("Add set", systemImage: "plus") {
                    let next = move.rows.last?.copyTargets() ?? DraftSet()
                    move.rows.append(next)
                }
                .disabled(!canAdd).frame(minHeight: 44)
                Spacer()
                if move.rows.count > 1 && !pending.isEmpty {
                    Menu("Copy to remaining") {
                        Button("Copy first set") { move.applyTargets(move.rows.first) }
                        Button("Copy last set") { move.applyTargets(move.lastEntered) }
                            .disabled(move.lastEntered == nil)
                    }.frame(minHeight: 44)
                }
            }.font(.subheadline.weight(.medium))
                .padding(.top, 6).overlay(alignment: .top) { Divider() }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: 20))
        .sheet(item: $editingSet) { row in
            if let index = move.rows.firstIndex(where: { $0.id == row.id }) {
                LogSetForm(exercise: move.name, number: index + 1, row: row) { result in
                    guard let current = move.rows.firstIndex(of: row) else { return }
                    move.rows[current] = result
                }
            }
        }
        .alert(move.timed ? "Check time and weight" : "Enter reps and weight first", isPresented: $needsValues) {
            Button("OK", role: .cancel) {}
        } message: { Text(move.timed ? "Enter 1–86,400 seconds and an optional weight from 0 to 10,000." : "Use zero weight for bodyweight exercises.") }
        .confirmationDialog("Remove completed set?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), presenting: removing) { id in
            Button("Remove set", role: .destructive) { move.rows.removeAll { $0.id == id } }
        }
    }

    private func rowFields(_ binding: Binding<DraftSet>, index: Int) -> some View {
        let row = binding.wrappedValue
        return HStack(spacing: 6) {
            Text("\(index)").font(.subheadline.bold()).frame(width: 24)
            TextField("—", text: binding.reps)
                .keyboardType(.numberPad).accessibilityLabel(row.timed ? "Set \(index) seconds" : "Set \(index) reps")
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Color.paper, in: RoundedRectangle(cornerRadius: 10))
            TextField("—", text: binding.weight)
                .keyboardType(.decimalPad).accessibilityLabel("Set \(index) weight")
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Color.paper, in: RoundedRectangle(cornerRadius: 10))
            Menu {
                Picker("Unit", selection: binding.unit) {
                    Text("lb").tag("lb")
                    Text("kg").tag("kg")
                }
            } label: {
                Text(row.unit).font(.subheadline.weight(.semibold)).frame(width: 44, height: 44)
                    .background(Color.paper, in: RoundedRectangle(cornerRadius: 10))
            }.accessibilityLabel("Set \(index) unit, \(row.unit)")
            if !reviewing {
                Button {
                    if row.completed {
                        binding.rir.wrappedValue = nil
                        binding.completed.wrappedValue = false
                    }
                    else if row.canFinish {
                        guard canComplete() else { return }
                        binding.completed.wrappedValue = true
                        if live { RestTimer.shared.start() }
                    }
                    else { needsValues = true }
                } label: {
                    Image(systemName: row.completed ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 26, weight: .medium))
                        .foregroundStyle(row.completed ? Color.iris : Color.muted)
                        .frame(width: 44, height: 44)
                        .contentTransition(.symbolEffect(.replace))
                        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: row.completed)
                }
                .accessibilityLabel("Set \(index) done")
                .accessibilityValue(row.completed ? "Yes" : "No")
                .sensoryFeedback(.selection, trigger: row.completed)
            }
            Button(role: .destructive) {
                if move.rows.count == 1 { remove() }
                else if row.completed { removing = row.id }
                else { move.rows.removeAll { $0.id == row.id } }
            } label: {
                Image(systemName: "minus.circle").font(.title3).frame(width: 44, height: 44)
            }
            .accessibilityLabel("Remove set \(index)")
        }
        .multilineTextAlignment(.center).monospacedDigit()
    }
}

private struct ExerciseSearch: View {
    let catalog: [Exercise]
    let replacing: DraftMove?
    let recent: Set<String>
    let choose: (String, String?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private static let popular = ["Bench Press", "Dumbbell Bench Press", "Barbell Incline Bench Press",
                                  "Barbell Full Squat", "Bulgarian Split Squat with Dumbbells", "Leg Press",
                                  "Conventional Deadlift", "Barbell Romanian Deadlift (RDL)", "Kickstand RDL",
                                  "Barbell Shoulder Press", "Seated Cable Row", "Lat Pulldown", "Leg Curl"]
    private var matches: [Exercise] {
        if trimmed.isEmpty {
            let source = catalog.first { $0.id == replacing?.catalogID || $0.name == replacing?.name }
            let muscles = Set(source?.muscles.map(\.id) ?? [])
            let priority = catalog.compactMap { item -> (Exercise, Int)? in
                guard item.id != source?.id else { return nil }
                let familiar = recent.contains(item.name.lowercased())
                let overlap = item.muscles.filter { muscles.contains($0.id) }.count
                let score = (overlap > 0 ? 100 : 0) + (familiar ? 50 : 0) + overlap
                return score == 0 ? nil : (item, score)
            }.sorted { $0.1 > $1.1 }.map(\.0)
            let ids = Set(priority.map(\.id))
            return priority + catalog.filter { !ids.contains($0.id) && $0.id != source?.id }
        }
        let aliases = ["db": "dumbbell", "bb": "barbell", "bss": "bulgarian split squat", "rdl": "romanian deadlift"]
        let terms = trimmed.lowercased().split(separator: " ").flatMap { word in
            (aliases[String(word)] ?? String(word)).split(separator: " ").map(String.init)
        }
        return catalog.compactMap { exercise -> (Exercise, Int)? in
            let name = exercise.name.lowercased()
            let text = name + " " + exercise.muscles.map(\.name).joined(separator: " ").lowercased()
            guard terms.allSatisfy({ text.contains($0) }) else { return nil }
            let score = (terms.allSatisfy({ name.contains($0) }) ? 1000 : 0)
                + (Self.popular.contains(exercise.name) ? 500 : 0) - name.count
            return (exercise, score)
        }.sorted { $0.1 > $1.1 }.map { $0.0 }
    }

    var body: some View {
        NavigationStack {
            List {
                if !trimmed.isEmpty {
                    Button { choose(trimmed, nil) } label: {
                        Label("Use “\(trimmed)” as custom exercise", systemImage: "plus")
                    }
                }
                ForEach(matches, id: \.id) { exercise in
                    Button { choose(exercise.name, exercise.id) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(exercise.name).font(.headline).foregroundStyle(Color.ink)
                            Text(exercise.categories.joined(separator: " · "))
                                .font(.footnote).foregroundStyle(Color.muted)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                }
            }
            .navigationTitle(replacing == nil ? "Choose exercise" : "Swap unfinished sets")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Exercise or muscle")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .tint(Color.iris)
    }
}

struct NextLiftInsight: View {
    let exercise: String
    @EnvironmentObject private var store: KinisiStore
    @State private var next: Recommendation?
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let next, next.exercise.caseInsensitiveCompare(exercise) == .orderedSame {
                Label("Next lift · Suggested", systemImage: "sparkles").font(.caption.bold()).foregroundStyle(Color.iris)
                if let first = next.sets.first, let weight = first.weight,
                   next.sets.allSatisfy({ $0.weight == weight && $0.unit == first.unit }) {
                    let reps = next.sets.compactMap { $0.reps.map(String.init) }.joined(separator: " · ")
                    Text((weight == 0 ? "Bodyweight" : "\(loadText(weight)) \(first.unit)") + "   /   " + reps + " reps")
                        .font(.headline.monospacedDigit())
                }
                Text(next.reason).font(.subheadline).foregroundStyle(Color.muted)
            } else if failed {
                Text("Couldn’t load the next lift.").font(.footnote).foregroundStyle(Color.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: exercise) {
            failed = false
            do {
                let result = try await store.nextLift(exercise)
                if !Task.isCancelled { next = result }
            } catch { if !Task.isCancelled { failed = true } }
        }
    }
}

private struct StartPlanButton: View {
    @EnvironmentObject private var store: KinisiStore
    @State private var confirmSwitch = false
    let date: String
    var useSelectedDate = false
    let start: () -> Void

    var body: some View {
        Button {
            if store.activeWorkout != nil { confirmSwitch = true }
            else { start() }
        } label: {
            Label(useSelectedDate || date == Day.key() ? "Start workout" : "Start today", systemImage: "play.fill")
                .frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(.borderedProminent)
        .confirmationDialog("Switch workouts?", isPresented: $confirmSwitch, titleVisibility: .visible) {
            Button("Start this workout", action: start)
        } message: {
            Text("Your current workout will stay saved on the calendar.")
        }
    }
}

// Reuse the logger's draft and set controls without autosaving a workout or
// exposing completion controls before the athlete starts.
private struct SaveRoutineButton: View {
    let workout: Workout
    @State private var copy: Routine?

    var body: some View {
        Button("Save as routine", systemImage: "bookmark") { copy = Routine(workout) }
            .sheet(item: $copy) { PlanEditor(routine: $0) }
    }
}

struct RoutineLibrary: View {
    @EnvironmentObject private var store: KinisiStore
    @Environment(\.dismiss) private var dismiss
    @State private var editing: Routine?
    @State private var starting = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            List {
                Button("New routine", systemImage: "plus.circle.fill") {
                    editing = Routine(Workout(date: Day.key(), title: ""))
                }
                if store.routines.isEmpty {
                    ContentUnavailableView("No saved routines", systemImage: "dumbbell")
                }
                ForEach(store.routines) { routine in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(routine.title).font(.headline)
                        Text(routine.sets.map(\.exercise).reduce(into: [String]()) {
                            if $0.last != $1 { $0.append($1) }
                        }.joined(separator: " · ")).font(.subheadline).foregroundStyle(Color.muted)
                        HStack {
                            Button("Start today") { start(routine) }
                            Spacer()
                            Button("Schedule") { store.present(.plan(routine.plan(on: Day.key()))) }
                            Spacer()
                            Menu {
                                Button("Edit", systemImage: "pencil") { editing = routine }
                                Button("Duplicate", systemImage: "plus.square.on.square") { editing = routine.duplicate() }
                            } label: {
                                Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
                            }.accessibilityLabel("Manage " + routine.title)
                        }.buttonStyle(.borderless)
                    }
                }
            }
            .navigationTitle("Strength routines")
            .toolbar { Button("Done") { dismiss() } }
            .disabled(starting)
        }
        .tint(Color.iris)
        .interactiveDismissDisabled(starting)
        .sheet(item: $editing) { PlanEditor(routine: $0) }
        .alert("Could not start workout", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") { problem = nil }
        } message: { Text(problem ?? "") }
    }

    private func start(_ routine: Routine) {
        guard !starting else { return }
        starting = true
        Task {
            defer { starting = false }
            do {
                let workout = try await store.save(routine.workoutToday())
                store.present(.workout(workout))
            } catch { problem = error.localizedDescription }
        }
    }
}

struct PlanEditor: View {
    @EnvironmentObject private var store: KinisiStore
    @Environment(\.dismiss) private var dismiss
    @State private var plan: Plan
    @State private var draft: SessionDraft
    @State private var picker: ExerciseSelection?
    @State private var saving = false
    @State private var prompt: EditorPrompt?

    private let copying: Bool
    private let onDraftSaved: (() -> Void)?

    private let routineID: Int64?
    private var isRoutine: Bool { routineID != nil }

    init(routine: Routine) {
        self.init(plan: routine.plan(on: Day.key()), routineID: routine.id)
    }

    init(plan: Plan, copying: Bool = false, routineID: Int64? = nil, onDraftSaved: (() -> Void)? = nil) {
        self.onDraftSaved = onDraftSaved
        self.copying = copying
        self.routineID = routineID
        _plan = State(initialValue: plan)
        let workout = Workout(date: plan.date, title: plan.title)
        _draft = State(initialValue: SessionDraft(workout: workout, moves: DraftMove.make(plan.sets, suggestion: nil)))
    }

    private var strength: Bool { plan.kind == "strength" }
    private var canStart: Bool {
        guard onDraftSaved == nil && !isRoutine && strength && plan.status == "planned" else { return false }
        // Save changes to an existing run, skipped or completed session before starting it.
        return plan.id == 0 || store.plans.contains { $0.id == plan.id && $0.kind == "strength" && $0.status == "planned" }
    }
    private var day: Binding<Date> {
        Binding(get: { Day.formatter.date(from: plan.date) ?? Date() }, set: { plan.date = Day.key($0) })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(isRoutine ? "Routine name" : "Session title", text: $draft.workout.title)
                    if !isRoutine {
                        DatePicker("Date", selection: day, displayedComponents: .date)
                        Picker("Type", selection: $plan.kind) {
                            Text("Run").tag("run")
                            Text("Strength").tag("strength")
                        }.disabled(draft.total > 0)
                        Picker("Status", selection: $plan.status) {
                            ForEach(["planned", "completed", "skipped"], id: \.self) { Text($0.capitalized).tag($0) }
                        }
                    }
                    if !strength {
                        Text("Include distance in the title, e.g. 5 mi run. Planned miles reserve part of your goal until activities sync.")
                            .font(.caption).foregroundStyle(Color.muted)
                    }
                }
                if strength { exercises }
                Section("Notes") { TextField("Optional", text: $plan.notes, axis: .vertical) }
                if plan.id != 0 {
                    if let saved = store.plans.first(where: { $0.id == plan.id && $0.kind == "strength" }) {
                        Button("Copy", systemImage: "doc.on.doc") {
                            store.present(.copy(saved.strengthCopy()))
                        }.tint(Color.iris)
                        .disabled(plan != saved || draft.workout.title != saved.title || draft.payload.sets != saved.sets)
                    }
                }
                if onDraftSaved == nil && !isRoutine && strength && draft.total > 0 {
                    SaveRoutineButton(workout: payload).disabled(draft.issue != nil)
                }
                if (routineID ?? plan.id) != 0 {
                    Button(isRoutine ? "Delete routine" : "Delete plan", role: .destructive) { prompt = .delete }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(isRoutine ? "Strength routine" : copying ? "Review copy" : "Session plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { write() } }
            }
            .safeAreaInset(edge: .bottom) {
                if canStart {
                    StartPlanButton(date: plan.date, useSelectedDate: copying) { write(start: true) }
                        .padding(.horizontal).padding(.vertical, 8).background(.bar)
                }
            }
            .disabled(saving)
        }
        .interactiveDismissDisabled(saving)
        .sheet(item: $picker) { selection in
            let current = draft.moves.first { $0.id == selection.replacing }
            let recent = Set(store.workouts.flatMap(\.sets).filter(\.completed).map { $0.exercise.lowercased() })
            ExerciseSearch(catalog: store.exercises, replacing: current, recent: recent) { name, id in
                draft.choose(name, catalogID: id, replacing: selection.replacing)
                picker = nil
            }
        }
        .alert(item: $prompt) { issue in
            switch issue {
            case .delete:
                return Alert(title: Text(isRoutine ? "Delete this routine?" : "Delete this plan?"), primaryButton: .destructive(Text("Delete")) {
                    write(delete: true)
                }, secondaryButton: .cancel())
            case .remove(let id):
                return Alert(title: Text("Remove exercise?"), primaryButton: .destructive(Text("Remove")) {
                    draft.moves.removeAll { $0.id == id }
                }, secondaryButton: .cancel())
            case .problem(let message): return Alert(title: Text(message))
            default: return Alert(title: Text("Check this plan."))
            }
        }
    }

    private var exercises: some View {
        Section {
            ForEach($draft.moves) { $move in
                let id = move.id
                ExerciseBlock(move: $move, reviewing: true, canAdd: draft.total < 100, previous: [],
                              barbell: store.exercises.first { $0.id == move.catalogID }?.equipment.contains("barbell") == true,
                              live: false, startTimer: { _ in }, canComplete: { false },
                              swap: { picker = ExerciseSelection(replacing: id) },
                              remove: { prompt = .remove(id) })
                    .buttonStyle(.borderless)
                    .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }.onMove { draft.moves.move(fromOffsets: $0, toOffset: $1) }
            AddExerciseButton { picker = ExerciseSelection() }
                .disabled(draft.total >= 100)
                .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 0, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        } header: {
            Text("Exercises · \(draft.total) \(draft.total == 1 ? "set" : "sets")")
        } footer: {
            Text("Leave targets blank to fill them in during the workout.")
        }
    }

    private var payload: Workout {
        var workout = draft.payload
        workout.notes = plan.notes
        return workout
    }

    private func write(start: Bool = false, delete: Bool = false) {
        guard !saving else { return }
        if !delete, isRoutine || draft.total > 0, let issue = draft.issue {
            prompt = .problem(issue)
            return
        }
        var session = plan
        session.title = draft.payload.title
        session.sets = draft.payload.sets
        saving = true
        Task {
            defer { saving = false }
            do {
                if let id = routineID {
                    var routine = Routine(payload)
                    routine.id = id
                    let route = id == 0 ? "routines" : "routines/\(id)"
                    if delete { try await store.write("DELETE", route) }
                    else { try await store.write(id == 0 ? "POST" : "PUT", route, routine) }
                    dismiss()
                    return
                }
                if start {
                    var workout = session.workoutToStart(on: copying ? session.date : Day.key())
                    // For a title-only plan, keep the plan intact until the first exercise saves.
                    if !workout.sets.isEmpty { workout = try await store.save(workout) }
                    store.present(.log(workout))
                    return
                }
                if onDraftSaved != nil && store.plans.contains(where: {
                    $0.date == session.date && $0.title == session.title && $0.status == "planned"
                }) {
                    prompt = .problem("A plan with this name already exists that day. Change the title or date.")
                    return
                }
                let route = session.id == 0 ? "plans" : "plans/\(session.id)"
                if delete { try await store.write("DELETE", route) }
                else { try await store.write(session.id == 0 ? "POST" : "PUT", route, session) }
                onDraftSaved?()
                dismiss()
            } catch { prompt = .problem(error.localizedDescription) }
        }
    }
}

#endif
