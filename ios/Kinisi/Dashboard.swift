import SwiftUI
import UniformTypeIdentifiers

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
        let loads = Dictionary(counts.flatMap { item in item.zones.map { ($0, item.count) } }, uniquingKeysWith: max)
        let peak = Double(loads.values.max() ?? 1)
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
                    let load = Double(loads[region.zone] ?? 0)
                    let shade = Color.iris.opacity(0.45 + 0.55 * load / peak)
                    let color: Color = selected ? .ink : load > 0 && highlighted.isEmpty ? shade : .muted.opacity(0.35)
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
        }.sensoryFeedback(.selection, trigger: pinned)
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
    let route: Plan?
    let draft: Suggestion?
    var id: String { Day.key(date) }
    var total: Double { activities.compactMap(\.duration).reduce(0, +) }
    var run: Double { activities.filter(\.running).compactMap(\.duration).reduce(0, +) }
    var lift: Double { activities.filter(\.strength).compactMap(\.duration).reduce(0, +) }
    var empty: Bool { workouts.isEmpty && plans.isEmpty && activities.isEmpty && draft == nil && route == nil }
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
        Int(completed.reduce(0.0) { $0 + $1.volumePounds }.rounded()).formatted()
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

func progressAnatomy(_ workouts: [Workout], exercises: [Exercise]) -> some View {
    let days = workouts.compactMap { workout -> TrainingDay? in
        guard let date = Day.formatter.date(from: workout.date) else { return nil }
        return TrainingDay(date: date, workouts: [workout], plans: [], activities: [], route: nil, draft: nil)
    }
    return TrainingSummary(days: days).anatomy(exercises)
}

// A static set of offset tracks echoes the three strokes of the wordmark.
// Keeping the artwork in a Canvas avoids a view or animation per stroke.
private struct SessionTracks: View {
    var body: some View {
        Canvas { context, size in
            context.translateBy(x: size.width * 0.6, y: size.height * 0.42)
            context.rotate(by: .degrees(26))
            for index in 0..<11 {
                let t = CGFloat(index) / 10
                let box = CGRect(x: -44 + 26 * t, y: -61 + 39 * t,
                                 width: 88 - 51 * t, height: 132 - 70 * t)
                context.stroke(Capsule().path(in: box),
                    with: .color(index == 9 ? .gold : .iris.opacity(0.22 + 0.5 * t)),
                    lineWidth: index == 9 ? 2 : 1.2)
            }
        }
        .accessibilityHidden(true).allowsHitTesting(false)
    }
}

private struct SessionButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.967 : 1)
            .opacity(configuration.isPressed ? 0.76 : 1)
            .animation(reduceMotion ? nil : .snappy(duration: 0.17), value: configuration.isPressed)
    }
}

private struct SessionSpotlight: View {
    let days: [SpotlightDay]
    @State private var selected: String?
    @EnvironmentObject private var store: KinisiStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func dayLabel(_ key: String) -> String {
        guard let date = Day.formatter.date(from: key) else { return key }
        if Calendar.current.isDateInToday(date) { return "Today" }
        if Calendar.current.isDateInTomorrow(date) { return "Tomorrow" }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    private func heading(_ note: String, title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(note.uppercased()).font(.caption2.bold()).tracking(1.2)
                .foregroundStyle(Color.iris)
            Text(title).font(.title.bold()).tracking(-0.8)
            Text(detail).font(.subheadline).foregroundStyle(Color.muted)
                .monospacedDigit().contentTransition(.numericText())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func action(_ title: String, execute: @escaping () -> Void) -> some View {
        Button(action: execute) {
            HStack(spacing: 8) {
                if store.startingWorkout { ProgressView().tint(.paper).controlSize(.small) }
                else { Image(systemName: "play.fill").font(.caption) }
                Text(title)
            }
            .frame(maxWidth: .infinity, minHeight: 46)
            .foregroundStyle(Color.paper).background(Color.ink, in: Capsule())
        }
    }

    private func suggested(_ draft: Suggestion) -> some View {
        let count = draft.exercises.reduce(0) { $0 + $1.sets.count }
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout(spacing: 12))
        return VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 0) {
                heading("Suggested · " + dayLabel(draft.date), title: draft.title,
                        detail: "\(draft.exercises.count) exercises · \(count) sets")
                if !typeSize.isAccessibilitySize { SessionTracks().frame(width: 92, height: 82) }
            }
            if !draft.reason.isEmpty {
                Text(draft.reason).font(.subheadline).foregroundStyle(Color.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            layout {
                action(draft.date == Day.key() ? "Start workout" : "Start today") {
                    Task { await store.start(draft) }
                }
                Button { store.present(.suggestion(draft)) } label: {
                    Label("Review", systemImage: "slider.horizontal.3")
                        .padding(.horizontal, 16).frame(minHeight: 46)
                        .background(Color.paper.opacity(0.75), in: Capsule())
                }.accessibilityHint("Edit exercises, weights and date before saving")
            }
            .disabled(store.startingWorkout)
        }
    }

    private func active(_ workout: Workout) -> some View {
        let count = workout.sets.count
        let done = workout.sets.filter(\.completed).count
        let progress = Double(done) / Double(max(count, 1))
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                heading("In progress · " + dayLabel(workout.date), title: workout.title,
                        detail: "\(done) of \(count) sets complete")
                ZStack {
                    Circle().stroke(Color.iris.opacity(0.15), lineWidth: 6)
                    Circle().trim(from: 0, to: progress)
                        .stroke(Color.iris, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(reduceMotion ? nil : .snappy(duration: 0.35), value: progress)
                    Image(systemName: "dumbbell.fill").foregroundStyle(Color.iris).font(.title2)
                }.frame(width: 62, height: 62).padding(4).accessibilityHidden(true)
            }
            if let next = workout.sets.first(where: { !$0.completed }) {
                Text("Up next · \(next.exercise)").font(.subheadline.weight(.medium))
            }
            action("Resume workout") { store.present(.workout(workout)) }
        }
    }

    private func picker(_ current: SpotlightDay) -> some View {
        HStack(spacing: 2) {
            ForEach(days) { day in
                let chosen = current.id == day.id
                Button { selected = day.id } label: {
                    VStack(spacing: 3) {
                        Text(day.date, format: .dateTime.weekday(.abbreviated))
                            .font(.caption2.weight(.medium))
                        Text(day.date, format: .dateTime.day()).font(.subheadline.bold())
                        HStack(spacing: 3) {
                            ForEach(0..<min(3, day.titles.count), id: \.self) { _ in
                                Circle().frame(width: 4, height: 4)
                            }
                        }.frame(height: 4)
                    }
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .foregroundStyle(chosen ? Color.paper : Color.ink)
                    .background(chosen ? Color.ink : Color.clear, in: RoundedRectangle(cornerRadius: 12))
                    .contentShape(Rectangle())
                }
                .accessibilityLabel(dayLabel(day.id))
                .accessibilityValue(day.hasSession ? day.titles.joined(separator: ", ") : (day.completed ? "Completed" : "Open day"))
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
    }

    private func planned(_ plan: Plan, suggested: Bool) -> some View {
        Button { store.present(.plan(plan)) } label: {
            HStack {
                let detail = plan.sets.isEmpty ? "Review plan" : "\(Set(plan.sets.map(\.exercise)).count) exercises · \(plan.sets.count) sets"
                heading((suggested ? "Suggested · " : "Planned · ") + dayLabel(plan.date),
                        title: plan.title, detail: detail)
                if plan.kind == "run" {
                    Image(systemName: "figure.run").font(.largeTitle).foregroundStyle(Color.gold)
                }
                Image(systemName: "chevron.right").foregroundStyle(Color.muted)
            }.multilineTextAlignment(.leading)
        }.foregroundStyle(Color.ink)
    }

    private func sessionRow(_ title: String, icon: String, detail: String, open: @escaping () -> Void) -> some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundStyle(Color.iris).frame(width: 24)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline).foregroundStyle(Color.ink)
                    Text(detail).font(.caption).foregroundStyle(Color.muted)
                }.multilineTextAlignment(.leading)
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color.muted)
            }.padding(.vertical, 9).contentShape(Rectangle())
        }
    }

    @ViewBuilder private func content(_ day: SpotlightDay) -> some View {
        if day.titles.count > 1 && (!day.workouts.isEmpty || !day.plans.isEmpty) {
            Text("\(dayLabel(day.id)) · \(day.titles.count) workouts")
                .font(.caption.bold()).foregroundStyle(Color.iris)
            VStack(spacing: 0) {
                ForEach(day.workouts) { workout in
                    let resume = workout.date == Day.key() && store.sessions.activeID == workout.id
                    sessionRow(workout.title, icon: resume ? "play.fill" : "dumbbell.fill",
                               detail: resume ? "Resume workout" : "\(workout.sets.count) sets") {
                        store.present(.workout(workout))
                    }
                }
                ForEach(day.plans) { plan in
                    sessionRow(plan.title, icon: plan.kind == "run" ? "figure.run" : "calendar",
                               detail: plan.sets.isEmpty ? "Review plan" : "\(plan.sets.count) sets") {
                        store.present(.plan(plan))
                    }
                }
            }
        } else if let workout = day.workouts.first {
            if workout.date == Day.key() { active(workout) }
            else {
                Button { store.present(.workout(workout)) } label: {
                    heading("Scheduled · " + dayLabel(day.id), title: workout.title,
                            detail: "\(workout.sets.count) sets · Review workout")
                }.foregroundStyle(Color.ink)
            }
        } else if let plan = day.plans.first { planned(plan, suggested: false) }
        else if day.hasSession {
            if let draft = day.suggestion { suggested(draft) }
            if let run = day.run { planned(run, suggested: true) }
        } else {
            heading(dayLabel(day.id), title: day.completed ? "Training complete" : "Open day",
                    detail: day.completed ? "No more sessions planned" : "No workout scheduled")
            if !day.completed {
                Button("Plan a workout", systemImage: "calendar.badge.plus") {
                    store.present(.plan(Plan(date: day.id, title: "")))
                }.frame(minHeight: 44)
            }
        }
    }

    var body: some View {
        let next = days.first(where: \.hasSession)
        VStack(alignment: .leading, spacing: 14) {
            if let day = days.first(where: { $0.id == selected }) ?? next ?? days.first {
                picker(day)
                content(day)
            }
        }
        .onChange(of: next?.id) { selected = nil }
        .sensoryFeedback(.selection, trigger: selected)
        .font(.subheadline.bold()).buttonStyle(SessionButtonStyle())
        .padding(18)
        .background(
            Color.sessionGlow,
            in: RoundedRectangle(cornerRadius: 26, style: .continuous)
        )
    }
}

extension ScheduledSession: Transferable {
    // Dynamic, process-local type. No document or file association is needed.
    private static let sessionType = UTType(tag: "application/vnd.kinisi.session",
                                           tagClass: .mimeType, conformingTo: .data)!
    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: sessionType)
            .visibility(.ownProcess)
    }
}

private struct SessionDestination: ViewModifier {
    @EnvironmentObject private var store: KinisiStore
    let day: String
    let didMove: () -> Void
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .background(Color.iris.opacity(targeted ? 0.15 : 0), in: RoundedRectangle(cornerRadius: 12))
            .dropDestination(for: ScheduledSession.self) { items, _ in
                guard items.count == 1, let update = items.first?.moved(
                    to: day, plans: store.plans, workouts: store.workouts, activeID: store.activeWorkout?.id
                ) else { return false }
                Task {
                    do {
                        try await store.write("PUT", update.path, update.body)
                        didMove()
                    } catch { store.error = error.localizedDescription }
                }
                return true
            } isTargeted: { targeted = $0 }
    }
}

struct Dashboard: View {
    @State private var mode = DashboardMode.week
    @EnvironmentObject private var store: KinisiStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var offset = 0
    @State private var selection: String?

    @AppStorage("weeklyMiles") private var mileGoal = 0.0
    @AppStorage("weeklyRuns") private var runGoal = 0
    @AppStorage("weeklyLifts") private var liftGoal = 0
    private func period(_ week: WeeklyPlan) -> [TrainingDay] {
        // Group the history once per period instead of rescanning it for each day.
        let activities = Dictionary(grouping: store.activities) { String($0.startTimeLocal.prefix(10)) }
        let workouts = Dictionary(grouping: store.workouts, by: \.date)
        let plans = Dictionary(grouping: store.plans, by: \.date)
        return LocalDay.dates(mode, offset).map { date in
            let key = Day.key(date)
            return TrainingDay(date: date,
                workouts: workouts[key] ?? [],
                plans: plans[key] ?? [],
                activities: activities[key] ?? [],
                route: mode != .forecast ? nil : week.routes[key],
                draft: mode != .forecast ? nil : week.suggestions.first { $0.date == key })
        }
    }

    private func metric(_ label: String, _ value: Double, _ target: Double, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.caption.weight(.medium)).foregroundStyle(Color.muted)
            Text(value.formatted(.number.precision(.fractionLength(0...1))) + " / " + target.formatted())
                .font(.subheadline.bold().monospacedDigit()).minimumScaleFactor(0.7).lineLimit(1)
            ProgressView(value: min(value / target, 1)).tint(color)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func goalPanel(_ week: WeeklyPlan, days: [TrainingDay]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { store.present(.settings) } label: {
                HStack {
                    Label(mileGoal + Double(runGoal + liftGoal) > 0 ? "This week’s goals" : "Set weekly goals", systemImage: "scope")
                        .font(.subheadline.bold())
                    Spacer()
                    Image(systemName: "slider.horizontal.3")
                }.foregroundStyle(Color.ink).frame(minHeight: 32)
            }
            if mileGoal > 0 || runGoal > 0 || liftGoal > 0 {
                HStack(spacing: 14) {
                    if mileGoal > 0 { metric("Miles", week.miles, mileGoal, .gold) }
                    if runGoal > 0 { metric("Runs", Double(week.runs), Double(runGoal), .gold) }
                    if liftGoal > 0 { metric("Lifts", Double(week.lifts), Double(liftGoal), .iris) }
                }
            }
            DisclosureGroup {
                Text(week.loadDetail).font(.caption).foregroundStyle(Color.muted)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
            } label: {
                HStack {
                    Text("7-day load")
                    Spacer()
                    Text(week.loadSummary).fontWeight(.semibold)
                }.font(.subheadline)
            }
            DisclosureGroup("Week totals") {
                totals(TrainingSummary(days: days)).padding(.vertical, 8)
                if !week.message.isEmpty { Text(week.message).font(.caption).foregroundStyle(Color.muted) }
            }.font(.subheadline)
        }.padding(14).background(Color.panel, in: RoundedRectangle(cornerRadius: 20))
    }

    private func shift(to newOffset: Int) {
        selection = nil
        offset = newOffset
    }

    private func periodNav(_ days: [TrainingDay]) -> some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                if let first = days.first?.date, let last = days.last?.date {
                    Group {
                        if mode == .month {
                            Text(first, format: .dateTime.month(.wide).year())
                        } else {
                            Text(first..<last.addingTimeInterval(1), format: .interval.month().day().year())
                        }
                    }.font(.subheadline).foregroundStyle(Color.muted)
                }
            }
            Spacer(minLength: 2)
            if mode != .forecast {
                if offset != 0 {
                    Button("Today") { shift(to: 0) }.foregroundStyle(Color.iris)
                        .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                }
                Button { shift(to: offset - 1) } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel("Previous period")
                Button { shift(to: offset + 1) } label: {
                    Image(systemName: "chevron.right").frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel("Next period")
            }
        }.padding(.top, 8).sensoryFeedback(.selection, trigger: offset)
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
                    .modifier(SessionDestination(day: day.id) {
                        if selection != nil { selection = day.id }
                    })
                }
            }
        }
    }

    @ViewBuilder
    private func routes(_ days: [TrainingDay]) -> some View {
        let runs = days.flatMap(\.activities).filter(\.supportsRunRoute)
        if !runs.isEmpty {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 10) {
                    ForEach(runs) { run in
                        Button { store.present(.activity(run)) } label: {
                            HStack(spacing: 10) {
                                RunRoute(activityID: run.id, miniature: true)
                                VStack(alignment: .leading, spacing: 4) {
                                    if let day = Day.formatter.date(from: run.localDay) {
                                        Text(day, format: .dateTime.weekday(.abbreviated).day())
                                            .font(.caption.bold()).foregroundStyle(Color.muted)
                                    }
                                    Text(run.miles.formatted(.number.precision(.fractionLength(2))) + " mi")
                                        .font(.headline.monospacedDigit()).foregroundStyle(Color.ink)
                                }
                                Image(systemName: "arrow.up.right").font(.caption.bold()).foregroundStyle(Color.iris)
                            }.padding(6).padding(.trailing, 8)
                                .background(Color.panel, in: RoundedRectangle(cornerRadius: 20))
                        }
                        .buttonStyle(SessionButtonStyle())
                        .accessibilityHint("Open " + run.activityName)
                    }
                }
            }.scrollIndicators(.hidden)
        }
    }

    @ViewBuilder
    private func session(_ name: String, detail: String, color: Color, synced: Activity? = nil, drag: ScheduledSession? = nil,
                         action: @escaping () -> Void) -> some View {
        let row = Button(action: action) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(name).font(.body.weight(.semibold)).foregroundStyle(Color.ink)
                    if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(Color.muted) }
                }.multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: drag == nil ? "chevron.right" : "line.3.horizontal")
                    .font(.caption).foregroundStyle(Color.muted).accessibilityHidden(true)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(SessionButtonStyle())
        HStack(spacing: 12) {
            Capsule().fill(color).frame(width: 3)
            VStack(alignment: .leading, spacing: 0) {
                if let drag {
                    row.draggable(drag) {
                        Text(name).font(.headline).padding().background(Color.panel, in: Capsule())
                    }
                    .accessibilityHint("Tap to edit or drag to another day.")
                } else { row }
                if let synced {
                    Button { store.present(.activity(synced)) } label: {
                        Label(synced.syncLabel, systemImage: "arrow.triangle.2.circlepath")
                            .font(.caption.weight(.medium)).foregroundStyle(Color.iris)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityHint("Open activity details")
                }
            }
        }.fixedSize(horizontal: false, vertical: true)
    }

    private func dayRow(_ day: TrainingDay, linked: Set<Int64>, week: WeeklyPlan) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading) {
                Text(day.date, format: .dateTime.weekday(.abbreviated))
                    .textCase(.uppercase).font(.caption2.weight(.bold))
                Text(day.date, format: .dateTime.day()).font(.title3.weight(.semibold))
            }
            .foregroundStyle(Calendar.current.isDateInToday(day.date) ? Color.iris : Color.muted)
            .frame(width: 44, alignment: .leading)
            VStack(alignment: .leading, spacing: 10) {
                if let route = day.route {
                    Button { store.present(.plan(route)) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "figure.run").font(.title2)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Suggested run").font(.caption.bold())
                                Text(route.title).font(.headline).foregroundStyle(Color.ink)
                                Text(route.notes).font(.caption).foregroundStyle(Color.muted)
                            }
                            Spacer()
                            Image(systemName: "plus.circle.fill").font(.title2)
                        }.padding(14).foregroundStyle(Color.gold)
                            .background(Color.gold.opacity(0.09), in: RoundedRectangle(cornerRadius: 16))
                    }.buttonStyle(SessionButtonStyle())
                }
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
                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.iris.opacity(0.25)))
                    }.buttonStyle(SessionButtonStyle())
                }
                ForEach(day.plans) { plan in
                    session(plan.title, detail: "Plan · " + plan.status.capitalized, color: .muted, drag: ScheduledSession(plan)) {
                        store.present(.plan(plan))
                    }
                }
                ForEach(day.workouts) { lift in
                    let progress = "\(lift.sets.filter(\.completed).count)/\(lift.sets.count) sets"
                    let activity = day.activities.first { $0.represents(lift.garminActivityId) }
                    let detail = [progress, activity?.detail].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                    session(lift.title, detail: detail, color: .iris, synced: activity,
                            drag: ScheduledSession(lift, activeID: store.activeWorkout?.id)) {
                        store.present(.workout(lift))
                    }
                }
                ForEach(day.activities.filter { !$0.linked(to: linked) }) { activity in
                    let run = activity.running ? week.runEstimate(for: activity)?.label : nil
                    let detail = [run, activity.detail].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                    session(activity.activityName, detail: detail,
                            color: activity.running ? .gold : activity.strength ? .iris : .muted, synced: activity) {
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
        let week = WeeklyPlan(today: Date(), activities: store.activities, workouts: store.workouts,
                              plans: store.plans, forecast: store.suggestions, mileGoal: mileGoal,
                              runGoal: runGoal, liftGoal: liftGoal)
        let days = period(week)
        let canMove = days.contains { day in
            day.plans.contains { ScheduledSession($0) != nil } ||
                day.workouts.contains { ScheduledSession($0, activeID: store.activeWorkout?.id) != nil }
        }
        let filtered = days.filter { day in
            if let selection { return day.id == selection }
            return mode == .forecast || canMove || !day.empty
        }
        let linked = Set(days.flatMap(\.workouts).compactMap(\.garminActivityId))
        VStack(spacing: 0) {
            Picker("Training view", selection: $mode) {
                Text("Week").tag(DashboardMode.week)
                Text("Month").tag(DashboardMode.month)
                Text("Upcoming").tag(DashboardMode.forecast)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 18).padding(.vertical, 8)
            .onChange(of: mode) { _, _ in shift(to: 0) }
            .sensoryFeedback(.selection, trigger: mode)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if mode == .week && offset == 0 {
                        let highlights = store.sessions.highlights(from: Date(), workouts: store.workouts,
                            plans: store.plans, activities: store.activities, suggestions: week.suggestions, routes: week.routes)
                        SessionSpotlight(days: highlights)
                    }
                    periodNav(days)
                    if mode == .week && offset == 0 {
                        goalPanel(week, days: days)
                    }
                    if mode != .forecast {
                        if mode == .week {
                            chart(days)
                            routes(filtered)
                        }
                        if mode == .month || offset != 0 {
                            totals(TrainingSummary(days: days))
                        }
                        TrainingSummary(days: filtered).anatomy(store.exercises).id(filtered.map(\.id))
                        Divider()
                    }
                    HStack {
                        Text(mode == .forecast ? "Next seven days" : "Sessions").font(.headline)
                        Spacer()
                        if selection != nil {
                            Button("All days") { selection = nil }.font(.subheadline).foregroundStyle(Color.iris)
                        }
                    }
                    if filtered.isEmpty { Text("No sessions logged.").foregroundStyle(Color.muted) }
                    ForEach(filtered) { day in
                        dayRow(day, linked: linked, week: week)
                            .modifier(SessionDestination(day: day.id) {})
                        Divider()
                    }
                    if mode == .month {
                        DisclosureGroup("Year in review") {
                            ActivityYear(workouts: store.workouts, activities: store.activities)
                        }
                    }
                }
                .padding(.horizontal, 18).padding(.bottom, 36)
            }
            .id(mode)
            .refreshable { await store.refresh() }
        }
        .sensoryFeedback(.selection, trigger: selection)
        .foregroundStyle(Color.ink).background(Color.paper)
        .safeAreaInset(edge: .top, spacing: 0) { RestBanner() }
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
        for activity in activities where !activity.linked(to: links) {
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
