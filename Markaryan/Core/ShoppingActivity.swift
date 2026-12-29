import ActivityKit
import AppIntents
import SwiftUI

// MARK: - Закупка на экране блокировки: что взять сейчас и кнопка «Взял»
//
// Общий файл приложения и расширения LiveActivity. Кнопки — `LiveActivityIntent`: iOS выполняет их в самом приложении, не открывая
// его, поэтому список правит приложение (`ShoppingActivityHook`), а расширение только рисует. Слова и суммы приходят уже
// переведёнными. Запуск и обновление — Core/ShoppingActivityCenter.swift.

struct ShoppingActivityAttributes: ActivityAttributes {
    struct Labels: Codable, Hashable {
        var take = "Взял"
        var skip = "Дальше"
        var left = "Осталось"
        var done = "Всё взяли"
    }

    struct ContentState: Codable, Hashable {
        /// Что взять сейчас: номер позиции, название и «5 мешков по 25 кг · 3 050 ₽». Пусто — всё взяли.
        var itemID = ""
        var name = ""
        var detail = ""
        /// Следующая: «потом — затирка».
        var next = ""
        /// Взято и сколько всего на этот поход.
        var taken = 0
        var total = 0
        /// «4 860 ₽» — в корзине.
        var sum = ""
        var labels = Labels()

        var isDone: Bool { itemID.isEmpty }
        var progress: Double { total > 0 ? min(1, Double(taken) / Double(total)) : 0 }
    }

    /// Объект (ключ списка) и ссылка — открыть закупку.
    var project: String
    var title: String
    var link: String

    var url: URL? { URL(string: link) }
}

/// Кнопку нажали: приложение отмечает позицию или показывает следующую. Ставит приложение при запуске — и в фоне тоже.
enum ShoppingActivityHook {
    enum Tap: String, Sendable { case take, skip }
    nonisolated(unsafe) static var tapped: (@Sendable (Tap, _ project: String, _ item: String) async -> Void)?
}

struct TakeShoppingItemIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Взял"
    static let isDiscoverable = false
    @Parameter(title: "Объект") var project: String
    @Parameter(title: "Товар") var item: String

    init() {}
    init(project: String, item: String) { self.project = project; self.item = item }

    func perform() async throws -> some IntentResult {
        await ShoppingActivityHook.tapped?(.take, project, item)
        return .result()
    }
}

struct SkipShoppingItemIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Дальше"
    static let isDiscoverable = false
    @Parameter(title: "Объект") var project: String
    @Parameter(title: "Товар") var item: String

    init() {}
    init(project: String, item: String) { self.project = project; self.item = item }

    func perform() async throws -> some IntentResult {
        await ShoppingActivityHook.tapped?(.skip, project, item)
        return .result()
    }
}

// MARK: - Вид

private enum ShoppingTone {
    static let graphite = Color(red: 0.090, green: 0.094, blue: 0.102)
    static let signal = Color(red: 1, green: 0.769, blue: 0)
}

struct ShoppingButtons: View {
    let attributes: ShoppingActivityAttributes
    let state: ShoppingActivityAttributes.ContentState

    var body: some View {
        HStack(spacing: 8) {
            Button(intent: TakeShoppingItemIntent(project: attributes.project, item: state.itemID)) {
                Label(state.labels.take, systemImage: "checkmark").font(.headline.weight(.bold)).foregroundStyle(ShoppingTone.graphite)
                    .frame(maxWidth: .infinity, minHeight: 44).background(ShoppingTone.signal, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            }
            .buttonStyle(.plain)
            if !state.next.isEmpty {
                Button(intent: SkipShoppingItemIntent(project: attributes.project, item: state.itemID)) {
                    Text(state.labels.skip).font(.headline.weight(.semibold)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 44).background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Что взять: название крупно, под ним — сколько; всё взяли — сумма корзины.
struct ShoppingNow: View {
    let state: ShoppingActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(state.isDone ? state.labels.done : state.name).font(.title3.weight(.bold)).foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.8)
            let detail = state.isDone ? state.sum : state.detail
            if !detail.isEmpty { Text(detail).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(.white.opacity(0.75)).lineLimit(1).minimumScaleFactor(0.8) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ShoppingCount: View {
    let state: ShoppingActivityAttributes.ContentState

    var body: some View {
        Text(verbatim: "\(state.taken)/\(state.total)").font(.headline.weight(.bold)).monospacedDigit().foregroundStyle(ShoppingTone.signal)
            .contentTransition(.numericText(value: Double(state.taken)))
    }
}

struct ShoppingLockScreenView: View {
    let attributes: ShoppingActivityAttributes
    let state: ShoppingActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "cart.fill").font(.footnote.weight(.bold)).foregroundStyle(ShoppingTone.signal)
                Text(attributes.title).font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                Spacer(minLength: 6)
                ShoppingCount(state: state)
            }
            ShoppingNow(state: state)
            if !state.isDone { ShoppingButtons(attributes: attributes, state: state) }
        }
        .padding(16)
        .background(ShoppingTone.graphite)
    }
}
