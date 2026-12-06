import ActivityKit
import SwiftUI
import WidgetKit

// MARK: - Бюджет и работы объекта: Dynamic Island и экран блокировки («Mint Vault»).
// Модель — Markaryan/Core/BudgetActivityAttributes.swift (общий файл с приложением). Все подписи и суммы приходят
// из приложения уже переведёнными — своих строк у расширения нет (здесь только цифры, «%», «/» и SF Symbols).
// Всё тёмное, на графите, как карточки процессов. Тон зависит от доли трат: мята → янтарь (≥ 85 %) → красный (перерасход).
//
// Живость без анимаций в коде (снимки Live Activity не крутят циклы):
// - сами по себе движутся только системные таймеры: кольцо «сегодня» вокруг числа задач заполняется вместе с днём;
// - при каждом обновлении iOS анимирует: стрелку спидометра, дугу трат, полосу и искру на её краю, прокрутку цифр
//   (проценты, суммы, задачи), смену символа, «бегущую строку» ближайшей задачи и появление красного ореола.
//
// Сами виды (палитра, регионы острова, экран блокировки) — в Markaryan/Core/BudgetActivityViews.swift: общий файл
// приложения и расширения, их же показывает снимок в приложении (LiveActivityPreviewRoute).

struct BudgetLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: BudgetActivityAttributes.self) { context in
            BudgetLockScreenView(attributes: context.attributes, state: context.state)
                .activityBackgroundTint(BudgetPalette.graphite)
                .activitySystemActionForegroundColor(BudgetPalette.mint)
                .widgetURL(BudgetActivityAttributes.url(context.attributes.projectID))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    BudgetExpandedLeading(state: context.state)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    BudgetExpandedTrailing(state: context.state)
                }
                DynamicIslandExpandedRegion(.center) {
                    BudgetTitle(attributes: context.attributes, state: context.state)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    BudgetIslandBottom(state: context.state)
                }
            } compactLeading: {
                BudgetCompactLeading(state: context.state)
            } compactTrailing: {
                BudgetCompactTrailing(state: context.state)
            } minimal: {
                BudgetMinimalView(state: context.state)
            }
            .widgetURL(BudgetActivityAttributes.url(context.attributes.projectID))
            .keylineTint(BudgetTone(context.state).mid)
        }
    }
}
