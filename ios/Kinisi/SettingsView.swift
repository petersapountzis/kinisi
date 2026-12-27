import AuthenticationServices
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject var store: KinisiStore
    @Environment(\.dismiss) var dismiss
    @AppStorage("appearance") var appearance = "system"
    @AppStorage("restSeconds") private var restSeconds = 90
    @ObservedObject private var timer = RestTimer.shared
    @State private var backup: URL?
    @State private var picking = false
    @State private var confirming = false
    @State private var preview = ""
    @State private var restored = false
    @AppStorage("latestRecovery") private var latestRecovery = ""
    @State private var exporting = false
    @State private var error = ""
    var body: some View {
        NavigationStack {
            Form {
                Section("My profile") { ProfileName() }
                Picker("Appearance", selection:$appearance) {
                    Text("System").tag("system")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }
                Section {
                    GoalFields()
                } header: { Text("Weekly goals") } footer: {
                    Text("Monday through Sunday. Set miles or runs to get run suggestions. Auto uses your training history. A lift target limits suggested sessions. Activity sync supplies actual mileage.")
                }
                Section {
                    Picker("Rest after each set", selection: $restSeconds) {
                        Text("Off").tag(0)
                        ForEach([30, 60, 90, 120, 150, 180, 240, 300], id: \.self) { seconds in
                            Text(String(format: "%d:%02d", seconds / 60, seconds % 60)).tag(seconds)
                        }
                    }.onChange(of: restSeconds) { _, value in
                        if value == 0 { timer.stop() }
                    }
                    Toggle("Notify when rest ends", isOn: Binding(
                        get: { timer.alertsEnabled },
                        set: { enabled in Task { await timer.setAlerts(enabled) } }
                    ))
                    .disabled(timer.requesting || restSeconds == 0)
                    if timer.permissionDenied {
                        Link("Allow notifications in Settings", destination: URL(string: UIApplication.openNotificationSettingsURLString)!)
                    }
                }
                ActivityConnection()
                OpenAISettings()
                Section {
                    NavigationLink {
                        ImportReviewView()
                    } label: {
                        LabeledContent("Review overlaps", value: String(store.imports.pending.count) + " pending")
                    }
                }
                Section {
                    LabeledContent("Workouts", value: String(store.workouts.count))
                    LabeledContent("Imported activities", value:String(store.imports.all.count))
                    if let backup {
                        ShareLink(item:backup) { Label("Share database copy",systemImage:"square.and.arrow.up") }
                    } else {
                        Button(exporting ? "Preparing…" : "Create backup") {
                            exporting = true
                            Task {
                                defer { exporting = false }
                                do { backup = try await store.export() }
                                catch { self.error = error.localizedDescription }
                            }
                        }.disabled(exporting || store.syncing)
                    }
                    Button("Restore from Files…") {
                        error = ""
                        restored = false
                        picking = true
                    }.disabled(exporting || !store.canRestore)
                    if store.activeWorkout != nil { Text("Finish your workout before restoring.") }
                    if store.restoring { ProgressView(confirming ? "Review backup" : "Preparing data…") }
                    if restored { Text("Backup restored.") }
                    if !latestRecovery.isEmpty {
                        ShareLink(item: URL.applicationSupportDirectory.appendingPathComponent(latestRecovery)) {
                            Label("Share pre-restore backup", systemImage: "square.and.arrow.up")
                        }
                    }
                } header: { Text("On this iPhone") } footer: {
                    Text("Save a private copy to Files before the trial ends. The database includes training history. Profile, preferences and keys are separate. Changes stay on this device.")
                }
                if !error.isEmpty { Text(error).foregroundStyle(.red) }
                if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                   let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
                    LabeledContent("Version", value: "\(version) (\(build))")
                }
                Section("Credits") {
                    ForEach(["ATTRIBUTION.md","LICENSE.txt","body-map-license.txt"],id:\.self) { file in
                        if let url = Bundle.main.url(forResource:file,withExtension:nil) {
                            NavigationLink(file == "body-map-license.txt" ? "Body Muscles" : (file == "LICENSE.txt" ? "CC BY-SA 4.0" : "OpenExerciseDB")) {
                                ScrollView { Text((try? String(contentsOf:url,encoding:.utf8)) ?? "").font(.footnote).padding().textSelection(.enabled) }
                            }
                        }
                    }
                }
            }
            .disabled(store.restoring)
            .interactiveDismissDisabled(store.restoring)
            .fileImporter(isPresented: $picking, allowedContentTypes: [.data]) { result in
                Task {
                    do {
                        preview = try await store.stageRestore(result.get())
                        confirming = true
                    } catch { self.error = error.localizedDescription }
                }
            }
            .alert("Replace training data?", isPresented: $confirming) {
                Button("Cancel", role: .cancel) { Task { await store.cancelRestore() } }
                Button("Replace data", role: .destructive) {
                    Task {
                        do {
                            let result = try await store.restore()
                            latestRecovery = result.recovery.lastPathComponent
                            backup = nil
                            switch result {
                            case .loaded:
                                restored = true
                            case .reloadFailed:
                                self.error = "Data was replaced but couldn’t be loaded. Share the pre-restore backup to Files, then restore it here."
                            }
                        } catch { self.error = error.localizedDescription }
                    }
                }
            } message: {
                Text("\(preview)\nThis replaces all local database records. Kinisi saves a recovery copy first. Profile, preferences and connections stay on this iPhone.")
            }
            .navigationTitle("Profile")
            .toolbar { Button("Done") { dismiss() }.disabled(store.restoring) }
        }
    }
}


private struct GoalFields: View {
    @AppStorage("weeklyMiles") private var mileGoal = 0.0
    @AppStorage("weeklyRuns") private var runGoal = 0
    @AppStorage("weeklyLifts") private var liftGoal = 0

    var body: some View {
        HStack {
            Text("Miles")
            Spacer()
            TextField("Off", value: Binding(
                get: { mileGoal > 0 ? mileGoal : nil },
                set: { value in mileGoal = min(250, max(0, value ?? 0)) }
            ), format: .number.precision(.fractionLength(0...1)))
            .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
            .textFieldStyle(.roundedBorder)
            .foregroundStyle(Color.iris).frame(width: 112)
            .accessibilityLabel("Weekly miles")
        }
        Stepper(runGoal > 0 ? "Runs   \(runGoal)" : "Runs   Auto", value: $runGoal, in: 0...7)
        Stepper(liftGoal > 0 ? "Lifts   \(liftGoal)" : "Lifts   Auto", value: $liftGoal, in: 0...7)
    }
}

private struct ProfileName: View {
    @AppStorage("profileName") private var name = ""
    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().fill(Color.iris.opacity(0.14))
                if let first = name.trimmingCharacters(in: .whitespacesAndNewlines).first {
                    Text(String(first).uppercased()).font(.title2.bold())
                } else {
                    Image(systemName: "person.fill")
                }
            }.frame(width: 48, height: 48).foregroundStyle(Color.iris).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Display name").font(.caption).foregroundStyle(Color.muted)
                TextField("Your name (optional)", text: $name)
                    .textContentType(.givenName).textInputAutocapitalization(.words)
                    .autocorrectionDisabled().font(.headline).submitLabel(.done)
                    .accessibilityLabel("Display name")
            }
        }.padding(.vertical, 4)
    }
}

struct WelcomeView: View {
    @EnvironmentObject var store: KinisiStore
    let finish: () -> Void
    @State private var step = 0
    @State private var key = ""
    @State private var error = ""
    @State private var connected = Credentials.load() != nil
    @State private var provider = Credentials.load()?.provider ?? "Garmin"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var trimmed: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var hero: some View {
        ZStack {
            ForEach(0..<10, id: \.self) { i in
                Capsule()
                    .stroke(i == 2 ? Color.gold : Color.iris.opacity(0.24 + Double(i) * 0.065),
                            lineWidth: i == 2 ? 2.5 : 1.3)
                    .frame(width: 124 + CGFloat(i * 14), height: 78 + CGFloat(i * 8))
                    .rotationEffect(.degrees(Double(step - 1) * Double(i * 3)))
            }
            Image(systemName: ["figure.run", "scope", "applewatch"][step])
                .font(.system(size: 35, weight: .medium)).foregroundStyle(Color.iris)
                .contentTransition(.symbolEffect(.replace))
        }.frame(maxWidth: .infinity).frame(height: 200).accessibilityHidden(true)
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Wordmark()
                Spacer()
                if step == 0 {
                    Button("Skip setup", action: finish).foregroundStyle(Color.muted)
                } else {
                    Button("Back") { step -= 1 }
                }
            }.frame(minHeight: 44)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    hero
                    HStack(spacing: 5) {
                        ForEach(0..<3, id: \.self) { i in
                            Capsule().fill(i == step ? Color.iris : Color.muted.opacity(0.25))
                                .frame(width: i == step ? 32 : 12, height: 5)
                        }
                    }.accessibilityElement().accessibilityLabel("Step \(step + 1) of 3")
                    VStack(alignment: .leading, spacing: 12) {
                        Text(["Make it yours", "Your training week", "Connect a tracker"][step])
                            .font(.largeTitle.bold()).tracking(-1)
                        Text(["Your log and training predictions live on this iPhone. No account needed.",
                              "Set Monday–Sunday goals. Auto follows your routine. Set miles or runs to get run suggestions.",
                              connected ? "Your \(provider) connection is saved. Kinisi will check for activities when you open the app." : "Choose one service to import runs and workouts. You can also connect later in Profile."][step])
                            .foregroundStyle(Color.muted).fixedSize(horizontal: false, vertical: true)
                    }.id(step)
                    VStack(alignment: .leading, spacing: 14) {
                        if step == 0 { ProfileName() }
                        if step == 1 { GoalFields() }
                        if step == 2 {
                            if connected {
                                Label(provider + " saved", systemImage: "checkmark.circle.fill")
                            } else {
                                ProviderPicker(provider: $provider, key: $key)
                                if provider == "Garmin" {
                                    SecureField("Garmin personal key", text: $key)
                                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                                        .frame(minHeight: 44)
                                } else {
                                    FitbitSignIn { connected = true }.id(provider)
                                }
                            }
                            Label("Stored in this iPhone’s Keychain", systemImage: "lock.fill")
                                .font(.footnote).foregroundStyle(Color.muted)
                            if !error.isEmpty { Text(error).foregroundStyle(.red) }
                        }
                    }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.panel, in: RoundedRectangle(cornerRadius: 22))
                }.padding(.vertical, 8)
            }.scrollDismissesKeyboard(.interactively)
            Button {
                if step < 2 { step += 1; return }
                if !connected && provider == "Garmin" && !trimmed.isEmpty {
                    do { try store.saveCredential(trimmed, provider: provider) }
                    catch { self.error = error.localizedDescription; return }
                }
                finish()
            } label: {
                HStack {
                    Text(step < 2 ? "Continue" : connected ? "Open Kinisi" : trimmed.isEmpty ? "Continue without sync" : "Save and start")
                    Spacer()
                    Image(systemName: "arrow.right")
                }.font(.headline).padding(.horizontal, 22).frame(minHeight: 56)
                    .foregroundStyle(Color.paper).background(Color.ink, in: Capsule())
            }.buttonStyle(.plain).padding(.bottom, 8)
        }
        .padding(.horizontal, 24)
        .foregroundStyle(Color.ink).background(Color.paper)
        .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: step)
        .sensoryFeedback(.selection, trigger: step)
    }
}

private struct ActivityConnection: View {
    @EnvironmentObject var store: KinisiStore
    @State private var provider = Credentials.load()?.provider ?? "Garmin"
    @State private var configured = Credentials.load() != nil
    @State private var key = ""
    @State private var error = ""
    var body: some View {
        Section {
            if !configured { ProviderPicker(provider: $provider, key: $key) }
            if configured { Label("Credential saved on this iPhone", systemImage: "checkmark.circle.fill").foregroundStyle(Color.iris) }
            if provider == "Garmin" {
                SecureField(configured ? "Replace personal key" : "Garmin personal key", text: $key)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
            } else {
                FitbitSignIn {
                    configured = true
                    store.updateSchedule()
                    Task { await store.refresh() }
                }.id(provider).disabled(store.syncing)
            }
            if configured || provider == "Garmin" {
                Button(key.isEmpty ? "Sync now" : "Save and sync") {
                    do {
                        if provider == "Garmin" && !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            try store.saveCredential(key.trimmingCharacters(in:.whitespacesAndNewlines), provider: provider)
                            key = ""
                            configured = Credentials.load() != nil
                        }
                        Task { await store.refresh() }
                    } catch { self.error = error.localizedDescription }
                }.disabled(store.syncing || (!configured && key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
            }
            if configured {
                Button("Disconnect \(provider)",role:.destructive) {
                    do {
                        try store.saveCredential("", provider: provider)
                        configured = false
                        key = ""
                    } catch { self.error = error.localizedDescription }
                }
                LabeledContent("Last successful sync", value: store.activitySync.lastSuccess?.formatted(date: .abbreviated, time: .shortened) ?? "Never")
            }
            if store.syncing { ProgressView("Syncing…") }
            else if configured, let message = store.activitySync.message { Text(message).font(.footnote) }
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
        } header: {
            Text(configured ? provider : "Activity sync")
        } footer: {
            Text("Kinisi checks for activities on open. Credentials stay in Keychain. Disconnect to change services. Imported history stays on this iPhone.")
        }
        .onChange(of: provider) { _, _ in error = "" }
    }
}

private struct ProviderPicker: View {
    @Binding var provider: String
    @Binding var key: String

    var body: some View {
        Picker("Service", selection: $provider) {
            ForEach(Connection.providers, id: \.self) { Text($0).tag($0) }
        }
        .pickerStyle(.segmented)
        .onChange(of: provider) { _, _ in key = "" }
    }
}

private struct FitbitSignIn: View {
    @Environment(\.webAuthenticationSession) private var browser
    let connected: () -> Void
    @State private var busy = false
    @State private var message = ""

    var body: some View {
        Button("Sign in with Google for Fitbit") {
            busy = true
            message = ""
        }.frame(minHeight: 44).disabled(busy)
        .task(id: busy) {
            guard busy else { return }
            defer { busy = false }
            let start = Credentials.session.generation
            do {
                let oauth = try OAuth()
                let url = try await browser.authenticate(using: oauth.authorization, callbackURLScheme: oauth.scheme)
                let connection = try await oauth.tokens(oauth.exchange(url))
                try Task.checkCancellation()
                guard Credentials.session.generation == start else { return }
                try Credentials.replace(connection)
                connected()
            } catch is CancellationError {
            } catch ASWebAuthenticationSessionError.canceledLogin {
            } catch {
                message = (error as? SignInError)?.rawValue ?? "Sign-in failed. Check your connection and try again."
            }
        }
        if busy { ProgressView("Signing in…") }
        if !message.isEmpty { Text(message).foregroundStyle(.red) }
    }
}

private struct ImportReviewView: View {
    @EnvironmentObject var store: KinisiStore

    var body: some View {
        List {
            if store.imports.pairs.isEmpty {
                Text("No overlapping imports found.")
            } else {
                Text("Both count until you choose. Notes and lift links stay with the original imports.")
                    .foregroundStyle(.secondary)
                ForEach(store.imports.pending) { pair in
                    review(pair)
                }
                ForEach(store.imports.pairs.filter { store.imports.decisions[$0.id] != nil }) { pair in
                    review(pair)
                }
            }
        }
        .navigationTitle("Review overlaps")
    }

    private func review(_ pair: ImportPair) -> some View {
        let choice = store.imports.decisions[pair.id]
        return Section(choice == nil ? "Possible overlap" : "Reviewed") {
            ForEach([pair.first, pair.second]) { activity in
                VStack(alignment: .leading, spacing: 4) {
                    Text(activity.sourceName + " · " + activity.activityName).bold()
                    Text(activity.startTimeLocal).monospacedDigit()
                    if let duration = activity.duration {
                        Text(Duration.seconds(duration).formatted(.time(pattern: .hourMinuteSecond)))
                    }
                    if let distance = activity.distance {
                        Text("\(activity.miles, specifier: "%.2f") mi · \(distance, specifier: "%.0f") m")
                    }
                    if store.workouts.contains(where: { $0.garminActivityId == activity.id }) {
                        Label("Linked lift", systemImage: "link")
                    }
                    if !activity.notes.isEmpty { Text(activity.notes).foregroundStyle(.secondary) }
                    if choice == nil {
                        let other = activity.id == pair.first.id ? pair.second : pair.first
                        Button("Count only " + activity.sourceName) {
                            store.imports.choose(String(activity.id), for: pair)
                        }
                        .buttonStyle(.bordered)
                        .disabled(!store.imports.canChoose(activity, over: other))
                    } else if choice == String(activity.id) {
                        Label("Counts toward totals", systemImage: "checkmark")
                    }
                }
            }
            if choice == nil {
                Button("Keep both") { store.imports.choose("both", for: pair) }
            } else {
                Button(choice == "both" ? "Undo keep both" : "Undo selection") {
                    store.imports.choose(nil, for: pair)
                }
            }
        }
    }
}
