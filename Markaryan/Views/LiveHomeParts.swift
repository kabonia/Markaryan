import SwiftUI
import UIKit

// MARK: - «Дом», вариант A «ваш рендер оживает»: части экрана.
// Герой — свежий рендер объекта с ярлыками комнат и их статусами, цифры проекта, большие кнопки и карточка «Сейчас».
// Только токены Theme и готовые компоненты: экран одинаково читается днём (светлая тема) и вечером (тёмная).

/// Статус комнаты на герое — по тому, что лежит в приложении.
enum LiveHomeRoomStatus: Equatable {
    case done, inProgress, needsScan

    /// Русский ключ строки (переводит StatusTag).
    var title: String {
        switch self {
        case .done: return "готово"
        case .inProgress: return "в работе"
        case .needsScan: return "снять трассы"
        }
    }

    var kind: StatusTag.Kind {
        switch self {
        case .done: return .success
        case .inProgress: return .warning
        case .needsScan: return .info
        }
    }

    var icon: String? {
        switch self {
        case .done: return "checkmark"
        case .inProgress: return nil
        case .needsScan: return "viewfinder"
        }
    }
}

/// Ярлык комнаты на герое: название и статус (без статуса — только название).
struct LiveHomeRoomLabel: Identifiable, Equatable {
    let id: String
    /// Уже переведённое название.
    let name: String
    let status: LiveHomeRoomStatus?

    /// Для VoiceOver: «Кухня, в работе».
    var spoken: String { status.map { name + ", " + $0.title.tr } ?? name }

    /// Ярлыки примера «Дом в соснах»: как герой подписывает комнаты.
    static var demo: [LiveHomeRoomLabel] {
        [LiveHomeRoomLabel(id: "demo-living", name: "Гостиная".tr, status: .done),
         LiveHomeRoomLabel(id: "demo-kitchen", name: "Кухня".tr, status: .inProgress),
         LiveHomeRoomLabel(id: "demo-bedroom", name: "Спальня".tr, status: .needsScan)]
    }
}

/// Ярлыки комнат объекта. Задачи с комнатой не связаны, поэтому комнату ищем по названию в тексте задачи
/// («Плитка в ванной» → «Ванная», «Устранить: … (Кухня)» → «Кухня»):
/// все такие задачи закрыты — «готово»; какая‑то идёт или закрыта только часть — «в работе»;
/// иначе комната не со скана лидаром — «снять трассы»; со скана и без задач — без статуса.
enum LiveHomeRooms {
    /// Сколько ярлыков помещается на герое; остальные — «+N».
    static let limit = 6

    static func labels(plans: [FloorPlan], tasks: [ProjectTask]) -> (shown: [LiveHomeRoomLabel], more: Int) {
        guard !plans.isEmpty else { return ([], 0) }
        let rooms = plans.sorted { $0.createdAt < $1.createdAt }
        let bases = rooms.map { firstWord($0.name) }
        var counts: [String: Int] = [:]
        for base in bases where !base.isEmpty { counts[base, default: 0] += 1 }
        let texts = tasks.map { LiveHomeTaskText($0) }
        var all: [LiveHomeRoomLabel] = []
        for (index, plan) in rooms.enumerated() {
            let base = bases[index]
            let full = plan.name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            // Две «Спальни» — основа общая: тогда ищем полное название («спальня 2»).
            let unique = !base.isEmpty && counts[base] == 1
            let matched = texts.filter { text in
                unique ? text.mentions(base) : (full.count >= 3 && text.text.contains(full))
            }.map { $0.task }
            all.append(LiveHomeRoomLabel(id: plan.id.uuidString, name: plan.name.tr, status: status(plan, tasks: matched)))
        }
        guard all.count > limit else { return (all, 0) }
        // Не влезают все — сначала комнаты со статусом.
        let ordered = all.filter { $0.status != nil } + all.filter { $0.status == nil }
        return (Array(ordered.prefix(limit)), all.count - limit)
    }

    static func status(_ plan: FloorPlan, tasks: [ProjectTask]) -> LiveHomeRoomStatus? {
        let done = tasks.filter { $0.status == .done }.count
        if tasks.contains(where: { $0.status == .inProgress }) || (done > 0 && done < tasks.count) { return .inProgress }
        if !tasks.isEmpty && done == tasks.count { return .done }
        return plan.source == .lidar ? nil : .needsScan
    }

    /// Первое слово названия строчными: «Кухня‑столовая» → «кухня»; короче трёх букв («WC») — пусто.
    static func firstWord(_ name: String) -> String {
        let word = name.lowercased().split(whereSeparator: { !$0.isLetter }).first.map { String($0) } ?? ""
        return word.count >= 3 ? word : ""
    }
}

/// Текст задачи для поиска комнаты: название и заметки строчными и по словам.
struct LiveHomeTaskText {
    let task: ProjectTask
    let text: String
    let words: [String]

    init(_ task: ProjectTask) {
        self.task = task
        let text = (task.title + " " + task.notes).lowercased()
        self.text = text
        words = text.split(whereSeparator: { !$0.isLetter }).map { String($0) }
    }

    /// Упомянута ли комната: слово начинается с основы названия («гостиная» → «гостин…», «кухня» → «кухн…»).
    /// Короткое название («зал», «холл») — только само слово или с одной буквой окончания: «залить» — не зал.
    func mentions(_ base: String) -> Bool {
        let count = base.count
        guard count > 4 else {
            return words.contains { $0 == base || ($0.count == count + 1 && $0.hasPrefix(base)) }
        }
        let stem = String(base.prefix(max(4, count - 2)))
        return words.contains { $0.hasPrefix(stem) }
    }
}

// MARK: - Ярлыки на фото

/// Строки ярлыков «текут»: не влезший переносится на следующую строку, слишком длинный ужимается до ширины.
struct LiveHomeFlow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = fitted(view, maxWidth: maxWidth)
            if x > 0 && x + size.width > maxWidth { x = 0; y += row + spacing; row = 0 }
            x += size.width + spacing
            row = max(row, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for view in subviews {
            let size = fitted(view, maxWidth: bounds.width)
            if x > bounds.minX && x + size.width > bounds.maxX { x = bounds.minX; y += row + spacing; row = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            row = max(row, size.height)
        }
    }

    private func fitted(_ view: LayoutSubview, maxWidth: CGFloat) -> CGSize {
        let ideal = view.sizeThatFits(.unspecified)
        guard maxWidth.isFinite, ideal.width > maxWidth else { return ideal }
        return view.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
    }
}

/// Ярлык комнаты поверх фото: светлая (вечером — тёмная) капсула, название и статус.
struct LiveHomeRoomChip: View {
    let label: LiveHomeRoomLabel

    var body: some View {
        HStack(spacing: 6) {
            Text(label.name)
                .font(.caption.weight(.bold))
                .foregroundStyle(Theme.ink)
                .lineLimit(1).minimumScaleFactor(0.85)
            if let status = label.status {
                StatusTag(status.title, kind: status.kind, icon: status.icon)
            }
        }
        .padding(.leading, 11)
        .padding(.trailing, label.status == nil ? 11 : 4)
        .padding(.vertical, 4)
        .frame(minHeight: 30)
        .background(Theme.panel.opacity(0.95), in: Capsule())
        .shadow(color: Theme.cardShadow, radius: 6, y: 3)
    }
}

/// «+3»: комнаты, которые не поместились на герой.
struct LiveHomeMoreChip: View {
    let count: Int

    var body: some View {
        Text(verbatim: "+\(count)")
            .font(.caption.weight(.bold)).monospacedDigit()
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 11).padding(.vertical, 4)
            .frame(minHeight: 30)
            .background(Theme.panel.opacity(0.95), in: Capsule())
            .shadow(color: Theme.cardShadow, radius: 6, y: 3)
    }
}

// MARK: - Герой «ваш рендер оживает»

/// Свежий рендер (3D‑модель, план) объекта — медленно «дышит»; на нём ярлыки комнат со статусами.
/// Нет своего — пример «Дом в соснах» с меткой «Пример». Вечером свет мягче: картинка чуть темнее и теплее.
struct LiveHomeHero: View {
    /// Картинка своего объекта; nil — пример «Дом в соснах».
    let image: UIImage?
    /// Что на картинке — метка «Рендер», «3D‑модель», «План»; nil — «Пример».
    let kind: ObjectHeroKind?
    let rooms: [LiveHomeRoomLabel]
    var more = 0
    var evening = false
    /// Пример за кадром — не анимировать.
    var paused = false
    var minHeight: CGFloat = 300
    /// Значок в углу: куда ведёт нажатие (3D или прогулка).
    var symbol = "cube.fill"
    /// Подпись для VoiceOver — русский ключ.
    let accessibility: String
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous)
        Button { Haptics.tap(); action() } label: {
            VStack(alignment: .leading, spacing: 10) {
                if image == nil {
                    Text("Дом в соснах — пример всех функций")
                        .font(.headline.weight(.heavy))
                        .foregroundStyle(Theme.onAccent)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !rooms.isEmpty {
                    LiveHomeFlow(spacing: 6) {
                        ForEach(rooms) { LiveHomeRoomChip(label: $0) }
                        if more > 0 { LiveHomeMoreChip(count: more) }
                    }
                }
            }
            .padding(16)
            .padding(.top, 60)
            .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .bottomLeading)
            .background { backdrop }
            .overlay(alignment: .top) { topRow }
            .clipShape(shape)
            .contentShape(shape)
            .shadow(color: Theme.raisedShadow, radius: 18, y: 14)
        }
        .buttonStyle(PremiumCardPressStyle())
        .accessibilityLabel(Text(accessibility.tr))
        .accessibilityValue(Text(rooms.map(\.spoken).joined(separator: "; ")))
    }

    private var topRow: some View {
        HStack(alignment: .top, spacing: 8) {
            if let kind {
                HeroTag(title: kind.tag)
            } else {
                HeroTag(title: "Пример").wowShimmer()
            }
            Spacer(minLength: 8)
            Image(systemName: symbol)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Theme.ink)
                .frame(width: 40, height: 40)
                .background(Theme.panel, in: Circle())
                .shadow(color: Theme.cardShadow, radius: 8, y: 4)
        }
        .padding(14)
        .accessibilityHidden(true)
    }

    private var backdrop: some View {
        ZStack {
            if let image {
                Color.clear.overlay { WowKenBurns(image: Image(uiImage: image)) }
            } else {
                PinesHeroVisual(paused: paused)
            }
            LinearGradient(stops: [.init(color: .clear, location: 0.38), .init(color: Theme.heroShade, location: 1)],
                           startPoint: .top, endPoint: .bottom)
            // «Вечер»: чуть темнее и теплее, как при вечернем свете; «День» — без наложения.
            if evening {
                Theme.heroShade.opacity(0.3)
                Theme.meshPeach.opacity(0.4).blendMode(.multiply)
            }
        }
        .animation(.easeInOut(duration: 0.6), value: evening)
        .accessibilityHidden(true)
    }
}

// MARK: - Цифры проекта

/// Цифра проекта: значение, подпись и вкладка, где эта цифра живёт.
struct LiveHomeMetric: Identifiable {
    let id: String
    let value: String
    /// Подпись — русский ключ.
    let title: String
    var alert = false
    let tab: Int
}

struct LiveHomeMetricTile: View {
    let metric: LiveHomeMetric

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(metric.value)
                .font(.title3.weight(.heavy)).monospacedDigit()
                .foregroundStyle(metric.alert ? Theme.danger : Theme.ink)
                .lineLimit(1).minimumScaleFactor(0.6)
            Text(metric.title.tr)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.muted)
                .lineLimit(2).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .softCard(radius: 18)
    }
}

/// Деньги коротко для плитки: «9,4 млн ₽», «850 тыс. ₽»; ноля нет — «—».
enum LiveHomeMoney {
    static func short(_ value: Double) -> String {
        guard value > 0 else { return "—" }
        let number: String
        if value >= 1_000_000 {
            number = String(format: "%@ млн".tr, CalculationEngine.format((value / 100_000).rounded() / 10))
        } else if value >= 1_000 {
            number = String(format: "%@ тыс.".tr, CalculationEngine.format((value / 1_000).rounded()))
        } else {
            number = CalculationEngine.format(value.rounded())
        }
        return number + " " + CalculationEngine.currencySymbol
    }
}

// MARK: - Большие кнопки и «Сейчас»

/// Большая кнопка: объёмный значок и подпись («Прогулка», «3D», «Смета»).
struct LiveHomeBigAction: View {
    /// Русский ключ.
    let title: String
    let symbol: String
    var palette: IconPalette = .green
    let action: () -> Void

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            VStack(spacing: 8) {
                GradientIconTile(symbol, palette: palette, size: 46)
                Text(title.tr)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.center)
                    .lineLimit(2).minimumScaleFactor(0.85)
            }
            .padding(.vertical, 14).padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 104)
            .softCard(radius: 20)
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(TiltPressStyle())
    }
}

/// Одно следующее дело: тексты уже переведены (название задачи — как ввёл человек), кнопка — русский ключ.
struct LiveHomeNowItem {
    let symbol: String
    let palette: IconPalette
    let title: String
    let subtitle: String
    /// Подпись красным: срок задачи прошёл.
    var alert = false
    let button: String
    var buttonIcon = "arrow.right"
}

/// Карточка «Сейчас»: ровно одно дело и одна кнопка.
struct LiveHomeNowCard: View {
    let item: LiveHomeNowItem
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            KickerLabel("Сейчас", icon: "bolt.fill")
            HStack(alignment: .top, spacing: 12) {
                GradientIconTile(item.symbol, palette: item.palette, size: 44)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title)
                        .font(.headline)
                        .foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    if !item.subtitle.isEmpty {
                        Text(item.subtitle)
                            .font(.subheadline)
                            .foregroundStyle(item.alert ? Theme.danger : Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            PrimaryButton(title: item.button, icon: item.buttonIcon, action: action)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .softCard()
    }
}
