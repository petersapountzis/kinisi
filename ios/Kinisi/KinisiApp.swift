import SwiftUI

@main
struct KinisiApp: App {
    @StateObject private var store = KinisiStore()
    @Environment(\.scenePhase) private var phase
    @AppStorage("appearance") private var appearance = "system"

    @AppStorage("profileSetupComplete") private var complete = false
    @State private var resuming = UserDefaults.standard.bool(forKey: "editorOpen")

    var body: some Scene {
        WindowGroup {
            Group {
                if complete || resuming {
                    RootView()
                        .task {
                            await store.refresh(force: false)
                            if store.ready && store.activeWorkout == nil { resuming = false }
                        }
                } else {
                    WelcomeView { complete = true }
                }
            }
                .environmentObject(store)
                .preferredColorScheme(appearance == "system" ? nil : (appearance == "dark" ? .dark : .light))
                .tint(.iris)
                .onChange(of: phase) { _, next in
                    if next == .active && store.ready { Task { await store.refresh(force: false) } }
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
                        Button("Plan session", systemImage:"calendar.badge.plus") { store.present(.plan(Plan(date:Day.key(),title:""))) }
                    } label: {
                        Image(systemName:"plus.circle.fill").font(.title2).foregroundStyle(Color.ink)
                    }.disabled(!store.ready).accessibilityLabel("Add")
                }
            }
            .sheet(item: $store.sheet) { item in
                switch item {
                case .workout(let w): WorkoutEditor(workout:w)
                case .suggestion(let s): WorkoutEditor(workout:Workout(date:s.date,title:s.title),suggestion:s)
                case .settings: SettingsView()
                case .activity(let a): LogForm(activity:a)
                case .plan(let p): LogForm(plan:p)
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
    @State var plan: Plan?
    @State var activity: Activity?
    @State private var saving = false
    @State private var confirm = false
    @State private var error = ""

    var id: Int64 { plan?.id ?? 0 }
    var body: some View {
        NavigationStack {
            Form {
                if let plan = Binding($plan) {
                    TextField("Session title",text:plan.title)
                    if plan.wrappedValue.kind == "run" {
                        Text("Include distance in the title, e.g. 5 mi run. Planned miles reserve part of your goal until Garmin syncs.")
                            .font(.caption).foregroundStyle(Color.muted)
                    }
                    dayPicker(plan.date)
                    Picker("Type",selection:plan.kind) {
                        Text("Run").tag("run")
                        Text("Strength").tag("strength")
                    }
                    Picker("Status",selection:plan.status) {
                        ForEach(["planned","completed","skipped"],id:\.self) { Text($0.capitalized).tag($0) }
                    }
                    Section("Notes") { TextField("Optional",text:plan.notes,axis:.vertical) }
                }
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
                    if let estimate = WeeklyPlan.runEstimate(for: a, history: store.activities) {
                        Section("Run estimate") {
                            Label(estimate.label, systemImage: "figure.run").foregroundStyle(Color.gold)
                            Text(estimate.reason).font(.subheadline).foregroundStyle(Color.muted)
                        }
                    }
                    Section("Notes") { TextField("Add context",text:binding.notes,axis:.vertical) }
                }
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
                if id != 0 { Button("Delete",role:.destructive) { confirm = true } }
            }
            .navigationTitle(plan != nil ? "Session plan" : "Garmin activity")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement:.confirmationAction) { Button("Save") { write(false) } }
            }.disabled(saving)
            .confirmationDialog("Delete this entry?",isPresented:$confirm) {
                Button("Delete",role:.destructive) { write(true) }
            }
        }.interactiveDismissDisabled(saving)
    }
    private func dayPicker(_ field: Binding<String>) -> some View {
        DatePicker("Date",selection:Binding(get:{ Day.formatter.date(from: field.wrappedValue) ?? Date() },set:{ field.wrappedValue = Day.key($0) }),displayedComponents:.date)
    }
    private func write(_ deleting: Bool) {
        guard !saving else { return }
        saving = true
        Task {
            defer { saving = false }
            do {
                let route = "plans" + (id == 0 ? "" : "/\(id)")
                if deleting { try await store.write("DELETE",route) }
                else if let a = activity { try await store.write("PUT","activities/\(a.id)/notes",["notes":a.notes]) }
                else if let plan { try await store.write(id == 0 ? "POST" : "PUT",route,plan) }
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}
