import SwiftUI

// Keep partial keyboard input intact until the user saves (including a trailing decimal).
private struct DraftSet: Identifiable, Equatable {
    let id = UUID()
    var reps = ""
    var weight = ""
    var unit = "lb"
    var completed = false

    var load: Double? { Double(weight.replacingOccurrences(of: ",", with: ".")) }
    var count: Int? { Int(reps) }
    var validReps: Bool { count.map { (1...1000).contains($0) } ?? false }
    var validWeight: Bool { load.map { (0...10000).contains($0) } ?? false }
    var canFinish: Bool { validReps && validWeight }
    var valid: Bool {
        (reps.isEmpty || validReps) && (weight.isEmpty || validWeight) && (!completed || canFinish)
    }

    func copyTargets() -> DraftSet { DraftSet(reps: reps, weight: weight, unit: unit) }
}

private struct DraftMove: Identifiable, Equatable {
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

    // Copy only on explicit request. Never overwrite completed work.
    mutating func applyFirst() {
        guard let first = rows.first else { return }
        for index in rows.indices.dropFirst() where !rows[index].completed {
            if !first.reps.isEmpty { rows[index].reps = first.reps }
            if !first.weight.isEmpty { rows[index].weight = first.weight }
            rows[index].unit = first.unit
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
        self.init(reps: set.reps.map { String($0) } ?? "",
                  weight: set.weight.map(loadText) ?? "",
                  unit: set.unit, completed: set.completed)
    }
}

private extension DraftMove {
    static func make(_ sets: [LiftSet], suggestion: Suggestion?) -> [DraftMove] {
        var moves: [DraftMove] = []
        for set in sets {
            if let last = moves.last, last.name == set.exercise, last.catalogID == set.exerciseId {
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
            LiftSet(exercise: name, exerciseId: catalogID, reps: $0.count, weight: $0.load,
                    unit: $0.unit, completed: $0.completed)
        }
    }
}

private struct SessionDraft: Equatable {
    var workout: Workout
    var moves: [DraftMove]

    var payload: Workout {
        var result = workout
        result.title = result.title.trimmingCharacters(in: .whitespacesAndNewlines)
        result.sets = moves.flatMap(\.sets)
        return result
    }
    var total: Int { moves.reduce(0) { $0 + $1.rows.count } }
    var done: Int { moves.reduce(0) { $0 + $1.rows.filter(\.completed).count } }
}

private enum EditorPrompt: Identifiable {
    case discard, delete, remove(UUID), problem(String)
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
    @State private var didSave = false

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
        store.activities.filter {
            $0.activityId == draft.workout.garminActivityId ||
            ($0.startTimeLocal.hasPrefix(draft.workout.date) &&
             ["strength_training", "fitness_equipment"].contains($0.activityType.typeKey.lowercased()))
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
                    ForEach($draft.moves) { $move in
                        let id = move.id
                        ExerciseBlock(move: $move, reviewing: reviewing,
                                      canAdd: draft.total < 100,
                                      swap: { picker = ExerciseSelection(replacing: id) },
                                      remove: { prompt = .remove(id) })
                    }
                    Button { picker = ExerciseSelection() } label: {
                        Label("Add exercise", systemImage: "plus.circle.fill")
                            .font(.headline).frame(maxWidth: .infinity, minHeight: 48)
                            .background(Color.iris.opacity(0.12), in: RoundedRectangle(cornerRadius: 15))
                    }
                    .disabled(draft.total >= 100)
                    Text(draft.total >= 100 ? "100-set limit reached." : "For bodyweight movements enter 0. Targets can stay blank until you train.")
                        .font(.footnote).foregroundStyle(Color.muted)
                    if saved {
                        Button("Delete workout", role: .destructive) { prompt = .delete }
                            .frame(maxWidth: .infinity, minHeight: 48)
                    }
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color.paper)
            .navigationTitle(reviewing ? "Review" : saved ? "Workout" : "New workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        if changed { prompt = .discard } else { dismiss() }
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { hideKeyboard() }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { saveBar }
            .disabled(busy)
        }
        .tint(Color.iris)
        .interactiveDismissDisabled(changed || busy)
        .sheet(item: $picker) { selection in
            ExerciseSearch(catalog: store.exercises) { name, catalogID in
                if let id = selection.replacing, let i = draft.moves.firstIndex(where: { $0.id == id }) {
                    let count = draft.moves[i].rows.count
                    draft.moves[i] = DraftMove(name: name, catalogID: catalogID,
                                               rows: (0..<count).map { _ in DraftSet() })
                } else {
                    let count = min(3, 100 - draft.total)
                    draft.moves.append(DraftMove(name: name, catalogID: catalogID,
                                                 rows: (0..<count).map { _ in DraftSet() }))
                }
                picker = nil
            }
        }
        .alert(item: $prompt) { item in
            switch item {
            case .discard:
                return Alert(title: Text("Discard changes?"),
                             primaryButton: .destructive(Text("Discard")) { dismiss() },
                             secondaryButton: .cancel())
            case .delete:
                return Alert(title: Text("Delete this workout and all its sets?"),
                             primaryButton: .destructive(Text("Delete")) { persist(deleting: true) },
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
            if !matches.isEmpty || draft.workout.garminActivityId != nil {
                Picker("Garmin", selection: $draft.workout.garminActivityId) {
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
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(reviewing ? "\(draft.total) sets" : "\(draft.done)/\(draft.total) done")
                    .font(.subheadline.bold()).monospacedDigit()
                Text(reviewing ? "Starts unchecked" : changed ? "Unsaved" : saved ? "Saved" : "Draft")
                    .font(.caption).foregroundStyle(Color.muted)
            }
            Spacer()
            Button { persist(deleting: false) } label: {
                Text(busy ? "Working…" : reviewing ? "Accept workout" : "Save")
                    .font(.headline).foregroundStyle(Color.paper)
                    .padding(.horizontal, 18).frame(minWidth: 96, minHeight: 46)
                    .background(Color.iris, in: Capsule())
            }
            .disabled((!changed && !reviewing) || draft.total == 0)
            .opacity((!changed && !reviewing) || draft.total == 0 ? 0.55 : 1)
        }
        .padding(.horizontal, 18).padding(.vertical, 10)
        .background(Color.panel).overlay(alignment: .top) { Divider() }
        .sensoryFeedback(.success, trigger: didSave)
    }

    private func hideKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func persist(deleting: Bool) {
        guard !busy else { return }
        hideKeyboard()
        let payload = draft.payload
        if !deleting {
            guard !payload.title.isEmpty else { prompt = .problem("Give this workout a name."); return }
            for move in draft.moves {
                if let index = move.rows.firstIndex(where: { !$0.valid }) {
                    prompt = .problem("\(move.name), set \(index + 1). Enter 1–1000 reps and a weight from 0 to 10,000. Only unfinished sets can have blank values.")
                    return
                }
            }
        }
        busy = true
        Task {
            defer { busy = false }
            do {
                if deleting {
                    try await store.delete(payload.id)
                    dismiss()
                } else {
                    let result = try await store.save(payload)
                    if reviewing { dismiss(); return }
                    draft.workout = result
                    baseline = draft
                    didSave.toggle()
                }
            } catch { prompt = .problem(error.localizedDescription) }
        }
    }
}

private struct ExerciseBlock: View {
    @Binding var move: DraftMove
    let reviewing: Bool
    let canAdd: Bool
    let swap: () -> Void
    let remove: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var removing: UUID?
    @State private var needsValues = false

    private var hasCompleted: Bool { move.rows.contains(where: \.completed) }
    private var uniformLoad: Double? {
        guard let first = move.rows.first, move.increment > 0,
              move.rows.allSatisfy({ $0.load == first.load && $0.unit == "lb" }) else { return nil }
        return first.load
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(move.name).font(.headline).foregroundStyle(Color.ink)
                Spacer(minLength: 0)
                if reviewing { Button("Swap", action: swap).frame(minHeight: 44) }
                Menu {
                    if !reviewing {
                        Button("Swap exercise", systemImage: "arrow.triangle.2.circlepath", action: swap)
                            .disabled(hasCompleted)
                    }
                    Button("Remove exercise", systemImage: "trash", role: .destructive, action: remove)
                } label: {
                    Image(systemName: "ellipsis").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Options for \(move.name)")
            }
            if !move.reason.isEmpty {
                Text(move.reason).font(.subheadline).foregroundStyle(Color.muted)
            }
            if !move.repRange.isEmpty {
                Text("Target \(move.repRange)").font(.footnote.bold()).foregroundStyle(Color.iris)
            }
            if let basis = move.basis {
                Text(basis).font(.footnote).foregroundStyle(Color.muted)
            }
            if reviewing, let weight = uniformLoad {
                HStack(spacing: 12) {
                    ForEach([-1, 1], id: \.self) { sign in
                        let next = weight + Double(sign) * move.increment
                        Button("\(sign == -1 ? "−" : "+")\(loadText(move.increment)) lb") {
                            for i in move.rows.indices { move.rows[i].weight = loadText(next) }
                        }
                        .buttonStyle(.bordered).disabled(next < 0 || next > 10000)
                    }
                }
            }
            HStack(spacing: 6) {
                Text("Set").frame(width: 34)
                Text("Reps").frame(maxWidth: .infinity)
                Text("Weight").frame(maxWidth: .infinity)
                Text("Unit").frame(width: 44)
                if !reviewing { Text("Done").frame(width: 44) }
            }
            .font(.caption.weight(.medium)).foregroundStyle(Color.muted)
            ForEach($move.rows) { $row in
                let index = (move.rows.firstIndex(where: { $0.id == row.id }) ?? 0) + 1
                rowFields($row, index: index)
            }
            HStack {
                Button("Add set", systemImage: "plus") {
                    let next = move.rows.last?.copyTargets() ?? DraftSet()
                    move.rows.append(next)
                }
                .disabled(!canAdd).frame(minHeight: 44)
                Spacer()
                if move.rows.count > 1 {
                    Button("Copy first set") { move.applyFirst() }
                        .frame(minHeight: 44)
                        .accessibilityHint("Applies targets to unfinished sets only")
                }
            }.font(.subheadline.weight(.medium))
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(Color.panel, in: RoundedRectangle(cornerRadius: 20))
        .alert("Enter reps and weight first", isPresented: $needsValues) {
            Button("OK", role: .cancel) {}
        } message: { Text("Use zero weight for bodyweight exercises.") }
        .confirmationDialog("Remove completed set?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), presenting: removing) { id in
            Button("Remove set", role: .destructive) { move.rows.removeAll { $0.id == id } }
        }
    }

    private func rowFields(_ binding: Binding<DraftSet>, index: Int) -> some View {
        let row = binding.wrappedValue
        return HStack(spacing: 6) {
            Menu {
                Button("Remove set", systemImage: "trash", role: .destructive) {
                    if row.completed { removing = row.id }
                    else { move.rows.removeAll { $0.id == row.id } }
                }.disabled(move.rows.count == 1)
            } label: {
                HStack(spacing: 2) {
                    Text("\(index)").font(.subheadline.bold())
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                }.frame(width: 34, height: 44)
            }
            .accessibilityLabel("Set \(index) options")
            TextField("—", text: binding.reps)
                .keyboardType(.numberPad).accessibilityLabel("Set \(index) reps")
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
                    if row.completed || row.canFinish { binding.completed.wrappedValue.toggle() }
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
        }
        .multilineTextAlignment(.center).monospacedDigit()
    }
}

private struct ExerciseSearch: View {
    let catalog: [Exercise]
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
            let common = Self.popular.compactMap { name in catalog.first(where: { $0.name == name }) }
            let ids = Set(common.map(\.id))
            return common + catalog.filter { !ids.contains($0.id) }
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
            .navigationTitle("Choose exercise")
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
