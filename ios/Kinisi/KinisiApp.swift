import SwiftUI

@main
struct KinisiApp: App {
    @StateObject private var store = KinisiStore()
    @Environment(\.scenePhase) private var phase
    @AppStorage("appearance") private var appearance = "system"

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .preferredColorScheme(appearance == "system" ? nil : (appearance == "dark" ? .dark : .light))
                .tint(.iris)
                .task { await store.refresh(force: false) }
                .onChange(of: phase) { _, next in
                    if next == .active && store.ready { Task { await store.refresh(force: false) } }
                }
        }
    }
}

private struct RootView: View {
    @EnvironmentObject var store: KinisiStore
    @State private var tab = 0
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
                        Dashboard(mode: .week).tabItem { Label("Week", systemImage:"chart.bar.fill") }.tag(0)
                        Dashboard(mode: .month).tabItem { Label("Month", systemImage:"calendar") }.tag(1)
                        Dashboard(mode: .forecast).tabItem { Label("Forecast", systemImage:"calendar.badge.clock") }.tag(2)
                        FoodLog().tabItem { Label("Food", systemImage:"fork.knife") }.tag(3)
                    }
                }
            }
            .background(Color.paper)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color.paper, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    HStack(spacing: 8) {
                        HStack(spacing: 2) {
                            ForEach(0..<3) { i in
                                Capsule().fill(Color.iris).frame(width: 4,height: i == 2 ? 14 : 19)
                            }
                        }.rotationEffect(.degrees(24)).accessibilityHidden(true)
                        Text("kinisi").font(.system(size: 24,weight:.bold)).tracking(-1).foregroundStyle(Color.ink)
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if store.syncing { ProgressView().controlSize(.small) }
                    Button { store.present(.settings) } label: { Image(systemName:"gearshape") }.accessibilityLabel("Settings")
                    Menu {
                        Button("Log workout", systemImage:"dumbbell") { store.present(.workout(Workout(date:Day.key(),title:""))) }
                        Button("Plan session", systemImage:"calendar.badge.plus") { store.present(.plan(Plan(date:Day.key(),title:""))) }
                        Button("Add food", systemImage:"fork.knife") { store.present(.food(Food(date:Day.key(),description:""))) }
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
                case .food(let f): LogForm(food:f)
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

struct FoodLog: View {
    @EnvironmentObject var store: KinisiStore
    @State private var date = Date()
    var body: some View {
        let entries = store.food.filter { $0.date == Day.key(date) }
        List {
            DatePicker("Day",selection:$date,displayedComponents:.date)
            Section("Food notes") {
                ForEach(entries) { entry in
                    Button { store.present(.food(entry)) } label: {
                        VStack(alignment:.leading) {
                            Text(entry.description).foregroundStyle(Color.ink)
                            if let protein = entry.proteinG { Text("\(protein.formatted()) g protein").font(.caption) }
                        }
                    }
                }
                Button("Add food",systemImage:"plus") { store.present(.food(Food(date:Day.key(date),description:""))) }
            }
        }.scrollContentBackground(.hidden).background(Color.paper)
    }
}

private struct LogForm: View {
    @EnvironmentObject var store: KinisiStore
    @Environment(\.dismiss) private var dismiss
    @State var plan: Plan?
    @State var food: Food?
    @State var activity: Activity?
    @State private var saving = false
    @State private var confirm = false
    @State private var error = ""

    var id: Int64 { plan?.id ?? food?.id ?? 0 }
    var body: some View {
        NavigationStack {
            Form {
                if let plan = Binding($plan) {
                    TextField("Session title",text:plan.title)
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
                if let food = Binding($food) {
                    dayPicker(food.date)
                    TextField("Meal",text:food.description,axis:.vertical)
                    TextField("Protein (g)",value:food.proteinG,format:.number).keyboardType(.decimalPad)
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
                    Section("Notes") { TextField("Add context",text:binding.notes,axis:.vertical) }
                }
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
                if id != 0 { Button("Delete",role:.destructive) { confirm = true } }
            }
            .navigationTitle(plan != nil ? "Session plan" : food != nil ? "Food note" : "Garmin activity")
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
                let route = (plan != nil ? "plans" : "food") + (id == 0 ? "" : "/\(id)")
                if deleting { try await store.write("DELETE",route) }
                else if let a = activity { try await store.write("PUT","activities/\(a.id)/notes",["notes":a.notes]) }
                else if let plan { try await store.write(id == 0 ? "POST" : "PUT",route,plan) }
                else if let food { try await store.write(id == 0 ? "POST" : "PUT",route,food) }
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}
