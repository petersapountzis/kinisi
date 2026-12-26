import ActivityKit
import WidgetKit
import SwiftUI

@main
struct RestWidget: Widget {
    let iris = Color(red: 0.79, green: 0.73, blue: 1)

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RestAttributes.self) { context in
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("kinisi  ·  Up next", systemImage: "dumbbell.fill")
                    Spacer()
                    if let rest = context.state.rest, !context.isStale {
                        Text("Rest")
                        Text(timerInterval: rest).monospacedDigit().frame(width: 58)
                    }
                }.font(.subheadline.bold()).foregroundStyle(iris)
                upcoming(context.state.next)
            }
            .padding(16).foregroundStyle(.white)
            .activityBackgroundTint(Color(red: 0.09, green: 0.08, blue: 0.12))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Label("Up next", systemImage: "dumbbell.fill").foregroundStyle(iris) }
                DynamicIslandExpandedRegion(.trailing) { indicator(context) }
                DynamicIslandExpandedRegion(.bottom) { upcoming(context.state.next) }
            } compactLeading: {
                Image(systemName: "dumbbell.fill").foregroundStyle(iris)
            } compactTrailing: {
                indicator(context)
            } minimal: {
                if let rest = context.state.rest, !context.isStale {
                    ProgressView(timerInterval: rest, countsDown: true).progressViewStyle(.circular).labelsHidden().tint(iris)
                } else { Image(systemName: "dumbbell.fill").foregroundStyle(iris) }
            }
        }
    }

    private func upcoming(_ next: UpcomingSet) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(next.exercise).font(.headline).lineLimit(2)
                Text(next.target).font(.subheadline.monospacedDigit()).foregroundStyle(iris)
            }
            Spacer()
            if next.seconds == nil {
                Button(intent: LogSetIntent(key: next.key)) {
                    Text("Log set").font(.subheadline.bold()).frame(minHeight: 32)
                }.buttonStyle(.borderedProminent).tint(iris).foregroundStyle(.black)
            }
        }
    }

    @ViewBuilder private func indicator(_ context: ActivityViewContext<RestAttributes>) -> some View {
        if let rest = context.state.rest, !context.isStale {
            Text(timerInterval: rest).monospacedDigit().multilineTextAlignment(.trailing).frame(width: 54)
        } else { Text("Set \(context.state.next.number)").font(.caption.bold()) }
    }
}
