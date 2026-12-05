import SwiftUI

/// Голосовой помощник — лист, который открывает шар в панели вкладок (заготовка фундамента; голос, расшифровку,
/// план шагов и «Что я умею» добавляет агент помощника).
///
/// Договор: инициализатор без параметров; лист показывает RootView (detent `.large`, полоска для свайпа, скругление 28) —
/// размеры листа внутри не задавайте. Открыт ли лист — `AssistantBus.shared.assistantOpen`; слушает ли —
/// `assistantListening` и `assistantLevel` (их видит и шар в панели). Ход команд держите вне листа: когда помощник
/// открывает студию, RootView закрывает лист и вернёт его после студии.
struct VoiceAssistantSheet: View {
    @ObservedObject private var bus = AssistantBus.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                CircleGlassButton("xmark", label: "Закрыть", size: 38) { bus.assistantOpen = false }
            }
            .padding(.horizontal, 20)
            .padding(.top, 14)

            Spacer(minLength: 12)
            Text("Помощник")
                .font(.sectionTitle)
                .tracking(-0.6)
                .foregroundStyle(Theme.ink)
            VoiceOrb(size: 124, listening: bus.assistantListening, level: bus.assistantLevel)
                .padding(.vertical, 56)
            Spacer(minLength: 12)

            Button { bus.switchToTextChat() } label: {
                SecondaryActionLabel(title: "Написать", icon: "keyboard")
            }
            .buttonStyle(PremiumPressStyle())
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            LinearGradient(colors: [Color.white, Color(red: 0.973, green: 0.969, blue: 1.000)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        }
    }
}
