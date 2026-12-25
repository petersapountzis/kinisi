import ActivityKit
import WidgetKit
import SwiftUI

@main
struct RestWidget: Widget {
    let iris = Color(red: 0.79, green: 0.73, blue: 1)

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RestAttributes.self) { context in
            HStack(spacing: 14) {
                Image(systemName: "timer").font(.title).foregroundStyle(iris)
                VStack(alignment: .leading) {
                    Text("kinisi").font(.title3.bold()).tracking(-0.7)
                    Text(context.isStale ? "Ready for the next set" : "Between sets")
                        .font(.subheadline).foregroundStyle(iris)
                }
                Spacer()
                countdown(context).font(.largeTitle.bold()).frame(width: 110)
            }
            .padding(20).foregroundStyle(.white)
            .activityBackgroundTint(Color(red: 0.09, green: 0.08, blue: 0.12))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Label("kinisi", systemImage: "timer").foregroundStyle(iris) }
                DynamicIslandExpandedRegion(.trailing) { countdown(context).frame(width: 80) }
                DynamicIslandExpandedRegion(.bottom) {
                    if context.isStale { Text("Ready for the next set") }
                    else { ProgressView(timerInterval: context.state.start...context.state.end, countsDown: true) { Text("Rest") } currentValueLabel: { EmptyView() }.tint(iris) }
                }
            } compactLeading: {
                Image(systemName: "timer").foregroundStyle(iris)
            } compactTrailing: {
                countdown(context).frame(width: 54)
            } minimal: {
                if context.isStale { Image(systemName: "checkmark") }
                else { ProgressView(timerInterval: context.state.start...context.state.end, countsDown: true).progressViewStyle(.circular).labelsHidden().tint(iris) }
            }
        }
    }

    @ViewBuilder func countdown(_ context: ActivityViewContext<RestAttributes>) -> some View {
        if context.isStale { Image(systemName: "checkmark.circle.fill").foregroundStyle(iris) }
        else { Text(timerInterval: context.state.start...context.state.end).monospacedDigit().multilineTextAlignment(.trailing) }
    }
}
