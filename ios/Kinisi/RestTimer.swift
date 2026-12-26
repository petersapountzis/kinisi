import ActivityKit
import SwiftUI

@MainActor
final class RestTimer: ObservableObject {
    static let shared = RestTimer()
    @Published private(set) var deadline: Date?
    private var expiry: Task<Void, Never>?
    private let defaults = UserDefaults.standard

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

    private init() {
        if let end = defaults.object(forKey: "restEnd") as? Date, end > Date() {
            schedule(end)
        } else {
            stop()
        }
    }

    func start() {
        let seconds = defaults.object(forKey: "restSeconds") as? Int ?? 90
        guard seconds > 0 else { stop(); return }
        schedule(Date().addingTimeInterval(Double(seconds)))
    }

    func extend() {
        guard let deadline else { return }
        schedule(deadline.addingTimeInterval(30))
    }

    private func schedule(_ end: Date) {
        let now = Date()
        guard end > now else { stop(); return }
        expiry?.cancel()
        defaults.set(end, forKey: "restEnd")
        deadline = end
        rest = now...end
        publish()
        expiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(end.timeIntervalSinceNow)) }
            catch { return }
            guard self?.deadline == end else { return }
            if UIApplication.shared.applicationState == .active {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
            self?.stop()
        }
    }

    func stop() {
        expiry?.cancel()
        defaults.removeObject(forKey: "restEnd")
        deadline = nil
        rest = nil
        publish()
    }

    func finish() {
        logRequest = nil
        upcoming = nil
        stop()
        for activity in ActivityKit.Activity<RestAttributes>.activities {
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }
}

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
