import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var store: KinisiStore
    @Environment(\.dismiss) var dismiss
    @AppStorage("appearance") var appearance = "system"
    @State private var key = ""
    @State private var configured = Credentials.load() != nil
    @State private var backup: URL?
    @State private var exporting = false
    @State private var error = ""
    var body: some View {
        NavigationStack {
            Form {
                Picker("Appearance", selection:$appearance) {
                    Text("System").tag("system")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }
                Section {
                    SecureField(configured ? "Replace personal key" : "Garmin personal key",text:$key)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    Button(key.isEmpty ? "Sync now" : "Save key and sync") {
                        do {
                            if !key.isEmpty {
                                try Credentials.save(key.trimmingCharacters(in:.whitespacesAndNewlines))
                                key = ""
                                configured = Credentials.load() != nil
                            }
                            Task { await store.refresh() }
                        } catch { self.error = error.localizedDescription }
                    }.disabled(store.syncing || (!configured && key.isEmpty))
                    if configured {
                        Button("Disconnect Garmin",role:.destructive) {
                            do {
                                try Credentials.save("")
                                configured = false
                                store.syncMessage = ""
                            } catch { self.error = error.localizedDescription }
                        }.disabled(store.syncing)
                    }
                    if store.syncing { ProgressView("Syncing Garmin…") }
                    else if !store.syncMessage.isEmpty { Text(store.syncMessage).font(.footnote) }
                } header: { Text("Garmin Connect") } footer: {
                    Text("Kinisi checks for new activities when you open the app. Your key stays in this iPhone’s Keychain.")
                }
                Section {
                    LabeledContent("Workouts", value: String(store.workouts.count))
                    LabeledContent("Garmin activities", value:String(store.activities.count))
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
                } header: { Text("On this iPhone") } footer: {
                    Text("Save a private copy to Files before the trial ends. This database contains your training and food history. Changes stay on this device.")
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
            .navigationTitle("Settings")
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}
