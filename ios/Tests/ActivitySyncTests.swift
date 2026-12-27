// swiftc ios/Kinisi/ActivitySync.swift ios/Tests/ActivitySyncTests.swift -o /tmp/activity-tests && /tmp/activity-tests
import Foundation

@main
struct ActivitySyncTests {
    @MainActor static func main() async {
        var completions: [Bool] = []
        var startedDelivery = false
        var stopped = false
        let delivery = RefreshDelivery {
            startedDelivery = true
            while !Task.isCancelled { await Task.yield() }
            stopped = true
            return true
        } completion: { completions.append($0) }
        while !startedDelivery { await Task.yield() }
        delivery.expire()
        delivery.expire()
        precondition(completions == [false])
        while !stopped { await Task.yield() }
        let next = RefreshDelivery { true } completion: { completions.append($0) }
        while completions.count < 2 { await Task.yield() }
        next.expire()
        precondition(completions == [false, true])

        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let sync = ActivitySync(defaults: defaults)
        let unexpected = { () async -> String in fatalError("Unexpected provider call") }
        var ok = await sync.run(force: true, importActivities: unexpected)
        precondition(!ok)
        sync.updateSchedule(readID: { nil }) { precondition($0 == nil) }
        sync.updateSchedule(readID: { "first" }) { precondition($0! > Date()) }
        ok = await sync.run(force: false) { "success" }
        let date = sync.lastSuccess
        precondition(ok && date != nil)
        sync.updateSchedule(readID: { throw CocoaError(.fileReadNoPermission) }) {
            precondition($0! > Date())
        }
        precondition(sync.lastSuccess == date)
        ok = await sync.run(force: false, importActivities: unexpected)
        precondition(!ok)
        for (result, hint) in [("network", "internet"), ("credentials", "replace"), ("secret", "failed")] {
            ok = await sync.run(force: true) { result }
            let restored = ActivitySync(defaults: defaults)
            restored.connect("first")
            precondition(!ok && restored.lastSuccess == date && restored.message!.contains(hint))
            precondition(!restored.message!.contains("secret"))
        }

        for disconnect in [false, true] {
            var started = false
            let delivery = Task {
                await sync.run(force: true) {
                    started = true
                    while !Task.isCancelled { await Task.yield() }
                    return "success"
                }
            }
            while !started { await Task.yield() }
            ok = await sync.run(force: true, importActivities: unexpected)
            precondition(!ok)
            if disconnect {
                sync.updateSchedule(readID: { nil }) { precondition($0 == nil) }
            } else { delivery.cancel() }
            ok = await delivery.value
            precondition(!ok && !sync.running && sync.lastSuccess == (disconnect ? nil : date))
        }
        precondition(ActivitySync(defaults: defaults).lastSuccess == nil)
        sync.connect("second")
        ok = await sync.run(force: false) { "success" }
        precondition(ok && sync.message == nil)
        sync.connect("replacement")
        precondition(sync.lastSuccess == nil)
    }
}
