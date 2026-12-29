import SwiftUI

// MARK: - Значок кредитов
// Жёлтый самоцвет — один на всё приложение: в шапке, на карточках функций, на кнопках и в «Кредитах». Рядом стоит только число, слово
// «кредиты» говорит VoiceOver. Рисунок — Assets/CreditGem и CreditGemSmall: другой значок — это другие две картинки, код не меняется.

struct CreditGem: View {
    var size: CGFloat = 22

    var body: some View {
        Image(size > 32 ? "CreditGem" : "CreditGemSmall").resizable().interpolation(.high).scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// Самоцвет и число: «4», «от 18», «−7». Короткое из слов делает `CreditsText.short`, сами слова прочтёт VoiceOver.
struct CreditAmount: View {
    enum Look {
        /// Тёмная плашка: на снимке, карточке и жёлтой кнопке число читается одинаково.
        case plate
        /// Без подложки: в строке списка и на белой кнопке.
        case plain
    }

    let short: String
    let words: String
    var size: CGFloat = 15
    var look = Look.plate
    /// Цвет числа без плашки; nil — цвет строки.
    var ink: Color? = nil
    @Environment(\.isEnabled) private var isEnabled

    /// Из слов: «4 кредита». Не цена — nil: пусть останутся слова.
    init?(_ words: String, size: CGFloat = 15, look: Look = .plate, ink: Color? = nil) {
        guard let short = CreditsText.short(words) else { return nil }
        self.init(short: short, words: words, size: size, look: look, ink: ink)
    }

    init(short: String, words: String, size: CGFloat = 15, look: Look = .plate, ink: Color? = nil) {
        self.short = short
        self.words = words
        self.size = size
        self.look = look
        self.ink = ink
    }

    var body: some View {
        let plate = look == .plate
        HStack(spacing: size * 0.34) {
            CreditGem(size: size * 1.28)
            Text(verbatim: short).maketFont(size, .semibold, relativeTo: .subheadline, digits: true).lineLimit(1)
                .foregroundStyle(plate ? AnyShapeStyle(Theme.onScene) : ink.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.foreground))
        }
        .padding(.leading, plate ? size * 0.42 : 0).padding(.trailing, plate ? size * 0.72 : 0)
        .frame(minHeight: plate ? size * 1.95 : nil)
        .background { if plate { Capsule(style: .continuous).fill(Theme.photoTag) } }
        .opacity(isEnabled ? 1 : 0.55)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: words))
    }
}

/// Цена на карточке функции: самоцвет с числом; точную цену покажет сам экран — один самоцвет. Бесплатно или прайса ещё нет — ничего.
struct CreditBadge: View {
    let item: AppFunction
    @ObservedObject private var billing = BillingCenter.shared

    var body: some View {
        if item.isOff {
            EmptyView()
        } else if item.isPricedAtLaunch, billing.me?.enabled != false {
            CreditGem(size: 20).padding(6).background(Theme.photoTag, in: Circle())
                .accessibilityElement().accessibilityLabel(Text("цена — перед запуском"))
        } else if let work = item.work, let amount = CreditAmount(billing.price(work).text) {
            amount
        }
    }
}

extension BillingCenter {
    /// Подпись кнопки, которая начинает платное: «Начать · 4 кредита» — кнопка сама нарисует самоцвет. Бесплатно — просто слово.
    func priced(_ title: String, _ item: AppFunction?) -> String {
        guard let item, !item.isOff, !item.isPricedAtLaunch, let work = item.work, case .credits = price(work) else { return title.tr }
        return title.tr + " · " + price(work).text
    }
}
