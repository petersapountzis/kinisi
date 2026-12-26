#if os(iOS)
import ActivityKit
import UserNotifications
#endif
import SwiftUI

@MainActor
protocol RestAlerts {
    func requestPermission() async -> Bool
    func replace(with end: Date?)
}

#if os(iOS)
@MainActor
private struct LocalRestAlerts: RestAlerts {
    private let center = UNUserNotificationCenter.current()
    private let identifier = "kinisi.rest.end"

    func requestPermission() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound])) == true
    }

    func replace(with end: Date?) {
        center.removeDeliveredNotifications(withIdentifiers: [identifier])
        guard let end, end.timeIntervalSinceNow > 0 else {
            center.removePendingNotificationRequests(withIdentifiers: [identifier])
            return
        }
        let content = UNMutableNotificationContent()
        content.title = "Rest complete"
        content.body = "Time for your next set."
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(0.1, end.timeIntervalSinceNow), repeats: false)
        // Adding the same identifier replaces the previous request.
        center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)) { error in
            if let error { print("Rest alert unavailable: \(error.localizedDescription)") }
        }
    }
}
#endif

@MainActor
final class RestTimer: ObservableObject {
    #if os(iOS)
    static let shared = RestTimer(defaults: .standard, alerts: LocalRestAlerts(), now: Date.init)
    #endif
    @Published private(set) var requesting = false
    @Published private(set) var permissionDenied = false
    @Published private(set) var alertsEnabled = false
    private let defaults: UserDefaults
    private let alerts: RestAlerts
    private let now: () -> Date
    private var activeSince: Date?

    func setActive(_ active: Bool) {
        activeSince = active ? now() : nil
    }

    func setAlerts(_ enabled: Bool) async {
        guard !requesting else { return }
        requesting = true
        defer { requesting = false }
        alertsEnabled = enabled ? await alerts.requestPermission() : false
        permissionDenied = enabled && !alertsEnabled
        defaults.set(alertsEnabled, forKey: "restAlerts")
        alerts.replace(with: alertsEnabled ? deadline : nil)
    }

    @Published private(set) var deadline: Date?
    private var expiry: Task<Void, Never>?

    #if os(iOS)
    private var upcoming: UpcomingSet?
    private var rest: ClosedRange<Date>?
    private var update: Task<Void, Never>?
    // Keep the request until the resumed editor is ready after a cold launch.
    @Published var logRequest: String?

    func show(_ workout: Workout) {
        upcoming = workout.upcomingSet
        publish()
    }

    private func publish() {
        guard let upcoming, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let state = RestAttributes.ContentState(next: upcoming, rest: rest)
        let content = ActivityContent(state: state, staleDate: deadline)
        if let existing = ActivityKit.Activity<RestAttributes>.activities.first(where: { $0.activityState == .active || $0.activityState == .stale }) {
            let previous = update
            update = Task {
                await previous?.value
                await existing.update(content)
            }
        } else {
            do { _ = try ActivityKit.Activity.request(attributes: RestAttributes(), content: content) }
            catch { print("Workout Live Activity unavailable: \(error.localizedDescription)") }
        }
    }

    #else
    private func publish() {}
    #endif

    init(defaults: UserDefaults, alerts: RestAlerts, now: @escaping () -> Date) {
        self.defaults = defaults
        self.alerts = alerts
        self.now = now
        alertsEnabled = defaults.bool(forKey: "restAlerts")
        if defaults.bool(forKey: "editorOpen"), seconds > 0,
           let end = defaults.object(forKey: "restEnd") as? Date, end > now() {
            schedule(end)
        } else {
            stop()
        }
    }

    private var seconds: Int { defaults.object(forKey: "restSeconds") as? Int ?? 90 }

    func start() {
        guard seconds > 0 else { stop(); return }
        schedule(now().addingTimeInterval(Double(seconds)))
    }

    func extend() {
        guard let deadline else { return }
        schedule(deadline.addingTimeInterval(30))
    }

    private func schedule(_ end: Date) {
        let started = now()
        guard end > started else { stop(); return }
        expiry?.cancel()
        defaults.set(end, forKey: "restEnd")
        deadline = end
        alerts.replace(with: alertsEnabled ? end : nil)
        #if os(iOS)
        rest = started...end
        #endif
        publish()
        expiry = Task { [weak self, now] in
            do { try await Task.sleep(for: .seconds(max(0, end.timeIntervalSince(now())))) }
            catch { return }
            guard !Task.isCancelled else { return }
            self?.expire(end) {
                #if os(iOS)
                if UIApplication.shared.applicationState == .active {
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                }
                #endif
            }
        }
    }

    func expire(_ end: Date, feedback: () -> Void) {
        guard deadline == end else { return }
        // A background wake can precede system delivery. Leave that request alone.
        clearCountdown()
        // iOS suppresses foreground presentation. Never replay a haptic on resume.
        if let activeSince, activeSince < end { feedback() }
    }

    func stop() {
        alerts.replace(with: nil)
        clearCountdown()
    }

    private func clearCountdown() {
        expiry?.cancel()
        defaults.removeObject(forKey: "restEnd")
        deadline = nil
        #if os(iOS)
        rest = nil
        #endif
        publish()
    }

    func finish() {
        #if os(iOS)
        logRequest = nil
        upcoming = nil
        #endif
        stop()
        #if os(iOS)
        for activity in ActivityKit.Activity<RestAttributes>.activities {
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
        #endif
    }
}

#if os(iOS)
struct RestBanner: View {
    @ObservedObject private var timer = RestTimer.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let end = timer.deadline {
                HStack(spacing: 12) {
                    Image(systemName: "timer").foregroundStyle(Color.iris)
                    Text("Rest").font(.subheadline.weight(.medium))
                    Text(timerInterval: Date.distantPast...end)
                        .font(.headline.monospacedDigit()).frame(maxWidth: .infinity, alignment: .leading)
                    Button("+30s") { timer.extend() }.frame(minHeight: 44)
                    Button("Skip") { timer.stop() }.frame(minHeight: 44)
                }
                .font(.subheadline.bold()).buttonStyle(.plain)
                .foregroundStyle(Color.ink).padding(.horizontal, 16)
                .background(Color.iris.opacity(0.14), in: Capsule())
                .padding(.horizontal, 14).padding(.vertical, 4).background(Color.paper)
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .snappy, value: timer.deadline != nil)
    }
}
#endif
