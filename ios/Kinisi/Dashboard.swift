import SwiftUI

// The bundled Body Muscles drawing only uses move, line, cubic and close commands.
// Parse once in model coordinates so painting, hover and taps share one path.
private struct AnatomyPart: Decodable {
    let id: String
    let name: String
    let path: Path
    var zone: String {
        for suffix in ["-left", "-right"] where id.hasSuffix(suffix) {
            return String(id.dropLast(suffix.count))
        }
        return id
    }

    enum CodingKeys: String, CodingKey { case id, name, path }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(String.self, forKey: .id)
        name = try fields.decode(String.self, forKey: .name)
        let scanner = Scanner(string: try fields.decode(String.self, forKey: .path))
        scanner.locale = Locale(identifier: "en_US_POSIX")
        scanner.charactersToBeSkipped = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ","))
        let invalid = DecodingError.dataCorruptedError(forKey: .path, in: fields, debugDescription: "Invalid anatomy outline")
        var drawing = Path()
        var op = ""
        func number() throws -> CGFloat {
            guard let n = scanner.scanDouble() else { throw invalid }
            return CGFloat(n)
        }
        while !scanner.isAtEnd {
            if let token = scanner.scanCharacters(from: .letters) { op = token }
            let base = drawing.currentPoint ?? .zero
            let origin = op == op.lowercased() ? base : .zero
            func point() throws -> CGPoint {
                try CGPoint(x: origin.x + number(), y: origin.y + number())
            }
            switch op {
            case "m", "M":
                drawing.move(to: try point())
                op = op == "m" ? "l" : "L"
            case "l", "L": drawing.addLine(to: try point())
            case "h": drawing.addLine(to: CGPoint(x: base.x + (try number()), y: base.y))
            case "v": drawing.addLine(to: CGPoint(x: base.x, y: base.y + (try number())))
            case "c":
                let a = try point(), b = try point()
                drawing.addCurve(to: try point(), control1: a, control2: b)
            case "z", "Z": drawing.closeSubpath(); op = ""
            default: throw invalid
            }
        }
        path = drawing
    }
}

private struct AnatomyDrawing: Decodable {
    let front: [AnatomyPart]
    let back: [AnatomyPart]

    static let shared: AnatomyDrawing? = {
        guard let url = Bundle.main.url(forResource: "body-map", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(AnatomyDrawing.self, from: data)
    }()
}

private let mappedZones: [String: [String]] = [
    "chest": ["chest-upper", "chest-lower"],
    "pectoralis_major": ["chest-upper", "chest-lower"],
    "pecs_clavicular": ["chest-upper"],
    "pecs_sternocostal": ["chest-lower"],
    "serratus_anterior": ["serratus-anterior"],
    "back": ["lats-upper", "lats-mid", "lats-lower", "traps-upper", "traps-mid", "traps-lower"],
    "latissimus_dorsi": ["lats-upper", "lats-mid", "lats-lower"],
    "trapezius": ["traps-upper", "traps-mid", "traps-lower"],
    "traps_upper": ["traps-upper"],
    "traps_middle": ["traps-mid"],
    "traps_lower": ["traps-lower"],
    "lower_back": ["lower-back-erectors", "lower-back-ql"],
    "erector_spinae": ["lower-back-erectors"],
    "quadratus_lumborum": ["lower-back-ql"],
    "shoulders": ["shoulder-front", "shoulder-side", "deltoid-rear"],
    "deltoid": ["shoulder-front", "shoulder-side", "deltoid-rear"],
    "delt_anterior": ["shoulder-front"],
    "delt_lateral": ["shoulder-side"],
    "delt_posterior": ["deltoid-rear"],
    "biceps": ["biceps"],
    "biceps_brachii": ["biceps"],
    "biceps_long_head": ["biceps"],
    "biceps_short_head": ["biceps"],
    "brachialis": ["biceps"],
    "triceps": ["triceps-long", "triceps-lateral"],
    "triceps_brachii": ["triceps-long", "triceps-lateral"],
    "triceps_long_head": ["triceps-long"],
    "triceps_lateral_head": ["triceps-lateral"],
    "forearms": ["forearm", "forearm-flexors", "forearm-extensors"],
    "brachioradialis": ["forearm"],
    "wrist_flexors": ["forearm-flexors"],
    "wrist_extensors": ["forearm-extensors"],
    "abs": ["abs-upper", "abs-lower", "obliques"],
    "rectus_abdominis": ["abs-upper", "abs-lower"],
    "obliques": ["obliques"],
    "obliques_external": ["obliques"],
    "hip_flexors": ["hip-flexor"],
    "glutes": ["gluteus-maximus", "gluteus-medius"],
    "gluteus_maximus": ["gluteus-maximus"],
    "gluteus_medius": ["gluteus-medius"],
    "quads": ["quads"],
    "quadriceps": ["quads"],
    "rectus_femoris": ["quads"],
    "vastus_lateralis": ["quads"],
    "vastus_medialis": ["quads"],
    "vastus_intermedius": ["quads"],
    "hamstrings": ["hamstrings-medial", "hamstrings-lateral"],
    "hamstring_complex": ["hamstrings-medial", "hamstrings-lateral"],
    "biceps_femoris": ["hamstrings-lateral"],
    "semitendinosus": ["hamstrings-medial"],
    "semimembranosus": ["hamstrings-medial"],
    "adductors": ["adductors"],
    "hip_adductors": ["adductors"],
    "calves": ["calves-gastroc-medial", "calves-gastroc-lateral", "calves-soleus"],
    "gastrocnemius": ["calves-gastroc-medial", "calves-gastroc-lateral"],
    "soleus": ["calves-soleus"],
    "tibialis_anterior": ["tibialis-anterior"],
    "neck": ["neck", "nape"],
    "neck_flexors": ["neck"],
    "neck_extensors": ["nape"],
]

private struct TargetCount: Identifiable {
    let id: String
    let name: String
    var count: Int
    var zones: [String] { mappedZones[id] ?? [] }
    var summary: String { "\(name) · \(count) \(count == 1 ? "set" : "sets")" }
}

private let customTargets: [String: String] = [
    "lat pulldown": "latissimus_dorsi", "incline dumbbell bench press": "pecs_clavicular",
    "triceps extension": "triceps_brachii", "seated triceps extension": "triceps_brachii",
    "single-leg lying curl": "hamstring_complex", "kneeling shoulder press": "delt_anterior",
    "cable fly": "pectoralis_major", "barbell row": "back", "single-arm row": "back",
    "single-arm low row": "back", "chest-supported row": "back"
]

private struct Anatomy: View {
    var counts: [TargetCount]
    var unclassified: Int
    @State private var pinned: String?
    @State private var hover: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var active: String? { hover ?? pinned }
    private var matching: [TargetCount] {
        guard let active else { return [] }
        return counts.filter { $0.zones.contains(active) }
    }
    private var description: String {
        guard let active else { return counts.isEmpty ? "No mapped sets" : "Tap a muscle to see its sets" }
        if matching.isEmpty {
            return active.replacingOccurrences(of: "-", with: " ").capitalized + " · 0 mapped sets"
        }
        return matching.map(\.summary).joined(separator: " / ")
    }

    private func diagram(_ parts: [AnatomyPart], x: CGFloat, title: String) -> some View {
        let scale: CGFloat = 2.45
        let transform = CGAffineTransform(scaleX: scale, y: scale).translatedBy(x: -x, y: 0)
        let zones = Set(counts.flatMap(\.zones))
        let highlighted = Set(matching.flatMap(\.zones))
        func hit(_ point: CGPoint) -> String? {
            let local = point.applying(transform.inverted())
            return parts.last { $0.path.contains(local) }?.zone
        }
        return VStack {
            Canvas { context, _ in
                context.concatenate(transform)
                for region in parts {
                    let selected = active == region.zone || highlighted.contains(region.zone)
                    let color: Color = selected ? .ink : zones.contains(region.zone) && highlighted.isEmpty ? .iris : .muted.opacity(0.35)
                    context.fill(region.path, with: .color(color))
                    context.stroke(region.path, with: .color(.paper), lineWidth: 0.16)
                }
            }
            .frame(width: 35 * scale, height: 93 * scale)
            .contentShape(Rectangle())
            .onTapGesture { point in
                let zone = hit(point)
                pinned = pinned == zone ? nil : zone
            }
            .onContinuousHover { phase in
                if case .active(let point) = phase { hover = hit(point) }
                else { hover = nil }
            }
            Text(title).font(.caption).foregroundStyle(Color.muted)
        }
        .accessibilityHidden(true)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Estimated muscle targets").font(.headline)
            if let drawing = AnatomyDrawing.shared {
                HStack(spacing: 44) {
                    diagram(drawing.front, x: 0, title: "Front")
                    diagram(drawing.back, x: 37, title: "Back")
                }.frame(maxWidth: .infinity)
                Text(description)
                    .font(.subheadline.weight(.medium))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 26)
                    .contentTransition(.opacity)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.17), value: description)
            }
            if unclassified > 0 {
                Text("\(unclassified) \(unclassified == 1 ? "set has" : "sets have") no muscle targets.")
                    .font(.caption).foregroundStyle(Color.muted)
            }
            DisclosureGroup("Target details") {
                ForEach(counts) { item in
                    HStack {
                        Text(item.name)
                        Spacer()
                        Text("\(item.count) \(item.count == 1 ? "set" : "sets")").monospacedDigit()
                    }
                    .foregroundStyle(Color.ink).padding(.vertical, 5)
                }
                Link("Body Muscles · Apache 2.0", destination: URL(string: "https://github.com/vulovix/body-muscles")!)
            }.font(.subheadline).tint(.iris)
        }
    }
}

private enum LocalDay {
    static var calendar: Calendar { Calendar(identifier: .gregorian) }
    static func dates(_ mode: DashboardMode, _ offset: Int) -> [Date] {
        let today = calendar.startOfDay(for: Date())
        let start: Date
        var n = 7
        switch mode {
        case .week:
            let distance = (calendar.component(.weekday, from: today) + 5) % 7
            start = calendar.date(byAdding: .day, value: 7 * offset - distance, to: today) ?? today
        case .month:
            let base = calendar.dateInterval(of: .month, for: today)?.start ?? today
            start = calendar.date(byAdding: .month, value: offset, to: base) ?? today
            n = calendar.range(of: .day, in: .month, for: start)?.count ?? 30
        case .forecast: start = today
        }
        return (0..<n).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }
}

private extension Activity {
    var running: Bool { activityType.typeKey.lowercased().contains("run") }
    var strength: Bool { ["strength_training", "fitness_equipment"].contains(activityType.typeKey) }
    var detail: String {
        var labels: [String] = []
        if let distance, distance > 0, !strength {
            labels.append(String(format: "%.2f mi", distance / 1609.344))
            if running, let duration, duration > 0 {
                let pace = Int((duration * 1609.344 / distance).rounded())
                labels.append(String(format: "%d:%02d /mi", pace / 60, pace % 60))
            }
        }
        if let duration { labels.append("\(Int((duration/60).rounded())) min") }
        if let averageHR { labels.append("\(Int(averageHR.rounded())) bpm") }
        return labels.joined(separator: " · ")
    }
}

private struct TrainingDay: Identifiable {
    let date: Date
    let workouts: [Workout]
    let plans: [Plan]
    let activities: [Activity]
    let draft: Suggestion?
    var id: String { Day.key(date) }
    var total: Double { activities.compactMap(\.duration).reduce(0, +) }
    var run: Double { activities.filter(\.running).compactMap(\.duration).reduce(0, +) }
    var lift: Double { activities.filter(\.strength).compactMap(\.duration).reduce(0, +) }
    var empty: Bool { workouts.isEmpty && plans.isEmpty && activities.isEmpty && draft == nil }
}

private struct TrainingSummary {
    var days: [TrainingDay]
    var completed: [LiftSet] { days.flatMap(\.workouts).flatMap(\.sets).filter(\.completed) }
    var time: String {
        let values = days.flatMap(\.activities).compactMap(\.duration)
        guard !values.isEmpty else { return "—" }
        let n = Int((values.reduce(0,+)/60).rounded())
        return n >= 60 ? "\(n / 60)h \(n % 60)m" : "\(n)m"
    }
    var distance: String {
        let meters = days.flatMap(\.activities).filter(\.running).compactMap(\.distance)
        return meters.isEmpty ? "—" : String(format: "%.1f", meters.reduce(0,+) / 1609.344)
    }
    var volume: String {
        let perHand = ["dumbbell bench press", "db bench", "db bench press", "dumbbell bench"]
        var pounds: Double = 0
        for row in completed {
            let factor = row.unit == "kg" ? 2.20462262185 : 1
            let both = perHand.contains(row.exercise.lowercased()) ? 2.0 : 1.0
            pounds += Double(row.reps ?? 0) * (row.weight ?? 0) * factor * both
        }
        return Int(pounds.rounded()).formatted()
    }

    func anatomy(_ library: [Exercise]) -> Anatomy {
        let index = Dictionary(uniqueKeysWithValues: library.map { ($0.id, $0) })
        var results: [String: TargetCount] = [:]
        var unknown = 0
        for row in completed {
            var found: [String: String] = [:]
            if let id = row.exerciseId, let exercise = index[id] {
                for muscle in exercise.muscles where muscle.role == "primary" {
                    found[muscle.id] = muscle.name
                }
            } else if let id = customTargets[row.exercise.lowercased()] {
                found[id] = id.replacingOccurrences(of: "_", with: " ").capitalized
            }
            if found.isEmpty { unknown += 1 }
            for (key, name) in found {
                results[key, default: TargetCount(id: key, name: name, count: 0)].count += 1
            }
        }
        let ordered = results.values.sorted { a, b in a.count == b.count ? a.name < b.name : a.count > b.count }
        return Anatomy(counts: ordered, unclassified: unknown)
    }
}

struct Dashboard: View {
    let mode: DashboardMode
    @EnvironmentObject private var store: KinisiStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var offset = 0
    @State private var selection: String?

    private var period: [TrainingDay] {
        LocalDay.dates(mode, offset).map { date in
            let key = Day.key(date)
            return TrainingDay(date: date,
                workouts: store.workouts.filter { $0.date == key },
                plans: store.plans.filter { $0.date == key },
                activities: store.activities.filter { $0.startTimeLocal.hasPrefix(key) },
                draft: mode == .month ? nil : store.suggestions.first { $0.date == key })
        }
    }

    private var title: String {
        switch mode {
        case .week: return offset == 0 ? "This week" : "Week view"
        case .month: return "Monthly history"
        case .forecast: return "Next seven days"
        }
    }

    private func shift(to newOffset: Int) {
        selection = nil
        offset = newOffset
    }

    private func periodNav(_ days: [TrainingDay]) -> some View {
        HStack(spacing: 0) {
            if mode != .forecast {
                Button { shift(to: offset - 1) } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44)
                }.accessibilityLabel("Previous period")
            }
            if let first = days.first?.date, let last = days.last?.date {
                if mode == .month {
                    Text(first, format: .dateTime.month(.wide).year())
                } else {
                    Text(first..<last.addingTimeInterval(1), format: .interval.month().day().year())
                }
            }
            if mode != .forecast {
                Button { shift(to: offset + 1) } label: {
                    Image(systemName: "chevron.right").frame(width: 44, height: 44)
                }.accessibilityLabel("Next period")
                Spacer()
                Button("Today") { shift(to: 0) }.foregroundStyle(Color.iris)
                    .frame(minHeight: 44)
            }
        }.font(.subheadline.weight(.medium)).foregroundStyle(Color.muted)
    }

    private func metric(_ value: String, label: String, color: Color = .ink) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(.title2.bold()).monospacedDigit().foregroundStyle(color)
                .lineLimit(1).minimumScaleFactor(0.55).contentTransition(.numericText())
            Text(label).font(.caption).foregroundStyle(Color.muted)
        }.accessibilityElement(children: .combine)
    }

    private func totals(_ summary: TrainingSummary) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            metric(summary.time, label: "Time")
            Spacer(minLength: 0)
            metric(summary.distance, label: "Miles run", color: .gold)
            Spacer(minLength: 0)
            metric(summary.volume, label: "Lb lifted", color: .iris)
            Spacer(minLength: 0)
            metric(String(summary.completed.count), label: "Sets")
        }
    }

    private func chart(_ days: [TrainingDay]) -> some View {
        let peak = max(days.map(\.total).max() ?? 0, 1)
        return VStack(spacing: 6) {
            HStack {
                Text("Minutes")
                Spacer()
                Circle().fill(Color.gold).frame(width: 7, height: 7)
                Text("Run")
                Circle().fill(Color.iris).frame(width: 7, height: 7)
                Text("Strength")
                if days.contains(where: { $0.total > $0.run + $0.lift + 0.01 }) {
                    Circle().fill(Color.muted).frame(width: 7, height: 7)
                    Text("Other")
                }
            }.font(.caption).foregroundStyle(Color.muted)
            HStack(spacing: 0) {
                ForEach(days) { day in
                    Button {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                            selection = selection == day.id ? nil : day.id
                        }
                    } label: {
                        DayColumn(day: day, peak: peak, selection: selection)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(day.date.formatted(.dateTime.weekday(.wide).month().day()))
                    .accessibilityValue(day.total > 0 ? "\(Int((day.total/60).rounded())) minutes" : "No time logged")
                    .accessibilityAddTraits(selection == day.id ? .isSelected : [])
                }
            }
        }
    }

    private func session(_ name: String, detail: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Capsule().fill(color).frame(width: 3)
                VStack(alignment: .leading, spacing: 4) {
                    Text(name).font(.body.weight(.semibold)).foregroundStyle(Color.ink)
                    if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(Color.muted) }
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(Color.muted)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func dayRow(_ day: TrainingDay, linked: Set<Int64>) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading) {
                Text(day.date, format: .dateTime.weekday(.abbreviated))
                    .textCase(.uppercase).font(.caption2.weight(.bold))
                Text(day.date, format: .dateTime.day()).font(.title3.weight(.semibold))
            }
            .foregroundStyle(Calendar.current.isDateInToday(day.date) ? Color.iris : Color.muted)
            .frame(width: 44, alignment: .leading)
            VStack(alignment: .leading, spacing: 10) {
                if let draft = day.draft {
                    Button { store.present(.suggestion(draft)) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Suggested").font(.caption2.bold()).textCase(.uppercase).tracking(1)
                                Text(draft.title).font(.headline).foregroundStyle(Color.ink)
                                Text("\(draft.exercises.count) exercises · \(draft.exercises.flatMap(\.sets).count) sets")
                                    .font(.caption).foregroundStyle(Color.muted)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                        }
                        .padding(14).foregroundStyle(Color.iris)
                        .background(Color.iris.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.iris, style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
                    }.buttonStyle(.plain)
                }
                ForEach(day.plans) { plan in
                    session(plan.title, detail: "Plan · " + plan.status.capitalized, color: .muted) {
                        store.present(.plan(plan))
                    }
                }
                ForEach(day.workouts) { lift in
                    let progress = "\(lift.sets.filter(\.completed).count)/\(lift.sets.count) sets"
                    session(lift.title, detail: progress, color: .iris) { store.present(.workout(lift)) }
                    if let activity = day.activities.first(where: { $0.activityId == lift.garminActivityId }) {
                        Button { store.present(.activity(activity)) } label: {
                            Text("Garmin · " + activity.detail).font(.caption).foregroundStyle(Color.muted)
                                .frame(minHeight: 44, alignment: .leading)
                        }
                    }
                }
                ForEach(day.activities.filter { !linked.contains($0.activityId) }) { activity in
                    session(activity.activityName, detail: activity.detail,
                            color: activity.running ? .gold : activity.strength ? .iris : .muted) {
                        store.present(.activity(activity))
                    }
                }
                if day.empty {
                    Text(mode == .forecast ? "Open day" : "No activity logged")
                        .font(.subheadline).foregroundStyle(Color.muted).frame(minHeight: 44)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.padding(.vertical, 4)
    }

    var body: some View {
        let days = period
        let filtered = days.filter { (selection == nil || $0.id == selection) && (mode != .month || !$0.empty) }
        let linked = Set(days.flatMap(\.workouts).compactMap(\.garminActivityId))
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                periodNav(days)
                Text(title).font(.largeTitle.bold()).tracking(-1)
                if mode == .forecast {
                    Text("Review suggested sessions before accepting. Saved workouts start with all sets unchecked.")
                        .font(.subheadline).foregroundStyle(Color.muted)
                } else {
                    totals(TrainingSummary(days: days))
                    if mode == .week { chart(days) }
                    Divider()
                    TrainingSummary(days: filtered).anatomy(store.exercises).id(filtered.map(\.id))
                }
                Divider()
                HStack {
                    Text(mode == .forecast ? "Training schedule" : "Sessions").font(.headline)
                    Spacer()
                    if selection != nil {
                        Button("All days") { selection = nil }.font(.subheadline).foregroundStyle(Color.iris)
                    }
                }
                if filtered.isEmpty { Text("No sessions this month.").foregroundStyle(Color.muted) }
                ForEach(filtered) { day in
                    dayRow(day, linked: linked)
                    Divider()
                }
                if mode != .forecast {
                    ActivityYear(workouts: store.workouts, activities: store.activities)
                }
            }
            .padding(.horizontal, 18).padding(.bottom, 36)
        }
        .foregroundStyle(Color.ink).background(Color.paper)
        .refreshable { await store.refresh() }
    }
}

private struct DayColumn: View {
    let day: TrainingDay
    let peak: Double
    let selection: String?

    private func bar(_ seconds: Double, _ color: Color) -> some View {
        Rectangle().fill(color).frame(height: CGFloat(max(0, seconds) / peak * 84))
    }
    var body: some View {
        VStack(spacing: 5) {
            Spacer(minLength: 0)
            if day.total > 0 {
                Text(day.total < 30 ? "<1" : String(Int((day.total / 60).rounded())))
                    .font(.caption2.monospacedDigit()).foregroundStyle(Color.ink)
            }
            VStack(spacing: 0) {
                bar(day.total - day.run - day.lift, .muted)
                bar(day.lift, .iris)
                bar(day.run, .gold)
            }
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: 5, topTrailingRadius: 5))
            .padding(.horizontal, 7)
            .opacity(selection == nil || selection == day.id ? 1 : 0.38)
            Divider()
            Text(day.date, format: .dateTime.weekday(.abbreviated))
                .font(.caption).foregroundStyle(Color.ink)
                .underline(Calendar.current.isDateInToday(day.date))
                .padding(.bottom, 8)
        }
        .frame(maxWidth: .infinity).frame(height: 146).contentShape(Rectangle())
        .background(selection == day.id ? Color.iris.opacity(0.13) : Color.clear, in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct ActivityYear: View {
    let workouts: [Workout]
    let activities: [Activity]
    @State private var selected: Int?

    private var counts: [Int] {
        let today = LocalDay.calendar.startOfDay(for: Date())
        var totals: [String: Int] = [:]
        var links = Set<Int64>()
        for workout in workouts where workout.sets.contains(where: \.completed) {
            totals[workout.date, default: 0] += 1
            if let link = workout.garminActivityId { links.insert(link) }
        }
        for activity in activities where !links.contains(activity.activityId) {
            totals[String(activity.startTimeLocal.prefix(10)), default: 0] += 1
        }
        return (-363...0).map { day in
            let date = LocalDay.calendar.date(byAdding: .day, value: day, to: today) ?? today
            return totals[Day.key(date), default: 0]
        }
    }

    private func label(_ data: [Int]) -> String {
        if let selected, let date = LocalDay.calendar.date(byAdding: .day, value: selected - 363, to: Date()) {
            let day = date.formatted(.dateTime.month().day().year())
            return "\(day) · \(data[selected]) \(data[selected] == 1 ? "session" : "sessions")"
        }
        return "\(data.filter { $0 > 0 }.count) active days in the last 52 weeks"
    }

    var body: some View {
        let data = counts
        VStack(alignment: .leading, spacing: 12) {
            Text("Activity").font(.headline)
            GeometryReader { proxy in
                let dx = proxy.size.width / 52
                let dy = proxy.size.height / 7
                Canvas { context, _ in
                    let palette: [Color] = [.muted.opacity(0.16), .iris.opacity(0.45), .iris, .gold]
                    for (i, value) in data.enumerated() {
                        let rect = CGRect(x: dx * CGFloat(i / 7), y: dy * CGFloat(i % 7), width: dx - 1, height: dy - 1)
                        let cell = Path(roundedRect: rect, cornerRadius: 1)
                        context.fill(cell, with: .color(palette[min(3, value)]))
                        if selected == i { context.stroke(cell, with: .color(.ink), lineWidth: 1) }
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { point in
                    let cell = min(51, max(0, Int(point.x/dx))) * 7 + min(6, max(0, Int(point.y/dy)))
                    selected = selected == cell ? nil : cell
                }
            }
            .frame(height: 60)
            .accessibilityElement()
            .accessibilityLabel("Activity by day")
            .accessibilityValue(label(data))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: selected = min(363, (selected ?? -1) + 1)
                case .decrement: selected = max(0, (selected ?? 364) - 1)
                @unknown default: break
                }
            }
            Text(label(data)).font(.caption).foregroundStyle(Color.muted)
        }
    }
}
