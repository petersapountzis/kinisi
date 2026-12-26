import MapKit
import Mobile
import SwiftUI

extension Activity {
    var supportsRunRoute: Bool { running && id > 0 && id < (1 << 51) }
}

private struct Fix: Decodable {
    let lat, lon: Double
    let seconds: Int
    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }
}

// Normalize both axes together so the drawing preserves the route's aspect.
private struct Track {
    let lines: [MapPolyline]
    let fixes: [Fix]
    let start: CGPoint
    let outline: Path
    let bounds: CGRect

    init(segments: [[Fix]]) {
        lines = segments.map { MapPolyline(coordinates: $0.map(\.coordinate)) }
        fixes = segments.flatMap { $0 }
        var path = Path()
        var first: CGPoint?
        let world = MKMapRect.world.width
        for segment in segments {
            for (i, fix) in segment.enumerated() {
                let map = MKMapPoint(fix.coordinate)
                var x = map.x
                if let last = path.currentPoint { x += ((last.x - x) / world).rounded() * world }
                let point = CGPoint(x: x, y: map.y)
                if first == nil { first = point }
                if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
        }
        start = first ?? .zero
        outline = path
        bounds = path.boundingRect
    }

    func transform(in size: CGSize, inset: CGFloat) -> CGAffineTransform {
        let scale = min((size.width - 2 * inset) / max(bounds.width, 1),
                        (size.height - 2 * inset) / max(bounds.height, 1))
        return CGAffineTransform(translationX: size.width / 2, y: size.height / 2)
            .scaledBy(x: scale, y: scale).translatedBy(x: -bounds.midX, y: -bounds.midY)
    }
}

// Share an in-flight request and its result between the week and recap.
// GPS stays in memory and can be evicted under pressure.
@MainActor
private final class RouteEntry: ObservableObject {
    private static let cache = NSCache<NSNumber, RouteEntry>()
    @Published var track: Track?
    @Published var message: String?
    private var loading = false

    static func entry(_ id: Int64) -> RouteEntry {
        let key = NSNumber(value: id)
        if let entry = cache.object(forKey: key) { return entry }
        let entry = RouteEntry()
        cache.countLimit = 16
        cache.setObject(entry, forKey: key)
        return entry
    }

    func load(_ id: Int64) async {
        guard !loading, track == nil else { return }
        guard let credentials = Credentials.load(), credentials.provider == "Garmin" else {
            message = "Connect Garmin in Profile to view this route."
            return
        }
        loading = true
        message = nil
        defer { loading = false }
        do {
            let segments = try await Task.detached(priority: .utility) {
                var error: NSError?
                let json = MobileRunRoute(credentials.key, id, &error)
                if let error { throw error }
                return try JSONDecoder().decode([[Fix]].self, from: Data(json.utf8))
            }.value
            track = Track(segments: segments)
        } catch { message = "Couldn’t load the Garmin route." }
    }
}

private let apricot = Color(red: 1, green: 0.64, blue: 0.39)
private let lilac = Color(red: 0.68, green: 0.68, blue: 1)
private let midnight = Color(red: 0.08, green: 0.09, blue: 0.21)

private struct RouteThumbnail: View {
    let track: Track

    var body: some View {
        Canvas { context, size in
            let transform = track.transform(in: size, inset: 7)
            let path = track.outline.applying(transform)
            let width: CGFloat = 2.5
            let style = StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
            context.stroke(path, with: .linearGradient(Gradient(colors: [apricot, .pink, lilac]),
                           startPoint: .init(x: 0, y: size.height), endPoint: .init(x: size.width, y: 0)), style: style)
            let p = track.start.applying(transform)
            let dot = Path(ellipseIn: CGRect(x: p.x, y: p.y, width: 0, height: 0).insetBy(dx: -width, dy: -width))
            context.stroke(dot, with: .color(midnight), lineWidth: 2)
            context.fill(dot, with: .color(.white))
        }
        .background(LinearGradient(colors: [midnight, Color(red: 0.18, green: 0.15, blue: 0.36)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
        .accessibilityHidden(true)
    }
}

struct RunRoute: View {
    let activityID: Int64
    let miniature: Bool
    @ObservedObject private var entry: RouteEntry
    @State private var attempt = 0

    init(activityID: Int64, miniature: Bool = false) {
        self.activityID = activityID
        self.miniature = miniature
        entry = RouteEntry.entry(activityID)
    }

    var body: some View {
        Group {
            if miniature {
                Group {
                    if let track = entry.track, track.fixes.count > 1 {
                        RouteThumbnail(track: track)
                    } else {
                        Image(systemName: "figure.run").foregroundStyle(Color.gold)
                            .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.panel)
                    }
                }
                .frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: 15))
                .accessibilityHidden(true)
            } else if let track = entry.track {
                if track.fixes.count > 1 { RouteMap(track: track) }
                else { Label("No GPS track recorded", systemImage: "location.slash") }
            } else if let message = entry.message {
                HStack {
                    Label(message, systemImage: "map")
                    Spacer()
                    Button("Retry") { attempt += 1 }.frame(minHeight: 44)
                }
            } else {
                ProgressView("Loading route…").frame(maxWidth: .infinity, minHeight: 120)
            }
        }
        .font(.subheadline).foregroundStyle(Color.muted)
        .task(id: attempt) {
            if miniature {
                try? await Task.sleep(for: .milliseconds(450))
                if Task.isCancelled { return }
            }
            await entry.load(activityID)
        }
    }
}

private struct RouteMap: View {
    let track: Track
    @State private var index = 0.0
    @State private var playing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func streets(_ fix: Fix) -> some View {
        Map(interactionModes: [.zoom, .pan]) {
            ForEach(track.lines.indices, id: \.self) { i in
                track.lines[i].stroke(Color.paper, lineWidth: 8)
                track.lines[i].stroke(Gradient(colors: [.iris, .pink, .gold]), lineWidth: 5)
            }
            Annotation("Start", coordinate: track.fixes[0].coordinate) {
                Circle().fill(Color.iris).frame(width: 12, height: 12)
            }.annotationTitles(.hidden)
            Annotation("Finish", coordinate: track.fixes[track.fixes.count - 1].coordinate) {
                Image(systemName: "flag.checkered").foregroundStyle(Color.gold)
                    .padding(5).background(Color.paper, in: Circle())
            }.annotationTitles(.hidden)
            Annotation("Position", coordinate: fix.coordinate) {
                Circle().fill(Color.ink).stroke(Color.paper, lineWidth: 3)
                    .frame(width: 16, height: 16).shadow(radius: 3)
            }.annotationTitles(.hidden)
        }
        .mapStyle(.standard(emphasis: .muted, pointsOfInterest: .excludingAll))
        .accessibilityLabel("Run route")
    }

    var body: some View {
        let current = Int(index.rounded())
        let end = Double(track.fixes.count - 1)
        let elapsed = Duration.seconds(track.fixes[current].seconds).formatted(.time(pattern: .hourMinuteSecond))
        VStack(spacing: 8) {
            Text("Route").font(.headline).foregroundStyle(Color.ink)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 4)
            streets(track.fixes[current])
                .frame(height: 258).clipShape(RoundedRectangle(cornerRadius: 22))
            HStack(spacing: 12) {
                Button {
                    if index >= end { index = 0 }
                    playing.toggle()
                } label: {
                    Image(systemName: playing ? "pause.fill" : "play.fill")
                        .frame(width: 44, height: 44).background(Color.ink, in: Circle()).foregroundStyle(Color.paper)
                }.accessibilityLabel(playing ? "Pause route" : "Replay route")
                Slider(value: $index, in: 0...end, onEditingChanged: { if $0 { playing = false } })
                    .tint(Color.iris).accessibilityLabel("Position along route").accessibilityValue(elapsed + " elapsed")
                Text(elapsed).font(.system(.footnote, design: .monospaced).bold()).foregroundStyle(Color.ink)
            }.buttonStyle(.plain)
        }
        .task(id: playing) {
            guard playing else { return }
            let frames = reduceMotion ? 24 : 240
            while index < end {
                do { try await Task.sleep(for: .milliseconds(12000 / frames)) } catch { return }
                index = min(end, index + end / Double(frames))
            }
            playing = false
        }
    }
}
