import SwiftUI

/// Группа примеров «Что я умею».
struct VoiceSkillGroup: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let palette: IconPalette
    let phrases: [String]

    static let all: [VoiceSkillGroup] = [
        VoiceSkillGroup(id: "measure", title: "Обмер", symbol: "viewfinder", palette: .blue,
                        phrases: ["Начни скан комнаты", "Отсканируй дом", "Открой AR‑рулетку", "Сделай 3D по фото"]),
        VoiceSkillGroup(id: "design", title: "Дизайн и студия", symbol: "paintbrush.pointed.fill", palette: .orange,
                        phrases: ["Поставь диван у окна в гостиной", "Пол — дуб ёлочкой", "Покажи в 3D", "Свет на 18:00", "Отмени"]),
        VoiceSkillGroup(id: "estimate", title: "Смета и расчёты", symbol: "rublesign", palette: .green,
                        phrases: ["Посчитай плитку для ванной 4 м²", "Посчитай краску на 30 м²", "Сколько стоит ремонт кухни?", "Открой смету по чертежам"]),
        VoiceSkillGroup(id: "house", title: "Дом и прогулка", symbol: "figure.walk", palette: .violet,
                        phrases: ["Покажи Дом в соснах", "Прогулка по дому", "Включи кино‑тур"]),
        VoiceSkillGroup(id: "object", title: "Объект и бюджет", symbol: "chart.pie.fill", palette: .amber,
                        phrases: ["Бюджет полтора миллиона", "Потратил 20 тысяч на плитку", "Добавь задачу позвонить плиточнику", "Запиши: привезли ламинат"]),
        VoiceSkillGroup(id: "new", title: "Закупка, приёмка, видео", symbol: "sparkles", palette: .green,
                        phrases: ["Список покупок", "Приёмка по лидару", "Сделай видео для клиента", "Сири и виджеты"]),
    ]
}

/// «Что я умею»: герой с шаром и группы примеров; нажатие на пример выполняет его.
struct VoiceSkillsView: View {
    /// Выполнить фразу (лист помощника вернётся к шару и покажет план).
    var run: (String) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                hero
                    .appearStagger(index: 0)
                ForEach(Array(VoiceSkillGroup.all.enumerated()), id: \.element.id) { index, group in
                    groupCard(group)
                        .appearStagger(index: index + 1)
                }
                InfoNote(text: "Без микрофона можно написать текстом — внизу листа помощника.")
                    .padding(.top, 4)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .screenBackground()
        .navigationTitle("Что я умею")
        .navigationBarTitleDisplayMode(.large)
        .toolbar(.visible, for: .navigationBar)
    }

    private var hero: some View {
        HStack(spacing: 16) {
            VoiceOrb(size: 72)
                .frame(width: 84, height: 84)
                .background(Circle().fill(Color.white.opacity(0.9)).frame(width: 84, height: 84))
            VStack(alignment: .leading, spacing: 4) {
                Text("Скажите — и всё сделаю")
                    .font(.title3.weight(.heavy))
                    .foregroundStyle(Color.white)
                Text("Обмер, мебель, материалы, смета и прогулка — голосом или текстом.")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.white.opacity(0.88))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .background(
            LinearGradient(colors: [OrbPalette.indigo, OrbPalette.violet, Color(red: 0.86, green: 0.30, blue: 0.62)],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous)
        )
        .shadow(color: OrbPalette.violet.opacity(0.3), radius: 20, y: 12)
    }

    private func groupCard(_ group: VoiceSkillGroup) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                GradientIconTile(group.symbol, palette: group.palette, size: 44)
                Text(group.title.tr)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Theme.ink)
            }
            FlowLayout(spacing: 8) {
                ForEach(group.phrases, id: \.self) { phrase in
                    Button { Haptics.tap(); run(phrase.tr) } label: { chip(phrase.tr) }
                        .buttonStyle(.pressScale)
                        .accessibilityHint("Выполнить")
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
    }

    private func chip(_ phrase: String) -> some View {
        HStack(spacing: 0) {
            Text(verbatim: "«").foregroundStyle(Theme.assistant.opacity(0.7))
            Text(phrase).foregroundStyle(Theme.ink)
            Text(verbatim: "»").foregroundStyle(Theme.assistant.opacity(0.7))
        }
        .font(.subheadline.weight(.semibold))
        .lineLimit(2)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Theme.panelRaised, in: Capsule())
    }
}
