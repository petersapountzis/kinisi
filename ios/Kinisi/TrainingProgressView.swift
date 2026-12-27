import Foundation

struct ProgressWindow {
    let dates: [Date]
    let prior: String
    let start: String
    let end: String

    init(days: Int, offset: Int, today: Date = Date()) {
        let calendar = Calendar(identifier: .gregorian)
        let midnight = calendar.startOfDay(for: today)
        func date(_ shift: Int) -> Date {
            calendar.date(byAdding: .day, value: days * offset + shift, to: midnight) ?? midnight
        }
        dates = ((1 - days)...0).map(date)
        prior = Day.key(date(1 - 2 * days))
        start = Day.key(date(1 - days))
        end = Day.key(date(0))
    }
}

struct LiftPeak {
    let day: String
    let exercise: String
    let pounds: Double
    let reps: Int
    var estimate: Double { reps == 1 ? pounds : pounds * (1 + Double(reps) / 30) }
}

struct RunDay {
    var miles = 0.0
    var seconds = 0.0
    var weightedHR = 0.0
    var trackedSeconds = 0.0
    var pace: Double? { miles > 0 ? seconds / miles : nil }
    var bpm: Double? { trackedSeconds > 0 ? weightedHR / trackedSeconds : nil }

    mutating func include(_ activity: Activity) {
        guard let time = activity.duration, time > 0, activity.miles > 0 else { return }
        miles += activity.miles
        seconds += time
        if let hr = activity.averageHR, hr > 0 {
            weightedHR += time * hr
            trackedSeconds += time
        }
    }
}

struct ProgressTotals {
    var active = Set<String>()
    var lifted = Set<String>()
    var ran = Set<String>()
    var miles = 0.0
    var sets = 0
    var pounds = 0.0

    mutating func add(_ activity: Activity) {
        active.insert(activity.localDay)
        if activity.running {
            miles += activity.miles
            ran.insert(activity.localDay)
        }
        if activity.strength { lifted.insert(activity.localDay) }
    }

    mutating func add(_ day: String, set: LiftSet) {
        active.insert(day)
        lifted.insert(day)
        sets += 1
        pounds += set.volumePounds
    }
}

extension LiftSet {
    var pounds: Double { (weight ?? 0) * (unit == "kg" ? 2.20462262185 : 1) }
    var perHand: Bool {
        ["dumbbell bench press", "db bench", "db bench press", "dumbbell bench"].contains(exercise.lowercased())
    }
    var volumePounds: Double { pounds * Double(reps ?? 0) * (perHand ? 2 : 1) }
}

struct TrainingProgress {
    let window: ProgressWindow
    var current = ProgressTotals()
    var previous = ProgressTotals()
    var peaks: [String: [LiftPeak]] = [:]
    var records: [LiftPeak] = []
    var runs: [String: RunDay] = [:]
    var workouts: [Workout] = []

    init(window: ProgressWindow, workouts: [Workout], activities: [Activity]) {
        self.window = window
        for activity in activities where activity.localDay >= window.prior && activity.localDay <= window.end {
            if activity.localDay < window.start { previous.add(activity); continue }
            current.add(activity)
            if activity.running { runs[activity.localDay, default: RunDay()].include(activity) }
        }

        // Compare each day's best against the entire earlier history, even
        // when an athlete is looking at a single week.
        var best: [String: [String: LiftPeak]] = [:]
        for workout in workouts where workout.date <= window.end {
            let day = workout.date
            let rehab = ["rehab", "therapy", "physio"].contains { workout.title.lowercased().contains($0) }
            if day >= window.start { self.workouts.append(workout) }
            for set in workout.sets where set.completed {
                if day >= window.start { current.add(day, set: set) }
                else if day >= window.prior { previous.add(day, set: set) }
                guard !rehab, let reps = set.reps, (1...12).contains(reps), set.pounds > 0 else { continue }
                let name = set.exercise
                let key = name.lowercased()
                let lift = LiftPeak(day: day, exercise: name, pounds: set.pounds, reps: reps)
                if lift.estimate > (best[key]?[day]?.estimate ?? 0) {
                    best[key, default: [:]][day] = lift
                }
            }
        }
        for (_, days) in best {
            var high = 0.0
            let ordered = days.values.sorted { $0.day < $1.day }
            guard let name = ordered.last?.exercise else { continue }
            for peak in ordered {
                if peak.day >= window.start {
                    peaks[name, default: []].append(peak)
                    if high > 0 && peak.estimate > high + 0.001 { records.append(peak) }
                }
                high = max(high, peak.estimate)
            }
        }
        records.sort { $0.day == $1.day ? $0.exercise < $1.exercise : $0.day > $1.day }
    }
}

#if canImport(UIKit)
import SwiftUI
import Charts

private enum ProgressPeriod: Int, CaseIterable {
    case week = 7, month = 30, year = 365
    var title: String {
        switch self {
        case .week: "Week"
        case .month: "Month"
        case .year: "Year"
        }
    }
}

private struct TrendSample: Identifiable {
    let date: Date
    let value: Double
    var id: Date { date }
}

private func decimal(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(0...1)))
}

private func paceText(_ value: Double) -> String {
    let seconds = Int(value.rounded())
    return String(format: "%d:%02d", seconds / 60, seconds % 60)
}

private struct TrendLine: View {
    let points: [TrendSample]
    let dates: [Date]
    let title: String
    let color: Color
    var isPace = false
    @Binding var selection: Date?

    private var minimum: Double {
        let low = points.map(\.value).min() ?? 0
        let spread = (points.map(\.value).max() ?? low) - low
        return max(0, low - max(3, spread * 0.15))
    }

    var body: some View {
        let floor = minimum
        let high = points.map(\.value).max() ?? 1
        let ceiling = high + max(3, (high - floor) * 0.15)
        let focus = selection.flatMap { date in points.first { $0.date == date } }
        Chart {
            ForEach(points) { point in
                AreaMark(x: .value("Day", point.date), yStart: .value("Baseline", floor), yEnd: .value(title, point.value))
                    .foregroundStyle(LinearGradient(colors: [color.opacity(0.23), color.opacity(0.01)],
                                                    startPoint: .top, endPoint: .bottom))
                    .accessibilityHidden(true)
                LineMark(x: .value("Day", point.date), y: .value(title, point.value))
                    .foregroundStyle(color).lineStyle(StrokeStyle(lineWidth: 2.2, lineJoin: .round))
                if points.count <= 30 {
                    PointMark(x: .value("Day", point.date), y: .value(title, point.value))
                        .symbolSize(26).foregroundStyle(color)
                }
            }
            if let date = selection {
                RuleMark(x: .value("Selected day", date))
                    .foregroundStyle(Color.muted.opacity(0.45))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
            if let active = selection == nil ? points.last : focus {
                PointMark(x: .value("Day", active.date), y: .value(title, active.value))
                    .symbolSize(90).foregroundStyle(color)
            }
        }
        .chartXScale(domain: dates[0]...dates[dates.count - 1], range: .plotDimension(startPadding: 6, endPadding: 6))
        .chartYScale(domain: floor...ceiling)
        .chartXAxis {
            AxisMarks(values: [dates[0], dates[dates.count / 2], dates[dates.count - 1]]) { value in
                AxisValueLabel(format: .dateTime.month(.abbreviated).day(),
                               anchor: value.index == 0 ? .topLeading : value.index == 2 ? .topTrailing : .top)
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { axis in
                AxisGridLine(stroke: StrokeStyle(dash: [3, 4]))
                AxisValueLabel {
                    if let value = axis.as(Double.self) {
                        Text(isPace ? paceText(value) : decimal(value)).font(.caption2.monospacedDigit())
                            .frame(width: 44, alignment: .trailing)
                    }
                }
            }
        }
        .chartXSelection(value: $selection)
    }
}

private struct StrengthTrend: View {
    let data: TrainingProgress
    @State private var chosen = ""
    @State private var cursor: Date?

    private var exerciseNames: [String] {
        var names = Dictionary(uniqueKeysWithValues: data.peaks.keys.map { ($0.lowercased(), $0) })
        for workout in data.workouts {
            for set in workout.sets where set.completed {
                let key = set.exercise.lowercased()
                if names[key] == nil { names[key] = set.exercise }
            }
        }
        return names.values.sorted()
    }

    private var mostFrequent: String {
        data.peaks.keys.sorted {
            let a = data.peaks[$0]?.count ?? 0, b = data.peaks[$1]?.count ?? 0
            return a == b ? $0 < $1 : a > b
        }.first ?? ""
    }

    var body: some View {
        let names = exerciseNames
        let exercise = names.contains(chosen) ? chosen : (data.peaks.isEmpty ? names.first ?? "" : mostFrequent)
        let peaks = data.peaks[exercise] ?? []
        let points = peaks.compactMap { peak in
            Day.formatter.date(from: peak.day).map { TrendSample(date: $0, value: peak.estimate) }
        }
        let focus = cursor ?? data.window.dates.last ?? Date()
        let point = points.min { abs($0.date.timeIntervalSince(focus)) < abs($1.date.timeIntervalSince(focus)) }
        VStack(alignment: .leading, spacing: 10) {
            if !exercise.isEmpty {
                Menu {
                    Picker("Exercise", selection: Binding(get: { exercise }, set: { chosen = $0; cursor = nil })) {
                        ForEach(names, id: \.self) { Text($0) }
                    }
                } label: {
                    HStack {
                        Text(exercise).multilineTextAlignment(.leading)
                        Image(systemName: "chevron.up.chevron.down").font(.caption)
                    }.font(.headline).foregroundStyle(Color.iris).frame(minHeight: 36)
                }
            }
            if let point, let peak = peaks.first(where: { $0.day == Day.key(point.date) }) {
                Text((peak.reps == 1 ? "Single" : "Epley estimate") + (LiftSet(exercise: exercise).perHand ? " · per hand" : ""))
                    .font(.caption).foregroundStyle(Color.muted)
                Text("\(decimal(peak.estimate)) lb").font(.largeTitle.bold().monospacedDigit()).tracking(-1)
                    .contentTransition(.numericText())
                Text("\(point.date.formatted(date: .abbreviated, time: .omitted)) · \(decimal(peak.pounds)) lb × \(peak.reps)")
                    .font(.subheadline).foregroundStyle(Color.muted)
                TrendLine(points: points, dates: data.window.dates, title: "Estimated max in pounds",
                          color: .iris, selection: snapped(points, cursor: $cursor)).frame(height: 164)
            } else {
                Text("No estimate yet.")
                    .font(.subheadline).foregroundStyle(Color.muted)
            }
            if !exercise.isEmpty {
                DisclosureGroup("Next lift") {
                    NextLiftInsight(exercise: exercise).padding(.vertical, 8)
                }.font(.subheadline.weight(.medium)).padding(.top, 8)
            }
        }.sensoryFeedback(.selection, trigger: chosen)
        .onChange(of: data.window.start) { _, _ in cursor = nil }
    }
}

// Both running charts snap to the same day, including days without a
// heart-rate sample. Never borrow a reading from an adjacent run.
private func snapped(_ points: [TrendSample], cursor: Binding<Date?>) -> Binding<Date?> {
    Binding(get: { cursor.wrappedValue }, set: { date in
        guard let date else { cursor.wrappedValue = nil; return }
        cursor.wrappedValue = points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }?.date
    })
}

private struct RunningTrend: View {
    let data: TrainingProgress
    @State private var cursor: Date?

    private func series(_ field: KeyPath<RunDay, Double?>) -> [TrendSample] {
        data.window.dates.compactMap { date in
            guard let value = data.runs[Day.key(date)]?[keyPath: field] else { return nil }
            return TrendSample(date: date, value: value)
        }
    }

    var body: some View {
        let pace = series(\.pace), hr = series(\.bpm)
        let date = cursor ?? pace.last?.date
        VStack(alignment: .leading, spacing: 12) {
            if let date, let run = data.runs[Day.key(date)], let speed = run.pace {
                Text("\(date.formatted(date: .abbreviated, time: .omitted)) · \(decimal(run.miles)) mi")
                    .font(.subheadline).foregroundStyle(Color.muted)
                Text("\(paceText(speed)) /mi").font(.title2.bold().monospacedDigit()).foregroundStyle(Color.gold)
                TrendLine(points: pace, dates: data.window.dates, title: "Pace in seconds per mile", color: .gold,
                          isPace: true, selection: snapped(pace, cursor: $cursor)).frame(height: 114)
                if !hr.isEmpty {
                    Text((run.bpm.map { String(Int($0.rounded())) } ?? "—") + " bpm")
                        .font(.title2.bold().monospacedDigit()).foregroundStyle(Color.iris)
                    TrendLine(points: hr, dates: data.window.dates, title: "Heart rate in bpm", color: .iris,
                              selection: snapped(pace, cursor: $cursor)).frame(height: 114)
                }
            } else {
                Text("Runs with recorded distance and duration will appear here.").font(.subheadline).foregroundStyle(Color.muted)
            }
        }
    }
}

private struct ConsistencyGrid: View {
    let data: TrainingProgress
    @State private var selected: Int?

    private func description(_ index: Int) -> String {
        let date = data.window.dates[index]
        let key = Day.key(date)
        var kinds: [String] = []
        if data.current.lifted.contains(key) { kinds.append("Strength") }
        if data.current.ran.contains(key) { kinds.append("Run") }
        if kinds.isEmpty { kinds.append(data.current.active.contains(key) ? "Other activity" : "No activity") }
        return date.formatted(date: .abbreviated, time: .omitted) + " · " + kinds.joined(separator: " + ")
    }

    var body: some View {
        let dates = data.window.dates
        let year = dates.count > 31
        let columns = year ? 53 : 7
        let rows = year ? 7 : (dates.count + 6) / 7
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Consistency").font(.headline)
                Spacer()
                Text("\(data.current.active.count) active days").font(.subheadline.monospacedDigit())
            }
            HStack(spacing: 12) {
                Label("Strength", systemImage: "circle.fill").foregroundStyle(Color.iris)
                Label("Run", systemImage: "circle.fill").foregroundStyle(Color.gold)
                Label("Other", systemImage: "circle.fill").foregroundStyle(Color.muted)
            }.font(.caption)
            GeometryReader { proxy in
                let dx = proxy.size.width / CGFloat(columns)
                let dy = proxy.size.height / CGFloat(rows)
                Canvas { context, _ in
                    for (i, date) in dates.enumerated() {
                        let key = Day.key(date)
                        let rect = CGRect(x: CGFloat(year ? i / 7 : i % 7) * dx,
                                          y: CGFloat(year ? i % 7 : i / 7) * dy,
                                          width: dx, height: dy).insetBy(dx: year ? 0.5 : 2, dy: year ? 0.5 : 2)
                        let cell = Path(roundedRect: rect, cornerRadius: year ? 1 : 8)
                        let lift = data.current.lifted.contains(key), run = data.current.ran.contains(key)
                        let base: Color = data.current.active.contains(key) ? .muted : .panel
                        context.fill(cell, with: .color(lift ? .iris : run ? .gold : base))
                        if lift && run {
                            var half = context
                            half.clip(to: cell)
                            half.fill(Path(CGRect(x: rect.midX, y: rect.minY, width: rect.width / 2,
                                                  height: rect.height)), with: .color(.gold))
                        }
                        if !year {
                            let color: Color = data.current.active.contains(key) ? .paper : .muted
                            context.draw(Text(date, format: .dateTime.day()).font(.caption.bold()).foregroundColor(color),
                                         at: CGPoint(x: rect.midX, y: rect.midY))
                        }
                        if selected == i { context.stroke(cell, with: .color(.ink), lineWidth: 1.5) }
                    }
                }.contentShape(Rectangle()).onTapGesture { point in
                    let col = min(columns - 1, max(0, Int(point.x / dx)))
                    let row = min(rows - 1, max(0, Int(point.y / dy)))
                    let index = year ? col * 7 + row : row * 7 + col
                    if dates.indices.contains(index) { selected = selected == index ? nil : index }
                }
            }
            .frame(height: CGFloat(rows * (year ? 10 : 34)))
            .accessibilityElement()
            .accessibilityLabel("Daily training")
            .accessibilityValue(description(selected ?? dates.count - 1))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: selected = min(dates.count - 1, (selected ?? -1) + 1)
                case .decrement: selected = max(0, (selected ?? dates.count) - 1)
                @unknown default: break
                }
            }
            if let selected { Text(description(selected)).font(.caption).foregroundStyle(Color.muted) }
        }
    }
}

struct TrainingProgressView: View {
    @EnvironmentObject private var store: KinisiStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private enum Focus: String, CaseIterable { case strength = "Strength", running = "Running", overview = "Overview" }
    @State private var focus = Focus.strength
    @State private var period = ProgressPeriod.month
    @State private var offset = 0

    private func stat(_ label: String, _ current: Double, _ previous: Double, color: Color) -> some View {
        let delta = current - previous
        return VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(Color.muted)
            Text(decimal(current)).font(.title3.bold()).foregroundStyle(color).contentTransition(.numericText())
            Text(abs(delta) < 0.05 ? "0" : (delta > 0 ? "+" : "") + decimal(delta)).font(.caption).foregroundStyle(Color.muted)
        }
        .lineLimit(1).minimumScaleFactor(0.65).monospacedDigit()
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func header(_ data: TrainingProgress) -> some View {
        let days = data.window.dates
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Progress").font(.title.bold()).tracking(-1)
                Spacer()
                Menu {
                    Picker("Period", selection: $period) {
                        ForEach(ProgressPeriod.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(period.title)
                        Image(systemName: "chevron.down").font(.caption2.bold())
                    }.font(.subheadline.weight(.medium)).frame(minHeight: 44)
                }.onChange(of: period) { _, _ in offset = 0 }
            }
            Picker("Focus", selection: $focus) {
                ForEach(Focus.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            HStack {
                Text(days[0]..<days[days.count - 1].addingTimeInterval(1), format: .interval.month().day().year())
                    .font(.subheadline.weight(.medium))
                Spacer()
                if offset != 0 { Button("Today") { offset = 0 }.font(.subheadline) }
                Button { offset -= 1 } label: {
                    Image(systemName: "chevron.left").frame(width: 38, height: 44)
                }.accessibilityLabel("Previous period")
                Button { offset += 1 } label: {
                    Image(systemName: "chevron.right").frame(width: 38, height: 44)
                }.disabled(offset == 0).accessibilityLabel("Next period")
            }
        }
    }

    private func overview(_ data: TrainingProgress) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                stat("Lb lifted", data.current.pounds.rounded(), data.previous.pounds.rounded(), color: .iris)
                stat("Sets", Double(data.current.sets), Double(data.previous.sets), color: .ink)
                stat("Miles run", data.current.miles, data.previous.miles, color: .gold)
            }
            Text("vs. previous \(period.rawValue) days").font(.caption).foregroundStyle(Color.muted)
            NavigationLink {
                TrainingReport(dates: data.window.dates, week: nil)
            } label: {
                Label("Training report", systemImage: "chart.bar")
                Spacer()
                Image(systemName: "chevron.right").font(.caption)
            }
            ConsistencyGrid(data: data).id(data.window.start)
            DisclosureGroup("Muscle targets") {
                progressAnatomy(data.workouts, exercises: store.exercises).id(data.window.start)
            }
        }
    }

    private func records(_ data: TrainingProgress) -> some View {
        DisclosureGroup {
            ForEach(Array(data.records.enumerated()), id: \.offset) { _, peak in
                recordRow(peak).padding(.vertical, 6)
            }
        } label: {
            HStack {
                Text("Personal records")
                Spacer()
                Text(String(data.records.count)).foregroundStyle(Color.gold)
            }
        }.font(.subheadline.weight(.medium))
    }

    private func recordRow(_ peak: LiftPeak) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(peak.exercise).font(.subheadline.bold())
                Text("\(peak.day) · \(decimal(peak.pounds)) lb × \(peak.reps)").font(.caption).foregroundStyle(Color.muted)
            }
            Spacer()
            Text("\(decimal(peak.estimate)) lb").font(.headline.monospacedDigit())
        }
    }

    var body: some View {
        let window = ProgressWindow(days: period.rawValue, offset: offset)
        let data = TrainingProgress(window: window, workouts: store.workouts, activities: store.activities)
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header(data)
                switch focus {
                case .strength:
                    StrengthTrend(data: data)
                    if !data.records.isEmpty { records(data) }
                case .running:
                    RunningTrend(data: data).id(window.start)
                case .overview:
                    overview(data)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.19), value: window.start)
            .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 36)
        }
        .foregroundStyle(Color.ink).background(Color.paper)
        .safeAreaInset(edge: .top, spacing: 0) { RestBanner() }
        .sensoryFeedback(.selection, trigger: window.start)
    }
}
#endif
