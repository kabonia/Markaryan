import ActivityKit
import SwiftUI
import WidgetKit

// MARK: - Расширение СтройПлан 3D: долгие процессы в Dynamic Island и на экране блокировки.
// Модель и виды — в Markaryan/Core/LiveActivityViews.swift (общий файл с приложением).

@main
struct SmetaProWidgets: WidgetBundle {
    var body: some Widget {
        ProcessLiveActivity()
        BudgetLiveActivity()
        ShoppingLiveActivity()
        HandsFreeLiveActivity()
        QuickActionsWidget()
    }
}

struct ProcessLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ProcessActivityAttributes.self) { context in
            // Графитовая подложка читается и в StandBy, и в тонированном режиме.
            ProcessLockScreenView(attributes: context.attributes, state: context.state)
                .activityBackgroundTint(ProcessPalette.emerald)
                .activitySystemActionForegroundColor(ProcessFunction(context.attributes).look.hi)
                .widgetURL(context.attributes.url)
        } dynamicIsland: { context in
            // Те же области показывает снимок в приложении (LiveActivityPreviewRoute).
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    ProcessExpandedLeading(attributes: context.attributes, state: context.state)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    ProcessExpandedTrailing(attributes: context.attributes, state: context.state)
                }
                DynamicIslandExpandedRegion(.center) {
                    ProcessExpandedCenter(attributes: context.attributes, state: context.state)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    ProcessIslandBottom(attributes: context.attributes, state: context.state)
                }
            } compactLeading: {
                ProcessCompactLeading(attributes: context.attributes, state: context.state)
            } compactTrailing: {
                ProcessCompactTrailing(attributes: context.attributes, state: context.state)
            } minimal: {
                ProcessMinimalView(attributes: context.attributes, state: context.state)
            }
            .widgetURL(context.attributes.url)
            .keylineTint(ProcessFunction(context.attributes).look.mid)
        }
    }
}
