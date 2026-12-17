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
                    .font(.title3.weight(.heavy)).foregroundStyle(Theme.ink)
                    .lineLimit(1).minimumScaleFactor(0.6)
                    Text(items[index].1.tr).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.8)
                }
                .padding(.horizontal, 14).padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .softCard(radius: 22)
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
            Text(title).font(.title3.weight(.heavy)).foregroundStyle(tint).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let trailing {
                if let action {
                    Button(trailing) { Haptics.tap(); action() }
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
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
            .softCard(radius: 24)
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

/// Значок в кружке на светлой подложке своего цвета (как «ci s-amb» на макете).
struct MWCircleIcon: View {
    let symbol: String
    var tint: Color = Theme.accent
    var size: CGFloat = 44

    var body: some View {
        Image(systemName: symbol).font(.system(size: size * 0.4, weight: .semibold)).foregroundStyle(tint)
            .frame(width: size, height: size).background(tint.opacity(0.14), in: Circle())
            .accessibilityHidden(true)
    }
}

/// Кружок с инициалами человека; цвет — по имени, один и тот же на всех экранах.
struct MWAvatar: View {
    let name: String
    var size: CGFloat = 44
    var online = false

    private static let colors: [Color] = [
        Color(red: 0.24, green: 0.44, blue: 0.71), Color(red: 0.66, green: 0.33, blue: 0.48),
        Color(red: 0.42, green: 0.48, blue: 0.23), Color(red: 0.54, green: 0.42, blue: 0.31),
        Color(red: 0.37, green: 0.39, blue: 0.42), Color(red: 0.05, green: 0.56, blue: 0.43)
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
            .frame(width: size, height: size).background(color, in: Circle())
            .overlay(alignment: .bottomTrailing) {
                if online {
                    Circle().fill(Theme.accent).frame(width: size * 0.26, height: size * 0.26)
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

/// Нижняя панель экрана: главная кнопка, запасная рядом в той же капсуле и шар Ники справа.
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
            HStack(spacing: 4) {
                Button { Haptics.tap(); primaryAction() } label: {
                    HStack(spacing: 8) {
                        if let primaryIcon { Image(systemName: primaryIcon).font(.headline) }
                        Text(primary).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 20).frame(minHeight: 52)
                    .frame(maxWidth: secondary == nil ? .infinity : nil)
                    .background(Capsule().fill(Theme.accentGradient).opacity(primaryEnabled ? 1 : 0.45))
                    .maketShine()
                    .contentShape(Capsule())
                }
                .buttonStyle(MaketPressStyle())
                .disabled(!primaryEnabled)
                if let secondary, let secondaryAction {
                    Button { Haptics.tap(); secondaryAction() } label: {
                        HStack(spacing: 6) {
                            if let secondaryIcon { Image(systemName: secondaryIcon).font(.headline) }
                            Text(secondary).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .foregroundStyle(Theme.ink)
                        .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 52)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(MaketPressStyle())
                }
            }
            .padding(5)
            .background(Theme.panel, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 0.75))
            .shadow(color: Theme.raisedShadow, radius: 14, x: 0, y: 8)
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
                        HStack(spacing: 5) {
                            if on { Image(systemName: "checkmark").font(.caption.weight(.heavy)) }
                            Text(item.1).font(.subheadline.weight(.semibold)).lineLimit(1)
                        }
                        .foregroundStyle(on ? Theme.onAccent : Theme.ink)
                        .padding(.horizontal, 14).frame(minHeight: 40)
                        .background {
                            if on { Capsule().fill(Theme.accentGradient) } else {
                                Capsule().fill(Theme.panel).overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 0.75))
                            }
                        }
                        .contentShape(Capsule())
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

/// Шапка вкладки по макету: крупное название и круглая кнопка профиля справа, под ним капсула объекта.
struct MWTabTitle: View {
    @EnvironmentObject private var store: AppStore
    let title: String
    var onNewObject: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                Text(title.tr).font(.largeTitle.weight(.heavy)).tracking(-1.1).foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button { Haptics.tap(); store.tab = 4 } label: {
                    Image(systemName: "person").font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
                        .frame(width: 48, height: 48).background(Theme.panel, in: Circle())
                        .overlay(Circle().strokeBorder(Theme.hairline, lineWidth: 0.75))
                        .shadow(color: Theme.cardShadow, radius: 8, x: 0, y: 4)
                }
                .buttonStyle(MaketPressStyle(scale: 0.94))
                .accessibilityLabel(Text("Профиль"))
            }
            Menu {
                ForEach(store.objects) { object in
                    Button { store.selectProject(object.id) } label: {
                        Label(object.displayName, systemImage: object.id == store.activeProjectID ? "checkmark" : "building.2")
                    }
                }
                if let onNewObject {
                    Divider()
                    Button { onNewObject() } label: { Label("Новый объект", systemImage: "plus") }
                }
            } label: {
                HStack(spacing: 10) {
                    Image("i3d_apartment").resizable().scaledToFit().frame(width: 34, height: 34)
                        .background(Theme.gypsum, in: Circle())
                    Text(store.inObject ? store.projectDisplayName : "Без объекта".tr)
                        .font(.headline).foregroundStyle(Theme.ink).lineLimit(1)
                    Image(systemName: "chevron.down").font(.caption.weight(.bold)).foregroundStyle(Theme.muted)
                }
                .padding(.leading, 6).padding(.trailing, 16).frame(minHeight: 48)
                .background(Theme.panel, in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 0.75))
                .shadow(color: Theme.cardShadow, radius: 8, x: 0, y: 4)
            }
        }
    }
}

extension Date {
    /// «пн, 15 дек».
    var mwShort: String { formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) }
}
