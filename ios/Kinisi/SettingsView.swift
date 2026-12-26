import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject var store: KinisiStore
    @Environment(\.dismiss) var dismiss
    @AppStorage("appearance") var appearance = "system"
    @AppStorage("restSeconds") private var restSeconds = 90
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
                        if value == 0 { RestTimer.shared.stop() }
                    }
                }
                ActivityConnection()
                Section {
                    LabeledContent("Workouts", value: String(store.workouts.count))
                    LabeledContent("Imported activities", value:String(store.activities.count))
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
                                SecureField(provider == "Garmin" ? "Garmin personal key" : "OAuth access token", text: $key)
                                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                                    .frame(minHeight: 44)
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
                if !connected && !trimmed.isEmpty {
                    do { try Credentials.save(trimmed, provider: provider) }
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
    private var credential: String { provider == "Garmin" ? "personal key" : "OAuth access token" }

    var body: some View {
        Section {
            if !configured { ProviderPicker(provider: $provider, key: $key) }
            if configured { Label("Credential saved on this iPhone", systemImage: "checkmark.circle.fill").foregroundStyle(Color.iris) }
            SecureField(configured ? "Replace " + credential : credential,text:$key)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
            Button(key.isEmpty ? "Sync now" : "Save and sync") {
                do {
                    if !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        try Credentials.save(key.trimmingCharacters(in:.whitespacesAndNewlines), provider: provider)
                        key = ""
                        configured = Credentials.load() != nil
                    }
                    Task { await store.refresh() }
                } catch { self.error = error.localizedDescription }
            }.disabled(store.syncing || (!configured && key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
            if configured {
                Button("Disconnect \(provider)",role:.destructive) {
                    do {
                        try Credentials.save("", provider: provider)
                        configured = false
                        store.syncMessage = ""
                        key = ""
                    } catch { self.error = error.localizedDescription }
                }.disabled(store.syncing)
            }
            if store.syncing { ProgressView("Syncing…") }
            else if !store.syncMessage.isEmpty { Text(store.syncMessage).font(.footnote) }
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
        } header: {
            Text(configured ? provider : "Activity sync")
        } footer: {
            if provider == "Garmin" {
                Text("Kinisi checks for activities on open. Credentials stay in Keychain. Disconnect to change services. Imported history stays on this iPhone.")
            } else {
                Text((provider == "Fitbit" ? "Use a Google Health activity and fitness read token." : "Use a WHOOP token with read:workout access.") + " Replace expired tokens here. Disconnecting keeps imported history.")
            }
        }
        .onChange(of: provider) { _, _ in error = "" }
    }
}

private struct ProviderPicker: View {
    @Binding var provider: String
    @Binding var key: String

    var body: some View {
        Picker("Service", selection: $provider) {
            ForEach(Credentials.providers, id: \.self) { Text($0).tag($0) }
        }
        .pickerStyle(.segmented)
        .onChange(of: provider) { _, _ in key = "" }
    }
}
