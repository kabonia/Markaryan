import ActivityKit
import SwiftUI
import WidgetKit

// MARK: - Расширение СметаПро: долгие процессы в Dynamic Island и на экране блокировки.
// Модель и виды — в Markaryan/Core/LiveActivityViews.swift (общий файл с приложением).

@main
struct SmetaProWidgets: WidgetBundle {
    var body: some Widget {
        ProcessLiveActivity()
        BudgetLiveActivity()
        QuickActionsWidget()
    }
}

struct ProcessLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ProcessActivityAttributes.self) { context in
            ProcessLockScreenView(attributes: context.attributes, state: context.state)
                .activityBackgroundTint(ProcessPalette.emerald)
                .activitySystemActionForegroundColor(ProcessPalette.gold)
                .widgetURL(ProcessActivityAttributes.url(context.attributes.kind))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    ProcessBadge(symbol: context.attributes.symbol, state: context.state, size: 42).padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 6) {
                        ProcessCloseButton(id: context.attributes.id, label: context.state.hide)
                        ProcessTimeLabel(state: context.state)
                    }
                    .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.attributes.title).font(.system(.headline, design: .serif).weight(.bold)).foregroundStyle(.white).lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    ProcessDetails(attributes: context.attributes, state: context.state).padding(.horizontal, 4).padding(.top, 2)
                }
            } compactLeading: {
                ProcessGlyph(symbol: context.attributes.symbol, state: context.state)
            } compactTrailing: {
                ProcessCompactValue(state: context.state)
            } minimal: {
                ProcessMinimal(symbol: context.attributes.symbol, state: context.state)
            }
            .widgetURL(ProcessActivityAttributes.url(context.attributes.kind))
            .keylineTint(ProcessPalette.gold)
        }
    }
}
