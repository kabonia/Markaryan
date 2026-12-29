import SwiftUI

// MARK: - Перед съёмкой: что получится и как снимать
// Перед первой съёмкой предмета, кучи и двора — одно окно: зачем это, три шага, что помешает. Потом камера открывается сразу,
// а окно — по знаку вопроса. У быстрого скана своё вступление (`ScanGuideView`).

enum ShootKind: String, Identifiable {
    case item, heap, yard
    var id: String { rawValue }

    private var key: String { "shoot.explained." + rawValue }
    /// Объяснение уже видели.
    var explained: Bool { UserDefaults.standard.bool(forKey: key) }
    func explain() { UserDefaults.standard.set(true, forKey: key) }

    // Русские ключи.
    var title: String {
        switch self {
        case .item: return "Предмет"
        case .heap: return "Куча или яма"
        case .yard: return "Двор"
        }
    }
    var clip: String {
        switch self {
        case .item: return "carousel-item"
        // На ролике кучи подписи по‑русски — на других языках показываем её без слов.
        case .heap: return AppLanguage.isRussian ? "clip-pile" : "shelf-pile"
        case .yard: return "carousel-yard"
        }
    }
    /// Что человек получит.
    var gives: String {
        switch self {
        case .item: return "Получится 3D‑копия мебели, техники или детали. Её можно покрутить, измерить, поставить в свою комнату и отправить ссылкой."
        case .heap: return "Узнаете, сколько в куче кубов и тонн, сколько нужно машин и почём вывоз. С ямой — так же."
        case .yard: return "Получится макет участка, фасада или площадки: измерите расстояние и перепад высот между любыми точками."
        }
    }
    var steps: [(title: String, text: String)] {
        switch self {
        case .item: return [("Освободите проход вокруг", "Предмет снимают со всех сторон, с одного–двух метров."),
                            ("Обойдите его по кругу", "Медленно. Кольцо внизу покажет, что уже снято."),
                            ("Нажмите «Собрать модель»", "iPhone соберёт её сам за 2–10 минут, бесплатно.")]
        case .heap: return [("Отойдите на два–три метра", "В кадр должна попасть земля вокруг — хотя бы полметра."),
                            ("Обойдите кучу по кругу", "Медленно. Второй круг повыше — будет точнее."),
                            ("Коснитесь кучи на модели", "Границу найдём сами: сразу кубы, тонны и машины.")]
        case .yard: return [("Начните с любого угла", "Лучше днём, без резких теней."),
                            ("Медленно обойдите участок", "Снимайте всё подряд, людей и машины в кадр не берите."),
                            ("Соберите и мерьте", "Коснитесь двух точек — покажем длину и перепад высот.")]
        }
    }
    var trouble: String {
        switch self {
        case .item: return "Стекло, зеркала и глянец снимаются плохо."
        case .heap: return "Уберите с кучи доски и плёнку: они попадут в объём."
        case .yard: return "В сумерках и под дождём модель выйдет хуже."
        }
    }
}

struct ShootGuide: View {
    let kind: ShootKind
    let start: () -> Void

    var body: some View {
        MaketFitSheet(guess: 720) {
            VStack(alignment: .leading, spacing: 16) {
                WindowHeader(title: kind.title)
                // Высота — по картинке: на широком iPad низкая полоса срезала подписи на ней.
                Color.clear.aspectRatio(2, contentMode: .fit).overlay { MaketClipPicture(clip: kind.clip) }
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                Text(kind.gives.tr.held).font(.body).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(kind.steps.indices, id: \.self) { index in step(index) }
                }
                .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
                Label(kind.trouble.tr.held, systemImage: "info.circle").font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                PrimaryButton(title: "Начать съёмку", icon: "camera") { start() }
            }
            .padding(.horizontal, 20).padding(.bottom, 20)
            .readableWidth()
        }
        .helperScreen(kind.title)
    }

    private func step(_ index: Int) -> some View {
        let step = kind.steps[index]
        return HStack(alignment: .top, spacing: 12) {
            Text(verbatim: "\(index + 1)").font(.headline.weight(.semibold)).foregroundStyle(Theme.onAccent)
                .frame(width: 32, height: 32).background(Theme.fill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(step.title.tr.held).font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(step.text.tr.held).font(.subheadline).foregroundStyle(Theme.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Окно закрылось — и только потом камера: два показа разом iOS не умеет.
private struct ShootGuideSheet: ViewModifier {
    @Binding var kind: ShootKind?
    let start: (ShootKind) -> Void
    @State private var next: ShootKind?

    func body(content: Content) -> some View {
        content.sheet(item: $kind, onDismiss: go) { shown in
            ShootGuide(kind: shown) { shown.explain(); next = shown; kind = nil }
        }
    }

    private func go() {
        guard let ready = next else { return }
        next = nil
        start(ready)
    }
}

extension View {
    /// Объяснение перед съёмкой; «Начать съёмку» закрывает окно и зовёт `start`.
    func shootGuide(_ kind: Binding<ShootKind?>, start: @escaping (ShootKind) -> Void) -> some View { modifier(ShootGuideSheet(kind: kind, start: start)) }
}
