import SwiftUI

@main
struct KinisiApp: App {
    @StateObject private var store: KinisiStore

    init() {
        let store = KinisiStore()
        store.registerRefresh()
        _store = StateObject(wrappedValue: store)
    }
    @Environment(\.scenePhase) private var phase
    @AppStorage("appearance") private var appearance = "system"

    @AppStorage("profileSetupComplete") private var complete = false
    @State private var resuming = UserDefaults.standard.bool(forKey: "editorOpen")

    var body: some Scene {
        WindowGroup {
            Group {
                if complete || resuming {
                    RootView()
                        .onAppear { store.updateSchedule() }
                        .onChange(of: phase, initial: true) { _, next in
                            guard next == .active else { return }
                            Task {
                                await store.refresh(force: false)
                                if store.ready && store.activeWorkout == nil { resuming = false }
                            }
                        }
                } else {
                    WelcomeView { complete = true }
                }
            }
                .environmentObject(store)
                .preferredColorScheme(appearance == "system" ? nil : (appearance == "dark" ? .dark : .light))
                .tint(.iris)
                .onChange(of: phase, initial: true) { _, next in
                    RestTimer.shared.setActive(next == .active)
                }
        }
    }
}

struct Wordmark: View {
    var body: some View {
        HStack(spacing: 7) {
            HStack(spacing: 2) {
                ForEach(0..<3) { i in
                    Capsule().fill(Color.iris).frame(width: 4, height: i == 2 ? 14 : 19)
                }
            }
            .rotationEffect(.degrees(24))
            .frame(width: 24, height: 26)
            .accessibilityHidden(true)
            Text("kinisi").font(.system(size: 24, weight: .bold)).tracking(-1).foregroundStyle(Color.ink)
        }
        .fixedSize()
    }
}

private struct RootView: View {
    @EnvironmentObject var store: KinisiStore
    @State private var tab = 0
    @State private var planning = false
    @AppStorage("profileName") private var name = ""
    var body: some View {
        NavigationStack {
            Group {
                if !store.ready {
                    if let error = store.error {
                        ContentUnavailableView {
                            Label("Couldn’t load Kinisi", systemImage: "externaldrive.badge.exclamationmark")
                        } description: {
                            Text(error)
                        } actions: {
                            Button("Retry") { Task { await store.refresh() } }
                        }
                    } else { ProgressView("Opening training log…") }
                } else {
                    TabView(selection: $tab) {
                        Dashboard().tabItem { Label("Training", systemImage:"calendar") }.tag(0)
                        TrainingProgressView().tabItem { Label("Progress", systemImage:"chart.xyaxis.line") }.tag(1)
                    }
                    .sensoryFeedback(.selection, trigger: tab)
                }
            }
            .background(Color.paper)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color.paper, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                if #available(iOS 26.0, *) {
                    ToolbarItem(placement: .topBarLeading) { Wordmark() }
                        .sharedBackgroundVisibility(.hidden)
                } else {
                    ToolbarItem(placement: .topBarLeading) { Wordmark() }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if store.syncing { ProgressView().controlSize(.small) }
                    Button { store.present(.settings) } label: {
                        if let initial = name.trimmingCharacters(in: .whitespacesAndNewlines).first {
                            Text(String(initial).uppercased()).font(.headline)
                                .frame(width: 32, height: 32).background(Color.iris.opacity(0.14), in: Circle())
                        } else {
                            Image(systemName: "person.crop.circle")
                        }
                    }.accessibilityLabel("Profile and settings")
                    Menu {
                        if let active = store.activeWorkout {
                            Button("Resume " + active.title, systemImage: "play.fill") { store.present(.workout(active)) }
                        }
                        Button("Log workout", systemImage:"dumbbell") { store.present(.workout(Workout(date:Day.key(),title:""))) }
                        Button("Plan with OpenAI", systemImage: "text.bubble") { planning = true }
                        Button("Strength routines", systemImage: "list.bullet.rectangle") { store.present(.routines) }
                        Button("Plan session", systemImage:"calendar.badge.plus") { store.present(.plan(Plan(date:Day.key(),title:""))) }
                    } label: {
                        Image(systemName:"plus.circle.fill").font(.title2).foregroundStyle(Color.ink)
                    }.disabled(!store.ready).accessibilityLabel("Add")
                }
            }
            .sheet(isPresented: $planning) { PlannerSetup() }
            .sheet(item: $store.sheet) { item in
                switch item {
                case .workout(let w):
                    if w.id > 0 && w.date < Day.key() {
                        SessionRecap(workoutID: w.id)
                    } else { WorkoutEditor(workout: w) }
                case .suggestion(let s): WorkoutEditor(workout:Workout(date:s.date,title:s.title),suggestion:s)
                case .routines: RoutineLibrary()
                case .settings: SettingsView()
                case .activity(let a):
                    if a.localDay < Day.key() {
                        SessionRecap(activityID: a.activityId)
                    } else { LogForm(activity: a) }
                case .copy(let p): PlanEditor(plan: p, copying: true)
                case .log(let w): WorkoutEditor(workout: w)
                case .plan(let p): PlanEditor(plan: p)
                }
            }
            .safeAreaInset(edge:.top) {
                if store.ready, let error = store.error {
                    Button(error + " · Retry") { Task { await store.reload() } }.font(.caption)
                }
            }
        }
    }
}

private struct LogForm: View {
    @EnvironmentObject var store: KinisiStore
    @Environment(\.dismiss) private var dismiss
    @State var activity: Activity?
    @State private var saving = false
    @State private var error = ""

    var body: some View {
        NavigationStack {
            Form {
                if let binding = Binding($activity), let a = activity {
                    Section(a.activityName) {
                        Text(a.startTimeLocal)
                        if let d = a.duration { LabeledContent("Duration",value:Duration.seconds(d).formatted(.time(pattern:.hourMinuteSecond))) }
                        if let d = a.distance, d > 0 {
                            LabeledContent("Miles",value:(d/1609.344).formatted(.number.precision(.fractionLength(2))))
                            if let t = a.duration, a.activityType.typeKey.contains("run") {
                                LabeledContent("Pace per mile",value:Duration.seconds(t*1609.344/d).formatted(.time(pattern:.minuteSecond)))
                            }
                        }
                        if let hr = a.averageHR { LabeledContent("Average heart rate",value:"\(Int(hr)) bpm") }
                        if let hr = a.maxHR { LabeledContent("Peak heart rate",value:"\(Int(hr)) bpm") }
                        if let h = a.elevationGain { LabeledContent("Elevation gain",value:"\(Int(h*3.28084)) ft") }
                    }
                    if a.supportsRunRoute {
                        Section { RunRoute(activityID: a.id).id(a.id) }
                    }
                    if let estimate = WeeklyPlan.runEstimate(for: a, history: store.activities) {
                        Section("Run estimate") {
                            Label(estimate.label, systemImage: "figure.run").foregroundStyle(Color.gold)
                            Text(estimate.reason).font(.subheadline).foregroundStyle(Color.muted)
                        }
                    }
                    Section("Notes") { TextField("Add context",text:binding.notes,axis:.vertical) }
                }
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("Imported activity")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) { Button("Save") { write() } }
            }.disabled(saving)
        }.interactiveDismissDisabled(saving)
    }

    private func write() {
        guard !saving, let a = activity else { return }
        saving = true
        Task {
            defer { saving = false }
            do {
                try await store.write("PUT","activities/\(a.id)/notes",["notes":a.notes])
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}

private struct SessionRecap: View {
    private enum Entry: Hashable {
        case lift(Int64), imported(Int64)
    }
    @State private var selected: Entry

    init(workoutID: Int64) { _selected = State(initialValue: .lift(workoutID)) }
    init(activityID: Int64) { _selected = State(initialValue: .imported(activityID)) }

    private var workoutID: Int64? {
        if case .lift(let id) = selected { return id }
        return nil
    }
    private var activityID: Int64? {
        if case .imported(let id) = selected { return id }
        return nil
    }

    private var history: [Entry] {
        let today = Day.key()
        let lifts = store.workouts.filter { $0.date < today }
        let linked = Set(lifts.compactMap(\.garminActivityId))
        var items = lifts.map { ($0.date, Entry.lift($0.id)) }
        for a in store.activities where a.localDay < today && (!a.linked(to: linked) || selected == .imported(a.id)) {
            items.append((a.startTimeLocal, .imported(a.id)))
        }
        return items.sorted { $0.0 < $1.0 }.map { $0.1 }
    }

    @ViewBuilder private var browser: some View {
        let entries = history
        if entries.count > 1, let i = entries.firstIndex(of: selected) {
            HStack {
                Button { selected = entries[i - 1] } label: {
                    Label("Older", systemImage: "arrow.left").frame(minHeight: 44)
                }.disabled(i == 0).opacity(i == 0 ? 0.35 : 1)
                Spacer()
                Text("\(i + 1) / \(entries.count)").font(.system(.caption, design: .monospaced))
                    .foregroundStyle(Color.muted)
                Spacer()
                Button { selected = entries[i + 1] } label: {
                    HStack { Text("Newer"); Image(systemName: "arrow.right") }.frame(minHeight: 44)
                }.disabled(i + 1 == entries.count).opacity(i + 1 == entries.count ? 0.35 : 1)
            }.font(.subheadline.bold()).padding(.horizontal, 20).padding(.vertical, 4)
                .background(Color.paper).overlay(alignment: .top) { Divider() }
        }
    }
    @EnvironmentObject private var store: KinisiStore
    @Environment(\.dismiss) private var dismiss
    @State private var editing = false

    private var workout: Workout? {
        guard let workoutID else { return nil }
        return store.workouts.first { $0.id == workoutID }
    }

    private var activity: Activity? {
        guard let id = activityID ?? workout?.garminActivityId else { return nil }
        return store.imports.all.first { $0.activityId == id }
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value).font(.title2.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.65)
            Text(label).font(.caption).foregroundStyle(Color.muted)
        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }

    private func heading(_ title: String, day: String, running: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(Day.formatter.date(from: day)?.formatted(.dateTime.weekday(.wide).month().day().year()) ?? day,
                  systemImage: running ? "figure.run" : "dumbbell.fill")
                .font(.subheadline.weight(.semibold)).foregroundStyle(running ? Color.gold : Color.iris)
            Text(title).font(.system(.largeTitle, design: .serif, weight: .bold)).italic().tracking(-1)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func strength(_ lift: Workout) -> some View {
        let done = lift.sets.filter(\.completed)
        let groups = Dictionary(grouping: lift.sets, by: \.exercise)
        let names = lift.sets.map(\.exercise).reduce(into: [String]()) { names, name in
            if !names.contains(name) { names.append(name) }
        }
        return VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 16) {
                let reps = done.compactMap(\.reps)
                let seconds = done.compactMap(\.durationSeconds)
                if !reps.isEmpty { SetChart(label: "Reps per set", values: reps) }
                if !seconds.isEmpty { SetChart(label: "Seconds per set", values: seconds) }
                HStack {
                    if !reps.isEmpty {
                        metric("Lb lifted", Int(done.reduce(0) { $0 + $1.volumePounds }.rounded()).formatted())
                        metric("Reps", reps.reduce(0, +).formatted())
                    }
                    if !seconds.isEmpty {
                        metric("Timed", Duration.seconds(seconds.reduce(0, +)).formatted(.time(pattern: .minuteSecond)))
                    }
                    metric("Sets done", done.count == lift.sets.count ? "\(done.count)" : "\(done.count)/\(lift.sets.count)")
                }
            }.padding(18).background(Color.sessionGlow, in: RoundedRectangle(cornerRadius: 24))
            if let notes = lift.notes, !notes.isEmpty { Text(notes) }
            if let linked = activity { garmin(linked) }
            if !names.isEmpty {
                Text("Exercises").font(.title3.bold())
                VStack(spacing: 0) {
                    ForEach(names, id: \.self) { name in
                        if name != names.first { Divider() }
                        RecapExercise(name: name, sets: groups[name] ?? [])
                    }
                }.padding(.horizontal, 16).background(Color.panel, in: RoundedRectangle(cornerRadius: 20))
            }
            if !done.isEmpty { progressAnatomy([lift], exercises: store.exercises) }
        }
    }

    private func garmin(_ a: Activity) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if a.supportsRunRoute { RunRoute(activityID: a.id).id(a.id) }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 3), alignment: .leading, spacing: 14) {
                if let seconds = a.duration, seconds > 0 {
                    metric("Time", Duration.seconds(seconds).formatted(.time(pattern: .hourMinuteSecond)))
                }
                if a.miles > 0 {
                    metric("Miles", a.miles.formatted(.number.precision(.fractionLength(2))))
                    if a.running, let seconds = a.duration, seconds > 0 {
                        metric("Pace / mi", Duration.seconds(seconds / a.miles).formatted(.time(pattern: .minuteSecond)))
                    }
                }
                if let hr = a.averageHR { metric("Avg bpm", String(Int(hr.rounded()))) }
                if let peak = a.maxHR { metric("Peak bpm", String(Int(peak.rounded()))) }
                if let gain = a.elevationGain, gain > 0 { metric("Gain (ft)", Int((gain * 3.28084).rounded()).formatted()) }
            }.padding(16).background(Color.sessionGlow, in: RoundedRectangle(cornerRadius: 22))
            if let estimate = WeeklyPlan.runEstimate(for: a, history: store.activities) {
                DisclosureGroup(estimate.label) {
                    Text(estimate.reason).font(.subheadline).foregroundStyle(Color.muted)
                }
            }
            if !a.notes.isEmpty { Text(a.notes).font(.body) }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let lift = workout {
                        heading(lift.title, day: lift.date, running: false)
                        strength(lift)
                    } else if let a = activity {
                        heading(a.activityName, day: a.localDay, running: a.running)
                        garmin(a)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
            }
            .id(selected)
            .safeAreaInset(edge: .bottom, spacing: 0) { browser }
            .sensoryFeedback(.selection, trigger: selected)
            .foregroundStyle(Color.ink).background(Color.paper)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItemGroup(placement: .primaryAction) {
                    if let workout {
                        Button("Repeat") { store.present(.copy(workout.repeatPlan())) }
                            .tint(Color.iris)
                    }
                    Button("Edit") { editing = true }
                }
            }
        }
        .sheet(isPresented: $editing, onDismiss: {
            if workoutID != nil && workout == nil { dismiss() }
        }) {
            if let lift = workout { WorkoutEditor(workout: lift) }
            else if let a = activity { LogForm(activity: a) }
        }
    }
}

private struct SetChart: View {
    let label: String
    let values: [Int]

    var body: some View {
        let peak = max(1, values.max() ?? 0)
        HStack {
            Text(label.uppercased()).font(.caption2.bold()).tracking(1.6)
            Spacer()
            Text("Peak  \(peak)").font(.caption.monospacedDigit())
        }.foregroundStyle(Color.iris)
        HStack(alignment: .bottom, spacing: min(3, 100 / CGFloat(values.count))) {
            ForEach(values.indices, id: \.self) { i in
                let ratio = CGFloat(values[i]) / CGFloat(peak)
                Capsule().fill(Color.iris.opacity(0.35 + 0.65 * ratio))
                    .frame(maxWidth: 24).frame(height: max(3, 70 * ratio))
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityValue(values.map(String.init).joined(separator: ", "))
    }
}

private struct RecapExercise: View {
    let name: String
    let sets: [LiftSet]

    private func load(_ set: LiftSet) -> String {
        guard let weight = set.weight else { return "—" }
        if weight == 0 { return "Bodyweight" }
        return weight.formatted() + " " + set.unit + (set.perHand ? " each" : "")
    }

    private var summary: String {
        let done = sets.filter(\.completed)
        guard let first = done.first else { return "No completed sets" }
        let reps = done.compactMap(\.reps)
        let seconds = done.compactMap(\.durationSeconds)
        if !seconds.isEmpty {
            let time = "\(seconds.reduce(0, +)) sec"
            if !reps.isEmpty { return "\(reps.reduce(0, +)) reps   /   " + time }
            if Set(seconds).count == 1 { return "\(seconds.count) × \(seconds[0]) sec" }
            return "\(seconds.count) sets   /   " + time
        }
        if done.allSatisfy({ $0.weight == first.weight && $0.unit == first.unit }) {
            let counts = Set(reps).count == 1 ? "\(done.count) × \(first.reps ?? 0)" : reps.map(String.init).joined(separator: " · ")
            return counts + " reps   /   " + load(first)
        }
        return "\(done.count) sets   /   \(reps.reduce(0, +)) reps"
    }

    var body: some View {
        DisclosureGroup {
            ForEach(sets.indices, id: \.self) { i in
                let set = sets[i]
                HStack {
                    Text("Set \(i + 1)").foregroundStyle(Color.muted)
                    Spacer()
                    if set.completed {
                        if let seconds = set.durationSeconds {
                            Text("\(seconds) sec" + ((set.weight ?? 0) > 0 ? " · " + load(set) : ""))
                        } else {
                            Text("\(set.reps ?? 0) × " + load(set))
                        }
                        if let rir = set.rir { Text("\(rir == 5 ? "5+" : String(rir)) RIR").foregroundStyle(Color.iris) }
                    } else { Text("Not completed").foregroundStyle(Color.muted) }
                }.font(.footnote.monospacedDigit()).padding(.vertical, 4)
            }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(name).font(.headline)
                Text(summary).font(.subheadline.monospacedDigit()).foregroundStyle(Color.muted)
            }.padding(.vertical, 12)
        }
    }
}

private struct PlannerSetup: View {
    @EnvironmentObject private var store: KinisiStore
    @Environment(\.dismiss) private var dismiss
    @State private var origin = ""
    @State private var token = ""
    @State private var review: ProposalReview?

    var body: some View {
        if let review {
            ProposalView(review: review)
                .interactiveDismissDisabled(review.phase == .saving)
        } else {
            NavigationStack {
                Form {
                    Section("Personal Kinisi server") {
                        TextField("https://coach.example.com", text: $origin)
                            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        SecureField("Kinisi access token", text: $token)
                        Text("Use a trusted HTTPS server and its Kinisi token. Never enter an OpenAI key. These settings last only for this sheet.")
                    }
                    Button("Continue") {
                        review = store.proposalReview(origin: origin, token: token) { dismiss() }
                    }
                    .disabled(origin.isBlank || token.isBlank)
                }
                .navigationTitle("Workout planning")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                }
            }
        }
    }
}
