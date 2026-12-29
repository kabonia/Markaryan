import SwiftUI

// MARK: - Вкладка «Главная»
// Всегда одна и та же — у новичка и в разгар ремонта: функции показывают себя сами, экран за экраном (HomeStories.swift). Начатое,
// задачи и напоминания сюда не попадают: они в «Объектах», «Деньгах» и «Мастерах».

struct HomeRootView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.scenePhase) private var phase
    /// «Простой вид» — включают в «Профиле»: одно дело, четыре большие кнопки и ничего больше.
    @AppStorage(HomeSimple.key) private var simple = false

    var body: some View {
        Group {
            if simple {
                ScrollView {
                    HomeSimple(choice: NextStep.active(store)) { withAnimation(.snappy) { simple = false } }.tabRootColumn()
                }
                .scrollIndicators(.hidden)
                .screenBackground()
            } else {
                HomeStoriesView(active: phase == .active)
            }
        }
        .helperScreen("Главная")
        // «Дальше», число у «Мастеров» и «пуст ли объект» знают о покупках только отсюда: список лежит файлом.
        .task(id: store.activeProjectID) { await PurchaseFacts.shared.refresh(store) }
    }
}
