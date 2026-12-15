import SwiftUI
import UIKit

// MARK: - «Стекло»: фон, панели, значки, полки
// Главная «Дом» и вкладка «Объекты». Сквозь панели видно мягкие цветные пятна фона; по стеклу бежит блик —
// он сдвигается при прокрутке, как при наклоне телефона. Блик считается из положения панели на экране прямо при
// отрисовке: никаких onChange и состояний на каждый кадр.

/// Фон под стеклом: четыре размытых пятна (мята, небо, персик, фиалка) медленно плывут. «Уменьшение движения» —
/// пятна стоят.
struct MaketGlassBackground: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drift = false

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack {
                Theme.background
                blob(Theme.Glass.blobMint, size: CGSize(width: 340, height: 300), at: CGPoint(x: 80, y: 190), move: CGSize(width: 40, height: 22))
                blob(Theme.Glass.blobSky, size: CGSize(width: 300, height: 280), at: CGPoint(x: w - 40, y: 400), move: CGSize(width: -30, height: 34))
                blob(Theme.Glass.blobPeach, size: CGSize(width: 320, height: 300), at: CGPoint(x: 100, y: 710), move: CGSize(width: 36, height: -24))
                blob(Theme.Glass.blobLilac, size: CGSize(width: 280, height: 260), at: CGPoint(x: w - 60, y: 70), move: CGSize(width: -24, height: 30))
            }
            .frame(width: w, height: geo.size.height)
            .clipped()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 18).repeatForever(autoreverses: true)) { drift = true }
        }
    }

    private func blob(_ color: Color, size: CGSize, at point: CGPoint, move: CGSize) -> some View {
        Ellipse().fill(color)
            .frame(width: size.width, height: size.height)
            .blur(radius: 60)
            .position(x: point.x + (drift ? move.width : 0), y: point.y + (drift ? move.height : 0))
            .scaleEffect(drift ? 1.08 : 1)
    }
}

/// Стеклянная панель: размытие, заливка сверху вниз, светлый край, мягкая тень и блик, который бежит при прокрутке.
struct MaketGlassPanel: ViewModifier {
    var radius: CGFloat = 26
    var dashed = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return content
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(LinearGradient(colors: [Theme.Glass.fillTop, Theme.Glass.fillBottom], startPoint: .topLeading, endPoint: .bottomTrailing))
                }
            }
            .overlay { MaketGlassSheen().allowsHitTesting(false) }
            .clipShape(shape)
            // Тень — снаружи обрезки, иначе её срежет форма.
            .background { shape.fill(Theme.Glass.fillBottom).shadow(color: Theme.Glass.shadow, radius: 15, x: 0, y: 12) }
            .overlay {
                if dashed {
                    shape.strokeBorder(Theme.accent.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                } else {
                    shape.strokeBorder(Theme.Glass.edge, lineWidth: 1)
                }
            }
            .contentShape(shape)
    }
}

/// Блик по стеклу: косая светлая полоса; её место — от высоты панели на экране (прокрутили — блик сдвинулся).
struct MaketGlassSheen: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let screen = max(UIScreen.main.bounds.height, 1)
            let y = reduceMotion ? screen * 0.3 : geo.frame(in: .global).minY
            // 0…1 по экрану → полоса идёт слева направо, пока панель поднимается.
            let k = min(max(1 - y / screen, -0.2), 1.2)
            let w = geo.size.width
            LinearGradient(colors: [Theme.Glass.sheen.opacity(0), Theme.Glass.sheen, Theme.Glass.sheen.opacity(0)],
                           startPoint: .leading, endPoint: .trailing)
                .frame(width: max(w * 0.45, 60), height: geo.size.height * 1.6)
                .rotationEffect(.degrees(20))
                .position(x: -w * 0.3 + k * w * 1.4, y: geo.size.height / 2)
                .blendMode(.softLight)
        }
        .accessibilityHidden(true)
    }
}

extension View {
    /// Стеклянная панель «Стекла» (главная, «Объекты»). `dashed` — пунктирный край («Новый объект»).
    func maketGlass(radius: CGFloat = 26, dashed: Bool = false) -> some View {
        modifier(MaketGlassPanel(radius: radius, dashed: dashed))
    }
}

/// Стеклянный значок (`glass-…` из GlassIcons): матовое стекло с зелёным отсветом, светлый край, тень и редкий блик.
/// `badge` — красный счётчик в углу. Ника — её шар на стеклянной подложке.
struct MaketGlassIcon: View {
    /// Имя без приставки: "scan" → картинка "glass-scan"; "nika" — шар Ники.
    let name: String
    var size: CGFloat = 64
    var badge: Int = 0
    /// Сдвиг блика по времени, чтобы значки на полке вспыхивали по очереди.
    var delay: Double = 0

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sweep = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
        ZStack {
            if name == "nika" {
                shape.fill(LinearGradient(colors: [Theme.Glass.fillTop, Theme.Glass.fillBottom], startPoint: .top, endPoint: .bottom))
                    .background(shape.fill(.ultraThinMaterial))
                NikaOrb(size: size * 0.62)
            } else {
                Image("glass-" + name).resizable().interpolation(.high).scaledToFill()
                    .scaleEffect(1.035)
                    .brightness(scheme == .dark ? -0.12 : 0)
            }
        }
        .frame(width: size, height: size)
        .overlay {
            // Блик пробегает по значку раз в несколько секунд.
            GeometryReader { geo in
                LinearGradient(colors: [Theme.Glass.sheen.opacity(0), Theme.Glass.sheen, Theme.Glass.sheen.opacity(0)],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: geo.size.width * 0.4)
                    .rotationEffect(.degrees(18))
                    .offset(x: sweep ? geo.size.width * 1.3 : -geo.size.width * 0.6)
            }
            .allowsHitTesting(false)
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(Theme.Glass.edge, lineWidth: 1))
        .shadow(color: Theme.Glass.iconShadow, radius: 11, x: 0, y: 10)
        .overlay(alignment: .topTrailing) {
            if badge > 0 {
                Text(verbatim: badge > 99 ? "99+" : "\(badge)")
                    .font(.system(size: 11, weight: .heavy)).foregroundStyle(Color.white)
                    .padding(.horizontal, 5).frame(minWidth: 19, minHeight: 19)
                    .background(Theme.danger, in: Capsule())
                    .offset(x: 4, y: -4)
            }
        }
        .onAppear {
            guard !reduceMotion, !sweep else { return }
            withAnimation(.easeInOut(duration: 1.6).delay(2.5 + delay).repeatForever(autoreverses: false)) { sweep = true }
        }
        .accessibilityHidden(true)
    }
}

/// Кнопка функции на полке: стеклянный значок, название и короткая подпись.
struct MaketGlassFunction: Identifiable {
    let id: String
    let icon: String
    let title: String
    let note: String
    var badge = 0
    let action: () -> Void
}

/// Тон полки.
enum MaketShelfTone {
    case mint, peach, sky, sand, violet

    var ink: Color {
        switch self {
        case .mint: return Theme.Glass.mint
        case .peach: return Theme.Glass.peach
        case .sky: return Theme.Glass.sky
        case .sand: return Theme.Glass.sand
        case .violet: return Theme.Glass.violet
        }
    }

    var glow: Color {
        switch self {
        case .mint: return Theme.Glass.mintGlow
        case .peach: return Theme.Glass.peachGlow
        case .sky: return Theme.Glass.skyGlow
        case .sand: return Theme.Glass.sandGlow
        case .violet: return Theme.Glass.violetGlow
        }
    }
}

/// Полка: стеклянная панель с названием, подписью-плашкой справа и четырьмя функциями в ряд.
struct MaketGlassShelf: View {
    let title: String
    let status: String
    let tone: MaketShelfTone
    let items: [MaketGlassFunction]
    var startIndex = 0

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(title.tr).font(.system(size: 17, weight: .bold)).tracking(-0.2).foregroundStyle(Theme.ink)
                    .lineLimit(1).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 6)
                if !status.isEmpty {
                    Text(status).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(tone.ink)
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(tone.glow.opacity(0.12), in: Capsule())
                }
            }
            .padding(.horizontal, 6)
            HStack(alignment: .top, spacing: 2) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    Button { Haptics.tap(); item.action() } label: {
                        VStack(spacing: 0) {
                            MaketGlassIcon(name: item.icon, size: 64, badge: item.badge, delay: Double(startIndex + index) * 0.35)
                            Text(item.title.tr).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.ink)
                                .lineLimit(1).minimumScaleFactor(0.75)
                                .padding(.top, 8)
                            Text(item.note.tr).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.muted)
                                .lineLimit(1).minimumScaleFactor(0.75)
                                .padding(.top, 1)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.92))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(item.title.tr) + Text(verbatim: ", ") + Text(item.note.tr))
                    .accessibilityValue(item.badge > 0 ? Text(verbatim: "\(item.badge)") : Text(verbatim: ""))
                    .accessibilityAddTraits(.isButton)
                }
            }
        }
        .padding(.horizontal, 12).padding(.top, 14).padding(.bottom, 12)
        .background(alignment: .topTrailing) {
            // Мягкий цветной отсвет полки в углу.
            Ellipse().fill(tone.glow.opacity(scheme == .dark ? 0.2 : 0.14))
                .frame(width: 170, height: 140).blur(radius: 22)
                .offset(x: 30, y: -40)
                .allowsHitTesting(false)
        }
        .maketGlass(radius: 26)
    }
}

/// Кольцо готовности (карточки объектов).
struct MaketProgressRing: View {
    let progress: Double
    var size: CGFloat = 46
    var lineWidth: CGFloat = 5

    var body: some View {
        ZStack {
            Circle().stroke(Theme.track, lineWidth: lineWidth)
            Circle().trim(from: 0, to: min(max(progress, 0), 1))
                .stroke(Theme.accent, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel(Text(verbatim: "\(Int((progress * 100).rounded())) %"))
    }
}

extension MaketPath {
    /// Готовность объекта 0…1: пройденные этапы и доля текущего.
    var overall: Double {
        let count = Double(MaketStage.allCases.count)
        let part = current.map { progress($0) } ?? 0
        return min(1, (Double(doneCount) + part) / count)
    }
}
