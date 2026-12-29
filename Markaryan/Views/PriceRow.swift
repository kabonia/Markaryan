import SwiftUI

// MARK: - Строка с суммой и словом, чья это цена
// Одна на приложение: смета, студия, чертежи, деньги. Человек должен видеть, откуда число: вписал сам, взято по его схеме,
// нашли в магазинах города или это обычная цена.

/// Чья цена. Слово показываем только там, где оно что‑то объясняет.
enum PriceMark: Equatable {
    /// Обычная цена по прайсу — предложений города нет.
    case guide
    /// Человек вписал её сам.
    case own
    /// Количество — по его схеме («Электрика и трубы»).
    case scheme
    /// Схемы нет: количество посчитано по площади и мебели.
    case rough
    /// Предложения магазинов и мастеров его города.
    case city

    /// Русский ключ.
    var title: String {
        switch self {
        case .guide: return "ориентир"
        case .own: return "ваша цена"
        case .scheme: return "по вашей схеме"
        case .rough: return "примерно"
        case .city: return "цены города"
        }
    }
}

/// Слово рядом с суммой: своя цена и своя схема — жёлтой подложкой, остальное — тихо.
struct PriceMarkTag: View {
    let mark: PriceMark
    init(_ mark: PriceMark) { self.mark = mark }

    private var mine: Bool { mark == .own || mark == .scheme }

    var body: some View {
        Text(mark.title.tr)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(mine ? Theme.accentDeep : Theme.inkSecondary)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(mine ? Theme.accentTint : Theme.panelRaised, in: MaketPlate(limit: Theme.Radius.tag))
    }
}

/// Название, пояснение и чья цена — слева, сумма — справа; на крупном шрифте сумма уходит под название.
/// `PriceRow("Электрика", sum: 184_000, mark: .scheme)`; своя подпись вместо суммы — `text`. Стрелку рисует `chevron: true`:
/// строка тогда лежит внутри `Button` или `PlaceLink`.
struct PriceRow: View {
    private let title: String
    private let detail: String
    private let sum: String
    private let mark: PriceMark?
    private let chevron: Bool
    private let separator: Bool
    private let stacked: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    /// `title`, `detail` — русские ключи (или уже переведённое).
    init(_ title: String, detail: String = "", sum: Double, mark: PriceMark? = nil, chevron: Bool = false, separator: Bool = true) {
        self.init(title, detail: detail, text: MoneyText.short(sum), mark: mark, chevron: chevron, separator: separator)
    }

    /// `stacked` — длинное значение («среда, 23 декабря») под словами: рядом оно зажимает пояснение в узкую колонку.
    init(_ title: String, detail: String = "", text: String, mark: PriceMark? = nil, chevron: Bool = false, separator: Bool = true, stacked: Bool = false) {
        self.title = title
        self.detail = detail
        self.sum = text
        self.mark = mark
        self.chevron = chevron
        self.separator = separator
        self.stacked = stacked
    }

    var body: some View {
        HStack(spacing: 10) {
            if stacked || typeSize.isBig {
                VStack(alignment: .leading, spacing: 6) { words; money }.frame(maxWidth: .infinity, alignment: .leading)
            } else {
                words.frame(maxWidth: .infinity, alignment: .leading)
                money
            }
            if chevron {
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint).accessibilityHidden(true)
            }
        }
        .padding(.vertical, 11)
        .frame(minHeight: 52)
        .overlay(alignment: .bottom) { if separator { Rectangle().fill(Theme.hairline).frame(height: 1) } }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            if !detail.isEmpty {
                Text(detail.tr).font(.subheadline).foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
            if let mark { PriceMarkTag(mark) }
        }
    }

    private var money: some View {
        Text(sum).font(.body.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
            .lineLimit(1).minimumScaleFactor(0.8).layoutPriority(1)
    }
}

// MARK: - Город для цен

/// Чьи цены: город и «Изменить», одна строка на все сметы и калькуляторы. Выбран — «Откуда цены», не выбран — сразу выбор
/// города. Чужой город вместо невыбранного не показываем.
struct PriceCityRow: View {
    @EnvironmentObject private var store: AppStore
    /// Внутри своей карточки — без подложки.
    var plain = false
    /// Своё пояснение вместо «работы на 20 % дешевле, чем в Москве» (уже переведено).
    var note: String? = nil

    var body: some View {
        let city = store.priceCity
        // «Город не выбран» уже стоит названием — подпись его не повторяет.
        let about = note ?? (city.isChosen ? city.note : "цены по Москве".tr)
        PlaceLink(place: city.isChosen ? .priceSources : .city) {
            HStack(spacing: 12) {
                Image(systemName: "mappin.and.ellipse").font(.body.weight(.semibold)).foregroundStyle(Theme.accent)
                    .frame(width: 36, height: 36).quietPlate().accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(city.title).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(about).font(.subheadline).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(city.button.tr).font(.subheadline.weight(.semibold)).maketWordLink()
            }
            .padding(plain ? 0 : 14)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .modifier(PriceCityPlate(on: !plain))
        .accessibilityElement(children: .combine)
    }
}

private struct PriceCityPlate: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        if on { content.softCard() } else { content }
    }
}

// MARK: - «В бюджет объекта»

/// Перенос суммы в план — одинаковый у сметы комнат, дома и документов: «В бюджет объекта» → «В бюджете 84 300 ₽» →
/// «… · обновить». В плане уже есть вписанное руками или другая смета — сначала спрашиваем. «Отменить» показывает само
/// приложение.
struct BudgetPutRow: View {
    @EnvironmentObject private var store: AppStore
    let transfer: () -> BudgetTransfer
    var detail = "план расходов в «Деньгах»"
    var separator = true
    @State private var question: BudgetQuestion?

    var body: some View {
        let button = store.budgetButton(transfer())
        MaketActionRow(symbol: "chart.pie", title: button.text, detail: detail, value: button.isDone ? "готово" : nil,
                       separator: separator) { put() }
            .confirmationDialog(question?.title ?? "", isPresented: Binding(get: { question != nil }, set: { if !$0 { question = nil } }), titleVisibility: .visible) {
                if let question {
                    Button(question.button(.replace)) { answer(.replace) }
                    Button(question.button(.add)) { answer(.add) }
                }
                Button("Оставить как есть", role: .cancel) {}
            }
    }

    private func put() {
        let move = transfer()
        if let ask = store.budgetQuestion(move) { question = ask } else { answer(nil) }
    }

    private func answer(_ answer: BudgetAnswer?) {
        if store.putToBudget(transfer(), answer: answer) > 0 { Haptics.success() }
        question = nil
    }
}
