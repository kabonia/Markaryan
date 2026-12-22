import SwiftUI

// MARK: - Общие детали экранов «Работы» и «Деньги» по макету
// Три плитки-итога («720 000 ₽ · оплачено»), заголовок группы со счётчиком и подписью справа, карточка-список
// с разделителями, нижняя панель «главная кнопка · запасная · Ника», кружок с инициалами и ярлык даты.

/// Три плитки-итога в ряд: крупное значение и подпись.
struct MWKpiRow: View {
    /// (значение, русский ключ подписи)
    let items: [(String, String)]
    /// Числа для набегания от нуля (nil — показать строку как есть) и как их писать.
    var numbers: [Double?] = []
    var format: (Double) -> String = { CalculationEngine.money($0) }

    var body: some View {
        HStack(spacing: 8) {
            ForEach(items.indices, id: \.self) { index in
                VStack(alignment: .leading, spacing: 1) {
                    Group {
                        if index < numbers.count, let number = numbers[index] {
                            MaketCountUp(value: number, format: format)
                        } else {
                            Text(items[index].0)
                        }
                    }
                    .font(.title3.weight(.black)).foregroundStyle(Theme.ink)
                    .lineLimit(1).minimumScaleFactor(0.6)
                    Text(items[index].1.tr).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.8)
                }
                .padding(.horizontal, 14).padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .softCard()
                .accessibilityElement(children: .combine)
                .maketAppear(index + 1)
            }
        }
    }
}

/// «Впереди · 5 ……… платим по актам»: жирный заголовок слева, подпись или ссылка справа.
struct MWGroupHeader: View {
    let title: String
    var trailing: String? = nil
    var tint: Color = Theme.ink
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.sectionTitle).foregroundStyle(tint).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let trailing {
                if let action {
                    Button { Haptics.tap(); action() } label: {
                        Text(trailing).font(.subheadline.weight(.bold)).foregroundStyle(Theme.accent)
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else {
                    Text(trailing).font(.subheadline.weight(.medium)).foregroundStyle(Theme.muted).lineLimit(1)
                }
            }
        }
        .padding(.top, 6)
    }
}

/// Белая карточка со строками; разделители ставит `MWDivider` между строками.
struct MWListCard<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) { content() }
            .padding(.horizontal, 14)
            .softCard()
    }
}

/// Тонкий разделитель строк карточки.
struct MWDivider: View {
    var body: some View { Divider().overlay(Theme.hairline) }
}

/// Строка списка: слева значок или кружок, заголовок и подпись, справа сумма и ярлык под ней.
struct MWRow<Lead: View, Trailing: View>: View {
    let title: String
    let subtitle: String
    var subtitleTint: Color = Theme.muted
    @ViewBuilder var lead: () -> Lead
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 12) {
            lead()
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).foregroundStyle(Theme.ink).lineLimit(2)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.subheadline).foregroundStyle(subtitleTint).lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing()
        }
        .padding(.vertical, 11)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Сумма справа и ярлык под ней.
struct MWAmount<Below: View>: View {
    let value: String
    var muted = false
    @ViewBuilder var below: () -> Below

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            if !value.isEmpty {
                Text(value).font(.headline.monospacedDigit()).foregroundStyle(muted ? Theme.muted : Theme.ink).lineLimit(1)
            }
            below()
        }
        .fixedSize()
    }
}

extension MWAmount where Below == EmptyView {
    init(value: String, muted: Bool = false) {
        self.value = value
        self.muted = muted
        self.below = { EmptyView() }
    }
}

/// Значок на светлой плитке: чёрный — обычный, свой цвет — у ошибки, предупреждения и готового.
struct MWCircleIcon: View {
    let symbol: String
    var tint: Color = Theme.accent
    var size: CGFloat = 44

    var body: some View {
        Image(systemName: symbol).font(.system(size: size * 0.42, weight: .bold)).foregroundStyle(tint)
            .frame(width: size, height: size).background(Theme.panelRaised, in: MaketPlate())
            .accessibilityHidden(true)
    }
}

/// Плитка с инициалами человека; тон — по имени, один и тот же на всех экранах (спокойные тона стройки).
struct MWAvatar: View {
    let name: String
    var size: CGFloat = 44
    var online = false

    // Белая надпись читается на каждом (контраст не меньше 4,5).
    private static let colors: [Color] = [
        Theme.rgb(0x36383C), Theme.rgb(0x55585D), Theme.rgb(0x6B4E16),
        Theme.rgb(0x3D5A73), Theme.rgb(0x5B4B43), Theme.rgb(0x4A5A3E)
    ]

    static func initials(_ name: String) -> String {
        let words = name.split(whereSeparator: { $0 == " " || $0 == "«" || $0 == "\"" }).filter { !$0.isEmpty }
        guard let first = words.first else { return "₽" }
        if words.count > 1, let a = first.first, let b = words[1].first { return String([a, b]).uppercased() }
        return String(first.prefix(2)).uppercased()
    }

    private var color: Color {
        let sum = name.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
        return Self.colors[abs(sum) % Self.colors.count]
    }

    var body: some View {
        Text(Self.initials(name)).font(.system(size: size * 0.34, weight: .bold)).foregroundStyle(Color.white)
            .frame(width: size, height: size).background(color, in: MaketPlate())
            .overlay(alignment: .bottomTrailing) {
                if online {
                    Circle().fill(Theme.success).frame(width: size * 0.26, height: size * 0.26)
                        .overlay(Circle().strokeBorder(Theme.panel, lineWidth: 2))
                }
            }
            .accessibilityHidden(true)
    }
}

/// Ярлык справа без подложки: «◷ пт, 26 дек», «✓ квитанция».
struct MWWhen: View {
    let title: String
    var symbol: String? = nil
    var tint: Color = Theme.muted

    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol).font(.caption.weight(.bold)) }
            Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
        }
        .foregroundStyle(tint)
    }
}

/// Нижняя панель экрана: жёлтая главная кнопка, белая запасная рядом и шар Ники справа.
struct MWFooterBar: View {
    let primary: String
    var primaryIcon: String? = nil
    var primaryEnabled = true
    let primaryAction: () -> Void
    var secondary: String? = nil
    var secondaryIcon: String? = nil
    var secondaryAction: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            HStack(spacing: 8) {
                Button { Haptics.tap(); primaryAction() } label: {
                    HStack(spacing: 8) {
                        if let primaryIcon { Image(systemName: primaryIcon).font(.headline.weight(.bold)) }
                        Text(primary).maketFont(18, .heavy, relativeTo: .headline).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(primaryEnabled ? Theme.onAccent : Theme.muted)
                    .padding(.horizontal, 18).frame(minHeight: 56)
                    .frame(maxWidth: .infinity)
                    .background(primaryEnabled ? Theme.fill : Theme.panelRaised, in: MaketPlate())
                    .contentShape(MaketPlate())
                }
                .buttonStyle(MaketPressStyle())
                .disabled(!primaryEnabled)
                if let secondary, let secondaryAction {
                    Button { Haptics.tap(); secondaryAction() } label: {
                        HStack(spacing: 6) {
                            if let secondaryIcon { Image(systemName: secondaryIcon).font(.headline) }
                            Text(secondary).maketFont(17, .bold, relativeTo: .headline).lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .foregroundStyle(Theme.ink)
                        .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 56)
                        .background(Theme.panel, in: MaketPlate())
                        .overlay(MaketPlate().strokeBorder(Theme.outline, lineWidth: 1.5))
                        .contentShape(MaketPlate())
                    }
                    .buttonStyle(MaketPressStyle())
                }
            }
            NikaOrbButton()
        }
        .padding(.horizontal, 16).padding(.bottom, 12)
        .background(alignment: .bottom) {
            LinearGradient(colors: [Theme.background.opacity(0), Theme.background], startPoint: .top, endPoint: .bottom)
                .frame(height: 110).ignoresSafeArea().allowsHitTesting(false)
        }
    }
}

/// Строка-переключатель режимов под шапкой: все режимы видны сразу, ничего не прячется в «…».
struct MWChips<Value: Hashable>: View {
    @Binding var selection: Value
    /// (значение, подпись)
    let items: [(Value, String)]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(items.indices, id: \.self) { index in
                    let item = items[index]
                    let on = item.0 == selection
                    Button {
                        Haptics.selection()
                        withAnimation(.snappy) { selection = item.0 }
                    } label: {
                        Text(item.1).font(.subheadline.weight(.bold)).lineLimit(1)
                            .padding(.horizontal, 15).frame(minHeight: 44)
                            .maketChoice(on)
                    }
                    .buttonStyle(MaketPressStyle())
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(.vertical, 2)
        }
    }
}

/// Пометка мелким шрифтом со значком («🔒 Деньги переводит ваш банк…»).
struct MWNote: View {
    let text: String
    var symbol = "info.circle"

    var body: some View {
        Label { Text(text) } icon: { Image(systemName: symbol) }
            .font(.footnote).foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Верх вкладок «Работы» и «Деньги»: общая шапка, касание названия объекта — выбор объекта.
struct MWTabTitle: View {
    @EnvironmentObject private var store: AppStore
    let title: String
    var onNewObject: (() -> Void)? = nil

    var body: some View {
        MaketTabHeader(title) {
            ForEach(store.objects) { object in
                Button { store.selectProject(object.id) } label: {
                    Label(object.displayName, systemImage: object.id == store.activeProjectID ? "checkmark" : "building.2")
                }
            }
            if let onNewObject {
                Divider()
                Button { onNewObject() } label: { Label("Новый объект", systemImage: "plus") }
            }
        }
    }
}

extension Date {
    /// «пн, 15 дек».
    var mwShort: String { formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) }
}
