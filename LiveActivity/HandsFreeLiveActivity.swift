import ActivityKit
import SwiftUI
import WidgetKit

// MARK: - «Руки заняты»: шаг, часы и «Дальше» на экране блокировки. Виды и кнопки — Markaryan/Core/HandsFreeActivity.swift.

struct HandsFreeLiveActivity: Widget {
    private static let url = URL(string: "smetapro://result/screen?id=handsFree")

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: HandsFreeAttributes.self) { context in
            HandsFreeLockView(guide: context.attributes.guide, state: context.state)
                .activityBackgroundTint(ProcessPalette.emerald)
                .activitySystemActionForegroundColor(ProcessPalette.gold)
                .widgetURL(Self.url)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Text(verbatim: context.state.short).font(.headline).foregroundStyle(ProcessPalette.gold)
                }
                DynamicIslandExpandedRegion(.trailing) { HandsFreeClock(state: context.state, size: 24).frame(maxWidth: 90) }
                DynamicIslandExpandedRegion(.center) {
                    Text(verbatim: context.state.title).font(.headline).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
                }
                DynamicIslandExpandedRegion(.bottom) { HandsFreeButtons(state: context.state) }
            } compactLeading: {
                Text(verbatim: context.state.short).font(.caption.weight(.bold)).foregroundStyle(ProcessPalette.gold)
            } compactTrailing: {
                if context.state.ends != nil { HandsFreeClock(state: context.state, size: 13).frame(maxWidth: 46) } else { Image(systemName: "hand.raised.fill").foregroundStyle(ProcessPalette.gold) }
            } minimal: {
                Image(systemName: "hand.raised.fill").foregroundStyle(ProcessPalette.gold)
            }
            .widgetURL(Self.url)
        }
    }
}
