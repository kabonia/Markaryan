import SwiftUI

// MARK: - Вид экранов входа
// Жёлтый фон, складной метр и чёрная кнопка — продолжение заставки. От темы приложения эти экраны не зависят.

enum EntryLook {
    static let sun = Color(red: 1, green: 0.769, blue: 0)              // #FFC400
    static let ink = Color(red: 0.090, green: 0.094, blue: 0.102)      // #17181A
    /// Второстепенные слова на жёлтом.
    static let soft = Color(red: 0.353, green: 0.271, blue: 0.031)     // #5A4508
    static let danger = Color(red: 0.612, green: 0.110, blue: 0.078)   // #9C1C14
    static let plate = Color.white.opacity(0.42)
    /// Второстепенные слова и линии на белом.
    static let grey = Color(red: 0.361, green: 0.369, blue: 0.388)     // #5C5E63
    static let line = Color(red: 0.914, green: 0.914, blue: 0.902)     // #E9E9E6
    static let card = RoundedRectangle(cornerRadius: 20, style: .continuous)
}

struct EntryBackdrop: View {
    var body: some View {
        GeometryReader { box in
            RadialGradient(colors: [Color(red: 1, green: 0.859, blue: 0.341), Color(red: 1, green: 0.796, blue: 0.122), EntryLook.sun],
                           center: UnitPoint(x: 0.5, y: 0.22), startRadius: 0, endRadius: max(box.size.width, 1) * 1.1)
        }
        .background(EntryLook.sun)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// Лицо кнопки входа: 54 pt, надпись 18.
struct EntryButtonFace: View {
    enum Look { case main, apple, white, plate, quiet }

    /// Русский ключ.
    let title: String
    var symbol: String?
    var look = Look.main
    var busy = false
    @Environment(\.isEnabled) private var isEnabled

    private var isOff: Bool { !isEnabled && !busy }
    /// Выключенная: бледнеет подложка, а буквы остаются чёрными — их видно и на жёлтом.
    private var ink: Color { !isOff && (look == .main || look == .apple) ? .white : EntryLook.ink }

    var body: some View {
        ZStack {
            HStack(spacing: 10) {
                if look == .white { Image("GoogleG").resizable().scaledToFit().frame(width: 21, height: 21) }
                if let symbol { Image(systemName: symbol).font(.system(size: 19, weight: .semibold)).offset(y: look == .apple ? -1 : 0) }
                Text(title.tr).maketFont(18, .semibold).tracking(-0.2).lineLimit(1).minimumScaleFactor(0.7)
            }
            .opacity(busy ? 0 : 1)
            if busy { ProgressView().tint(ink) }
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 54)
        .background { plate.opacity(isOff ? 0.24 : 1) }
        .contentShape(Rectangle())
    }

    @ViewBuilder private var plate: some View {
        let shape = RoundedRectangle(cornerRadius: 17, style: .continuous)
        switch look {
        case .main: shape.fill(EntryLook.ink).shadow(color: Color(red: 0.27, green: 0.17, blue: 0).opacity(isEnabled ? 0.35 : 0), radius: 10, y: 8)
        case .apple: shape.fill(Color.black).shadow(color: Color(red: 0.27, green: 0.17, blue: 0).opacity(0.35), radius: 10, y: 8)
        case .white: shape.fill(Color.white).overlay { shape.strokeBorder(Color(red: 0.455, green: 0.467, blue: 0.459), lineWidth: 1) }
        case .plate: shape.fill(EntryLook.plate)
        case .quiet: shape.fill(Color(red: 0.937, green: 0.937, blue: 0.929))
        }
    }
}

struct EntryButton: View {
    let title: String
    var symbol: String?
    var look = EntryButtonFace.Look.main
    var busy = false
    let action: () -> Void

    var body: some View {
        Button { Haptics.tap(); action() } label: { EntryButtonFace(title: title, symbol: symbol, look: look, busy: busy) }
            .buttonStyle(PressScaleStyle(scale: 0.97))
    }
}

/// Слова‑кнопка: «Войти как гость», «Отправить ещё раз».
struct EntryLink: View {
    let title: String
    var underlined = false
    let action: () -> Void

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            Text(title.tr).maketFont(16, .semibold).underline(underlined).foregroundStyle(EntryLook.ink)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 4).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
    }
}

/// Белая карточка с полем и линейкой под ним: линейка наполняется, пока набирают.
struct EntryField<Content: View>: View {
    let marks: Int
    /// Сколько набрано, 0…1.
    let filled: Double
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 6) {
            content().frame(minHeight: 46)
            EntryTrack(marks: marks, filled: filled)
        }
        .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 12)
        .background { EntryCard() }
    }
}

struct EntryCard: View {
    var body: some View {
        EntryLook.card.fill(Color.white).shadow(color: Color(red: 0.43, green: 0.27, blue: 0).opacity(0.28), radius: 14, y: 12)
    }
}

/// Деления и полоска под ними, как на заставке.
struct EntryTrack: View {
    let marks: Int
    let filled: Double

    var body: some View {
        Canvas { context, size in
            for index in 0...max(marks, 1) {
                let x = (size.width - 1.8) * CGFloat(index) / CGFloat(max(marks, 1))
                context.fill(Path(CGRect(x: x, y: 0, width: 1.8, height: index % 5 == 0 ? 9 : 5)), with: .color(EntryLook.ink))
            }
        }
        .overlay(alignment: .bottom) {
            Capsule().fill(EntryLook.ink.opacity(0.13)).frame(height: 5.5)
                .overlay { Capsule().fill(EntryLook.ink).scaleEffect(x: min(max(filled, 0), 1), anchor: .leading) }
        }
        .frame(height: 19)
        .animation(.easeOut(duration: 0.25), value: filled)
        .accessibilityHidden(true)
    }
}

/// Лист снизу на экранах входа — белый, с чёрными словами.
struct EntrySheet<Content: View, Actions: View>: View {
    /// Русский ключ.
    let title: String
    @ViewBuilder let content: () -> Content
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(title.tr).maketFont(27, .bold, relativeTo: .title).tracking(-0.9).accessibilityAddTraits(.isHeader)
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 22).padding(.top, 28).padding(.bottom, 12)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        // Крупный шрифт: слова прокручиваются, а кнопки всегда на виду.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 10) { actions() }.padding(.horizontal, 22).padding(.vertical, 12).background(Color.white)
        }
        .foregroundStyle(EntryLook.ink)
        .background(Color.white.ignoresSafeArea())
        .environment(\.colorScheme, .light)
        .preferredColorScheme(.light)
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(34)
    }
}
