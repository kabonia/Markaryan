import ActivityKit
import SwiftUI
import WidgetKit

// MARK: - Закупка в магазине: экран блокировки и Dynamic Island. Модель, кнопки и виды — Markaryan/Core/ShoppingActivity.swift.

struct ShoppingLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ShoppingActivityAttributes.self) { context in
            ShoppingLockScreenView(attributes: context.attributes, state: context.state)
                .activityBackgroundTint(BudgetPalette.graphite)
                .activitySystemActionForegroundColor(BudgetPalette.mint)
                .widgetURL(context.attributes.url)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: "cart.fill").font(.title2.weight(.bold)).foregroundStyle(BudgetPalette.mint).padding(.leading, 6).padding(.top, 6)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    ShoppingCount(state: context.state).padding(.trailing, 6).padding(.top, 8)
                }
                DynamicIslandExpandedRegion(.center) {
                    ShoppingNow(state: context.state)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if !context.state.isDone { ShoppingButtons(attributes: context.attributes, state: context.state).padding(.horizontal, 4) }
                }
            } compactLeading: {
                Image(systemName: "cart.fill").foregroundStyle(BudgetPalette.mint)
            } compactTrailing: {
                ShoppingCount(state: context.state)
            } minimal: {
                Image(systemName: "cart.fill").foregroundStyle(BudgetPalette.mint)
            }
            .widgetURL(context.attributes.url)
            .keylineTint(BudgetPalette.mint)
        }
    }
}
