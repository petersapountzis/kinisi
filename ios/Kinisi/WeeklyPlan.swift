import Foundation

extension Activity {
    var running: Bool { activityType.typeKey.lowercased().contains("run") }
    var strength: Bool { ["strength_training", "fitness_equipment"].contains(activityType.typeKey) }
    var localDay: String { String(startTimeLocal.prefix(10)) }
    var miles: Double { max(0, distance ?? 0) / 1609.344 }

    var detail: String {
        var labels: [String] = []
        if let distance, distance > 0, !strength {
            labels.append(String(format: "%.2f mi", distance / 1609.344))
            if running, let duration, duration > 0 {
                let pace = Int((duration * 1609.344 / distance).rounded())
                labels.append(String(format: "%d:%02d /mi", pace / 60, pace % 60))
            }
        }
        if let runComparison { labels.append(runComparison) }
        if let duration { labels.append("\(Int((duration/60).rounded())) min") }
        if let averageHR { labels.append("\(Int(averageHR.rounded())) bpm") }
        return labels.joined(separator: " · ")
    }
}

extension Plan {
    // Preserve the existing plan schema and make mileage readable on the web.
    var plannedMiles: Double? {
        guard kind == "run", let match = title.range(of: #"(?i)\b[0-9]+(?:[.,][0-9]+)?\s*mi(?:les?)?\b"#, options: .regularExpression)
        else { return nil }
        let digits = title[match].prefix { $0.isNumber || $0 == "." || $0 == "," }
        return Double(String(digits).replacingOccurrences(of: ",", with: "."))
    }
}

struct RunEstimate {
    enum Kind { case easy, intervals, long, unknown }
    let kind: Kind
    let label: String
    let reason: String

    static let unknown = RunEstimate(kind: .unknown, label: "Run",
        reason: "The summary alone doesn’t identify the workout type.")

    static func named(_ title: String) -> RunEstimate? {
        let text = title.lowercased().replacingOccurrences(of: "_", with: " ")
        let reason = "Estimated from the workout name. Splits aren’t available."
        if text.contains("interval") || text.contains("repeats") || text.contains("fartlek") ||
            text.range(of: #"\b\d+\s*[x×]\s*\d+"#, options: .regularExpression) != nil {
            return RunEstimate(kind: .intervals, label: "Likely intervals", reason: reason)
        }
        if text.contains("long run") || text.contains("long distance") {
            return RunEstimate(kind: .long, label: "Likely long", reason: reason)
        }
        if text.contains("easy") || text.contains("recovery") {
            return RunEstimate(kind: .easy, label: "Likely easy", reason: reason)
        }
        return nil
    }
}

private func median(_ values: [Double]) -> Double {
    let sorted = values.filter { $0.isFinite && $0 > 0 }.sorted()
    guard !sorted.isEmpty else { return 0 }
    return (sorted[(sorted.count - 1) / 2] + sorted[sorted.count / 2]) / 2
}

private struct RunProfile {
    let distances: [Double]
    let typical: Double
    let longThreshold: Double
    private let usualPace, usualHR, usualPeak: Double

    init(_ runs: [Activity]) {
        distances = runs.map(\.miles).filter { $0.isFinite && $0 > 0 }.sorted()
        typical = median(distances)
        longThreshold = distances.count >= 4 ? max(typical * 1.35, typical + 1) : .infinity
        let paces = runs.compactMap { run -> Double? in
            guard let time = run.duration, time > 0, run.miles > 0 else { return nil }
            return time / run.miles
        }
        let rates = runs.compactMap(\.averageHR).filter { $0 > 0 }
        let peaks = runs.compactMap(\.maxHR).filter { $0 > 0 }
        usualPace = paces.count >= 4 ? median(paces) : 0
        usualHR = rates.count >= 4 ? median(rates) : 0
        usualPeak = peaks.count >= 4 ? median(peaks) : 0
    }

    func classify(_ run: Activity) -> RunEstimate {
        let name = RunEstimate.named(run.activityName + " " + run.activityType.typeKey)
        if let name, name.kind == .intervals || name.kind == .long { return name }
        if run.miles >= longThreshold {
            return RunEstimate(kind: .long, label: "Likely long",
                reason: String(format: "%.1f mi compared with your usual %.1f mi over the preceding eight weeks.", run.miles, typical))
        }
        if let name { return name }
        guard run.miles > 0, let duration = run.duration, duration > 0, usualPace > 0,
              let rate = run.averageHR, rate > 0, usualHR > 0 else { return .unknown }
        let pace = duration / run.miles
        if pace >= usualPace && rate <= usualHR * 0.95 {
            return RunEstimate(kind: .easy, label: "Likely easy",
                reason: "Lower average heart rate at your usual pace or slower.")
        }
        if let peak = run.maxHR, usualPeak > 0, peak > usualPeak * 1.04,
           peak - rate >= 30, pace < usualPace {
            return RunEstimate(kind: .intervals, label: "Possible intervals",
                reason: "Faster pace and an unusually high heart rate peak. Splits would be needed to confirm intervals.")
        }
        return .unknown
    }
}

// Compare like units within each sport before averaging their relative changes.
// Use counts for an entire sport when some sessions lack miles or set records.
struct TrainingLoad {
    var summary = "No sessions"
    var detail = "0 runs · 0 lifts"
    var elevated = false

    init(activities: [Activity], workouts: [Workout], ending end: Date) {
        let calendar = Calendar(identifier: .gregorian)
        let boundaries = (0...4).map { Day.key(calendar.date(byAdding: .day, value: -6 - 7 * $0, to: end)!) }
        let today = Day.key(end)
        let recent = activities.filter { $0.localDay >= boundaries.last! && $0.localDay <= today }
        let runs = recent.filter(\.running)
        let lifts = workouts.filter { $0.date >= boundaries.last! && $0.date <= today && $0.sets.contains(where: \.completed) }
        let linked = Set(lifts.compactMap(\.garminActivityId))
        let gym = recent.filter { $0.strength && !$0.linked(to: linked) }
        let byDistance = runs.allSatisfy { $0.miles > 0 }
        func bucket(_ date: String) -> Int { boundaries.firstIndex { date >= $0 }! }
        var running = Array(repeating: 0.0, count: 5)
        var lifting = running
        for run in runs { running[bucket(run.localDay)] += byDistance ? run.miles : 1 }
        for workout in lifts {
            lifting[bucket(workout.date)] += gym.isEmpty ? Double(workout.sets.filter(\.completed).count) : 1
        }
        for activity in gym { lifting[bucket(activity.localDay)] += 1 }
        guard running[0] + lifting[0] > 0 else { return }
        func countText(_ count: Double, _ label: String) -> String {
            "\(Int(count)) \(label)" + (count == 1 ? "" : "s")
        }
        let runText = byDistance ? String(format: "%.1f mi", running[0]) : countText(running[0], "run")
        let liftText = countText(lifting[0], gym.isEmpty ? "set" : "lift")
        let totals = runText + " · " + liftText
        let sports = [running, lifting].filter { $0.contains(where: { $0 > 0 }) }
        // Avoid treating weeks before the first logged workout as rest weeks.
        let weeks = sports.compactMap { $0.lastIndex(where: { $0 > 0 }) }.min() ?? 0
        guard weeks >= 2, sports.allSatisfy({ $0.dropFirst().prefix(weeks).filter { $0 > 0 }.count >= 2 }) else {
            summary = "Learning baseline"
            detail = totals
            return
        }
        let ratios = sports.map { $0[0] * Double(weeks) / $0.dropFirst().prefix(weeks).reduce(0, +) }
        let ratio = ratios.reduce(0, +) / Double(ratios.count)
        elevated = ratio > 1.2
        let change = ((ratio - 1) * 100).rounded()
        summary = change == 0 ? "At usual volume" : String(format: "%+.0f%% vs usual", change)
        detail = totals + " vs. prior \(weeks) weeks"
    }
}

private func usesLegs(_ title: String, _ exercises: [String] = []) -> Bool {
    let text = ([title] + exercises).joined(separator: " ").lowercased()
    return title.lowercased() == "full" || ["lower", "legs", "full body", "full-body", "fullbody", "squat", "deadlift", "lunge",
            "leg press", "leg curl", "leg extension", "hip thrust", "rdl", "bss", "glute", "hamstring"]
        .contains { text.contains($0) }
}

struct WeeklyPlan {
    let loadSummary, loadDetail: String
    private let runningHistory: [Activity]

    func runEstimate(for activity: Activity) -> RunEstimate? {
        Self.runEstimate(for: activity, history: runningHistory)
    }

    static func runEstimate(for activity: Activity, history: [Activity]) -> RunEstimate? {
        guard activity.running else { return nil }
        guard let date = Day.formatter.date(from: activity.localDay),
              let start = Calendar(identifier: .gregorian).date(byAdding: .day, value: -56, to: date)
        else { return .unknown }
        let earliest = Day.key(start)
        let day = activity.localDay
        let prior = history.filter { $0.localDay >= earliest && $0.localDay < day && $0.running }
        return RunProfile(prior).classify(activity)
    }

    var miles = 0.0
    var runs = 0
    var lifts = 0
    var suggestions: [Suggestion] = []
    var routes: [String: Plan] = [:]
    var message = ""

    init(today: Date, activities: [Activity], workouts: [Workout], plans: [Plan],
         forecast: [Suggestion], mileGoal: Double, runGoal: Int, liftGoal: Int) {
        let cal = Calendar(identifier: .gregorian)
        let index = (cal.component(.weekday, from: today) + 5) % 7
        func key(_ i: Int) -> String {
            Day.key(cal.date(byAdding: .day, value: i - index, to: today)!)
        }
        let keys = (0...7).map(key)
        let week = Set(keys.prefix(7))
        let now = keys[index]
        runningHistory = activities.filter { $0.running && $0.localDay <= now }
        let load = TrainingLoad(activities: activities, workouts: workouts, ending: today)
        loadSummary = load.summary
        loadDetail = load.detail
        let logged = activities.filter { week.contains($0.localDay) && $0.localDay <= now }
        let actual = logged.filter(\.running)
        runs = actual.count
        miles = actual.reduce(0) { $0 + $1.miles }
        let sessions = workouts.filter { week.contains($0.date) }
        let completed = sessions.filter { $0.date <= now && $0.sets.contains(where: \.completed) }
        let linked = Set(completed.compactMap(\.garminActivityId))
        let gym = logged.filter { $0.strength && !$0.linked(to: linked) }
        lifts = completed.count + gym.count
        let scheduled = plans.filter { week.contains($0.date) && $0.status != "skipped" && $0.date >= now }
        let lifted = Set(completed.map(\.date) + gym.map(\.localDay))
        let reserved = Set(scheduled.filter { $0.kind == "strength" }.map(\.date)
            + sessions.filter { $0.date >= now && !$0.sets.isEmpty }.map(\.date)).subtracting(lifted)
        let historyStart = key(index - 56)
        let history = runningHistory.filter { $0.localDay >= historyStart && $0.localDay < now }
        let profile = RunProfile(history)
        let typical = profile.typical
        let runDays = Set(actual.map(\.localDay))
        let bookings = scheduled.filter { $0.kind == "run" && !runDays.contains($0.date) }

        let overdue = plans.filter { week.contains($0.date) && $0.date < now && $0.status == "planned" }
        let missedRun = overdue.contains { $0.kind == "run" && !runDays.contains($0.date) }
        let missedLifts = overdue.filter { $0.kind == "strength" && !lifted.contains($0.date) }.map(\.title)
            + sessions.filter { $0.date < now && !$0.sets.isEmpty && !lifted.contains($0.date) }.map(\.title)
        let skipped = Set(plans.filter { $0.status == "skipped" }.map(\.date))

        // Include Sunday/Monday neighbors, even when a weekly goal resets.
        let yesterday = key(index - 1)
        let upcoming = plans.filter {
            $0.status != "skipped" && ($0.date >= now || ($0.date == yesterday && $0.status == "completed"))
        }
        var hardDays = Set<String>()
        for plan in upcoming where plan.kind == "run" {
            let kind = RunEstimate.named(plan.title)?.kind
            if kind == .long || kind == .intervals || (plan.plannedMiles ?? 0) >= profile.longThreshold {
                hardDays.insert(plan.date)
            }
        }
        for run in runningHistory where run.localDay >= yesterday {
            let kind = runEstimate(for: run)?.kind
            if kind == .long || kind == .intervals { hardDays.insert(run.localDay) }
        }
        let fixedLifts = workouts.filter {
            $0.date >= yesterday && ($0.date >= now || $0.sets.contains(where: \.completed))
        }
        let plannedLifts = upcoming.filter { $0.kind == "strength" }
        let gymDays = activities.filter { $0.strength && $0.localDay >= yesterday }
        var legDays = Set(fixedLifts.filter { usesLegs($0.title, $0.sets.map(\.exercise)) }.map(\.date))
        legDays.formUnion(plannedLifts.filter { usesLegs($0.title, $0.sets.map(\.exercise)) }.map(\.date))
        legDays.formUnion(gymDays.filter { usesLegs($0.activityName) }.map(\.localDay))
        let fixedDays = Set(fixedLifts.map(\.date) + plannedLifts.map(\.date) + gymDays.map(\.localDay))
        let horizon = (index...(index + 6)).map(key)
        var busy = fixedDays.union(upcoming.map(\.date)).union(skipped)
        busy.formUnion(activities.filter { $0.localDay >= now }.map(\.localDay))
        let adjacent = { (day: String, days: Set<String>) -> Bool in
            guard let offset = horizon.firstIndex(of: day) else { return false }
            return days.contains(key(index + offset - 1)) || days.contains(key(index + offset + 1))
        }
        let forecastDays = Set(forecast.map(\.date))
        var slots = liftGoal == 0 ? 7 : max(0, liftGoal - lifts - reserved.count)
        var movedMissed = false
        for var lift in forecast.sorted(by: { $0.date < $1.date }) where lift.date >= now {
            let inWeek = week.contains(lift.date)
            guard (!inWeek || slots > 0), !skipped.contains(lift.date), !fixedDays.contains(lift.date) else { continue }
            let legs = usesLegs(lift.title, lift.exercises.map(\.exercise))
            let nearHardDay = legs && adjacent(lift.date, hardDays)
            let conflicts = busy.contains(lift.date) || nearHardDay
            let missed = inWeek && !movedMissed && missedLifts.contains { usesLegs($0) == legs }
            if conflicts || missed {
                // Only move a forecast, never a saved session. Avoid creating
                // new back-to-back lifts when changing the learned rotation.
                let otherDays = forecastDays.subtracting([lift.date]).union(fixedDays).union(suggestions.map(\.date))
                let open = horizon.filter { day in
                    week.contains(day) == inWeek && !busy.contains(day) && !otherDays.contains(day)
                        && !adjacent(day, otherDays) && (!legs || !adjacent(day, hardDays))
                }
                if let day = open.first, conflicts || day < lift.date {
                    lift.date = day
                    if missed { movedMissed = true }
                    let context = nearHardDay
                        ? "Moved to leave room around a longer or harder run. " : "Moved to an open training day. "
                    lift.reason = (missed ? "Adjusted after a missed lift. " : context) + lift.reason
                } else if conflicts {
                    continue
                }
            }
            if inWeek { slots -= 1 }
            suggestions.append(lift)
            busy.insert(lift.date)
            if legs { legDays.insert(lift.date) }
        }
        suggestions.sort { $0.date < $1.date }
        guard runGoal > 0 || mileGoal > 0 else { return }
        let unallocated = max(0, mileGoal - miles)
        let target = runGoal > 0 ? runGoal : min(7, Int(ceil(mileGoal / max(1, typical == 0 ? 3 : typical))))
        let left = max(0, target - runs - bookings.count)
        let unknown = bookings.filter { $0.plannedMiles == nil }.count
        let budget = max(0, unallocated - bookings.compactMap(\.plannedMiles).reduce(0,+))
        let share = budget / Double(max(1, left + unknown))
        if mileGoal > 0 && unallocated < 0.05 {
            return
        }
        if left == 0 || (mileGoal > 0 && budget < 0.05) {
            return
        }
        let candidates = (index..<7).filter { !busy.contains(keys[$0]) }
        let prior = Set(history.map(\.localDay)).union(runDays).union(upcoming.filter { $0.kind == "run" }.map(\.date))
        let frequency = (0..<7).map { i in (1...8).filter { prior.contains(key(i - 7 * $0)) }.count }
        let nearLegs = Set(candidates.filter { adjacent(keys[$0], legDays) })
        let nearHardRun = Set(candidates.filter { adjacent(keys[$0], hardDays) })
        let longest = profile.distances.last ?? (mileGoal > 0 ? mileGoal / Double(target) : 0)
        let skippedRun = plans.contains { $0.kind == "run" && $0.status == "skipped" && week.contains($0.date) }
        let easeBack = missedRun || load.elevated || skippedRun
        let cap = easeBack && typical > 0 ? typical : longest
        let longRun = share >= profile.longThreshold && cap >= profile.longThreshold
        // Score all possible subsets of this week's open days (at most 128).
        var best = [Int]()
        var high = Int.min
        for mask in 0..<(1 << candidates.count) where mask.nonzeroBitCount == min(left, candidates.count) {
            let days = candidates.indices.filter { mask & (1 << $0) != 0 }.map { candidates[$0] }
            var score = 0
            for i in days {
                score += frequency[i] * 3 - i
                if days.contains(i - 1) || prior.contains(key(i - 1)) { score -= 18 }
                if prior.contains(keys[i + 1]) { score -= 18 }
                if nearLegs.contains(i) { score -= longRun ? 100 : 10 }
                if nearHardRun.contains(i) { score -= 50 }
            }
            if score > high { best = days; high = score }
        }
        var remaining = budget
        var limited = false
        var hasLongRun = !hardDays.isDisjoint(with: week)
        for (n, i) in best.enumerated() {
            let closeToLift = nearLegs.contains(i)
            let easy = closeToLift || nearHardRun.contains(i) || easeBack || (longRun && hasLongRun)
            let limit = easy && typical > 0 ? min(cap, typical) : cap
            // Use the original share as a ceiling. A shorter run never forces
            // its miles onto a later run, even when only one day is still free.
            let raw = mileGoal > 0 ? min(share, limit, remaining / Double(left + unknown - n)) : typical
            let length = (raw * 10).rounded() / 10
            remaining = max(0, remaining - length)
            if share > limit + 0.05 { limited = true }
            let isLong = length >= profile.longThreshold
            if isLong { hasLongRun = true }
            var reasons = [frequency[i] > 0 ? "You ran on this weekday in \(frequency[i]) of the last 8 weeks." : "An open day in your schedule."]
            if missedRun { reasons.append("Adjusted after a missed run.") }
            else if skippedRun { reasons.append("Kept your skipped run day clear.") }
            if load.elevated { reasons.append("Your seven-day volume is above your usual range.") }
            if closeToLift { reasons.append("Keep it easy next to lower-body training.") }
            else if nearHardRun.contains(i) { reasons.append("Keep it easy next to a longer or harder run.") }
            else if isLong && !legDays.isEmpty { reasons.append("This longer run leaves a day between running and lower-body training.") }
            if length > 0 && typical > 0 {
                reasons.append(String(format: "Your typical run is %.1f mi.", typical))
            }
            let style = isLong ? "long run" : easy ? "easy run" : "run"
            let title = length > 0 ? String(format: "%.1f mi ", length) + style : "Run"
            routes[keys[i]] = Plan(date: keys[i], title: title, kind: "run", notes: reasons.joined(separator: " "))
        }
        if best.count < left {
            message = "Only \(best.count) of \(left) remaining runs fit on open days."
        } else if limited {
            message = "Run distances capped"
        } else if mileGoal > 0 {
            message = String(format: "%.1f mi left this week", unallocated)
        } else if typical == 0 {
            message = "Choose a run distance."
        }
    }
}

// A drag carries only a reference. Resolve it against current records on drop
// so a refresh during the gesture can't restore stale notes, status or sets.
enum ScheduledSession: Codable, Equatable {
    case plan(Int64, String)
    case lift(Int64, String)

    init?(_ plan: Plan) {
        guard plan.id > 0, plan.status == "planned" else { return nil }
        self = .plan(plan.id, plan.date)
    }

    init?(_ lift: Workout, activeID: Int64? = nil) {
        guard lift.id > 0, lift.id != activeID, lift.garminActivityId == nil, !lift.sets.contains(where: \.completed) else { return nil }
        self = .lift(lift.id, lift.date)
    }

    func moved(to date: String, plans: [Plan], workouts: [Workout], activeID: Int64? = nil) -> (path: String, body: any Encodable)? {
        switch self {
        case .plan(let id, let source):
            guard date != source, var plan = plans.first(where: { $0.id == id }),
                  ScheduledSession(plan) == self else { return nil }
            plan.date = date
            return ("plans/\(id)", plan)
        case .lift(let id, let source):
            guard date != source, var lift = workouts.first(where: { $0.id == id }),
                  ScheduledSession(lift, activeID: activeID) == self else { return nil }
            lift.date = date
            return ("workouts/\(id)", lift)
        }
    }
}

struct SpotlightDay: Identifiable {
    let date: Date
    var id: String { Day.key(date) }
    var workouts: [Workout] = []
    var plans: [Plan] = []
    var suggestion: Suggestion?
    var run: Plan?
    var completed = false
    var titles: [String] {
        let saved = workouts.map(\.title) + plans.map(\.title)
        return saved.isEmpty ? [suggestion?.title, run?.title].compactMap { $0 } : saved
    }
    var hasSession: Bool { !titles.isEmpty }
}

extension WorkoutSessions {
    // Use the rolling forecast window, including days beyond Sunday.
    func highlights(from start: Date, workouts: [Workout], plans: [Plan], activities: [Activity],
                    suggestions: [Suggestion], routes: [String: Plan]) -> [SpotlightDay] {
        let calendar = Calendar(identifier: .gregorian)
        let lifts = Dictionary(grouping: workouts, by: \.date)
        let imports = Dictionary(grouping: activities, by: \.localDay)
        let scheduled = Dictionary(grouping: plans, by: \.date)
        return (0..<7).compactMap { offset -> SpotlightDay? in
            guard let date = calendar.date(byAdding: .day, value: offset, to: start) else { return nil }
            var item = SpotlightDay(date: date)
            let key = item.id
            let sessions = lifts[key] ?? []
            let synced = imports[key] ?? []
            let saved = scheduled[key] ?? []
            item.workouts = sessions.filter {
                if offset == 0 { return canResume($0) }
                return !isFinished($0) && !$0.sets.isEmpty && !$0.sets.contains(where: \.completed)
            }
            if let index = item.workouts.firstIndex(where: { $0.id == activeID }) {
                let active = item.workouts.remove(at: index)
                item.workouts.insert(active, at: 0)
            }
            // Only suppress a specific linked plan. Another lift on the same
            // day is not evidence that this plan has been completed.
            item.plans = saved.filter { plan in
                plan.status == "planned" && !sessions.contains { $0.sourcePlanId == plan.id }
            }
            item.completed = sessions.contains { isFinished($0) || $0.sets.contains(where: \.completed) }
                || synced.contains { $0.strength || $0.running }
                || saved.contains { $0.status == "completed" }
            if !item.completed && !saved.contains(where: { $0.status == "skipped" }) {
                item.suggestion = suggestions.first { $0.date == key }
                item.run = routes[key]
            }
            return item
        }
    }


}

// Namespaces mirror internal/wearable. Keep original IDs on editable records.
extension Activity {
    var sourceName: String {
        switch id >> 51 {
        case 0: return "Garmin"
        case 1: return "Fitbit"
        case 2: return "WHOOP"
        default: return "Unknown"
        }
    }

    var syncLabel: String {
        sourceName == "Unknown" ? "Synced activity" : "Synced from " + sourceName
    }

    func represents(_ link: Int64?) -> Bool {
        guard let link else { return false }
        return id == link || alternateIDs?.contains(link) == true
    }

    func linked(to links: Set<Int64>) -> Bool {
        links.contains(id) || alternateIDs?.contains(where: links.contains) == true
    }
}

struct ImportPair: Identifiable {
    let first, second: Activity
    var id: String { "\(first.id)/\(second.id)" }
}

struct TrainingSchedule {
    var activities: [Activity]
    var plans: [Plan]

    init(activities: [Activity], plans: [Plan]) {
        self.activities = activities
        self.plans = []
        let indices = Dictionary(uniqueKeysWithValues: activities.indices.map { (activities[$0].id, $0) })
        let runs = Dictionary(grouping: activities.indices.filter { activities[$0].running }) {
            activities[$0].localDay
        }
        let candidates = Dictionary(grouping: plans.filter { $0.kind == "run" && $0.status != "skipped" }, by: \.date)
        for plan in plans {
            if let id = plan.matchedActivityId, let index = indices[id] {
                self.activities[index].runComparison = plan.runComparison
            } else if plan.matchedActivityId == nil, plan.kind == "run", plan.status != "skipped",
                      candidates[plan.date]?.count == 1, let day = runs[plan.date], day.count == 1 {
                // Go sees both recordings before device-local overlap choices.
                self.activities[day[0]].runComparison = Self.comparison(plan, activities[day[0]])
            } else {
                self.plans.append(plan)
            }
        }
    }

    private static func comparison(_ plan: Plan, _ run: Activity) -> String? {
        guard let target = plan.plannedMiles else { return nil }
        let label = String(format: "%g mi planned", target)
        let delta = run.miles - target
        guard let meters = run.distance, meters >= 0, abs(delta) >= 0.005 else { return label }
        return label + String(format: " · %+.2f mi", delta).replacingOccurrences(of: "-", with: "−")
    }
}

struct ImportReview {
    let all: [Activity]
    let pairs: [ImportPair]
    private var sourcePlans: [Plan]
    private(set) var schedule = TrainingSchedule(activities: [], plans: [])
    var counted: [Activity] { schedule.activities }

    mutating func removePlan(_ id: Int64) {
        sourcePlans.removeAll { $0.id == id }
        schedule.plans.removeAll { $0.id == id }
    }

    private(set) var decisions: [String: String]
    private static let key = "wearableOverlapChoices.v1"

    init(_ imports: [Activity], plans: [Plan] = [], defaults: UserDefaults = .standard) {
        all = imports
        decisions = defaults.dictionary(forKey: Self.key) as? [String: String] ?? [:]
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = TimeZone(secondsFromGMT: 0)
        parser.dateFormat = "yyyy-MM-dd HH:mm:ss"
        var days: [String: [(Activity, Date)]] = [:]
        var matches = [ImportPair]()
        for a in imports where a.id > 0 && a.sourceName != "Unknown" {
            guard let seconds = a.duration, seconds > 0,
                  !["", "unknown", "other"].contains(a.activityType.typeKey),
                  let start = parser.date(from: a.startTimeLocal.replacingOccurrences(of: "T", with: " ")) else { continue }
            for (b, time) in days[a.localDay] ?? [] {
                guard a.sourceName != b.sourceName, a.activityType == b.activityType,
                      abs(start.timeIntervalSince(time)) <= 120,
                      let duration = b.duration,
                      abs(seconds - duration) <= min(120, min(seconds, duration) * 0.05) else { continue }
                if let x = a.distance, let y = b.distance, abs(x - y) > min(x, y) * 0.05 { continue }
                matches.append(a.id < b.id ? ImportPair(first: a, second: b) : ImportPair(first: b, second: a))
            }
            days[a.localDay, default: []].append((a, start))
        }
        pairs = matches
        sourcePlans = plans
        apply()
    }

    var pending: [ImportPair] {
        let active = Set(counted.map(\.id))
        return pairs.filter { decisions[$0.id] == nil && active.contains($0.first.id) && active.contains($0.second.id) }
    }

    // A counted import can represent several providers, but cannot itself be excluded.
    func canChoose(_ winner: Activity, over loser: Activity) -> Bool {
        counted.contains { $0.id == winner.id } &&
        counted.contains { $0.id == loser.id && $0.alternateIDs == nil } &&
        !pairs.contains { decisions[$0.id] == "both" && ($0.first.id == loser.id || $0.second.id == loser.id) }
    }

    mutating func choose(_ choice: String?, for pair: ImportPair, defaults: UserDefaults = .standard) {
        decisions[pair.id] = choice
        defaults.set(decisions, forKey: Self.key)
        apply()
    }

    private mutating func apply() {
        var aliases = [Int64: [Int64]]()
        var omitted = Set<Int64>()
        for pair in pairs {
            guard let choice = decisions[pair.id], choice != "both" else { continue }
            let (winner, loser) = choice == String(pair.first.id) ? (pair.first, pair.second) : (pair.second, pair.first)
            guard choice == String(winner.id), !omitted.contains(winner.id), aliases[loser.id] == nil,
                  omitted.insert(loser.id).inserted else { continue }
            aliases[winner.id, default: []].append(loser.id)
        }
        let selected: [Activity] = all.compactMap { activity in
            guard !omitted.contains(activity.id) else { return nil }
            var result = activity
            result.alternateIDs = aliases[activity.id]
            return result
        }
        schedule = TrainingSchedule(activities: selected, plans: sourcePlans)
    }
}
