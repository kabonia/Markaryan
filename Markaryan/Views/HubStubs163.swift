import SwiftUI

/// Сборка 163: вкладки «Работы» и «Деньги» пока показывают прежние экраны «Проект» и «Смета».
/// Новые экраны этих разделов приходят следующей сборкой — тогда этот файл удаляется.
struct WorkHubView: View {
    var body: some View { ProjectsTabView() }
}

struct MoneyHubView: View {
    var body: some View { CalculatorsView() }
}
