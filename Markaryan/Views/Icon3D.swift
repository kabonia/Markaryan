import SwiftUI
import UIKit

// «Нереальные» значки функций: свой объёмный 3D‑набор (глянцевая «глина + стекло», изометрия 3/4, свет слева сверху)
// вместо белого SF Symbol на градиентной плитке `GradientIconTile`. Картинки — `Assets.xcassets/Icon3D/<имя>.imageset`
// (384×384, прозрачный фон). Нет картинки или плитка мельче `Icon3D.minSize` — остаётся SF Symbol, как раньше.

enum Icon3D {
    /// Мельче этого 3D‑детали «каши» — там остаётся SF Symbol (ячейки списков, чипы 26–32 pt).
    static let minSize: CGFloat = 34
    /// Доля плитки под 3D‑объект: чуть больше SF Symbol (0,42), объём «выходит» к краям плитки.
    static let scale: CGFloat = 0.80
    /// Общий выключатель (снимки экрана, A/B).
    nonisolated(unsafe) static var enabled = true

    /// SF Symbol → имя картинки набора. Несколько символов одной функции делят одну картинку.
    static let assets: [String: String] = [
        // Главная · «Новый проект»
        "viewfinder": "i3d_scan",
        "camera.metering.matrix": "i3d_scan",
        "scope": "i3d_scan",
        "pencil.and.ruler": "i3d_plan",
        "photo.artframe": "i3d_photo_design",
        "square.grid.2x2.fill": "i3d_template",
        "doc.text.magnifyingglass": "i3d_docs",
        "house.lodge.fill": "i3d_house_scan",
        "camera.aperture": "i3d_photo_measure",
        "ruler": "i3d_tape",
        "ruler.fill": "i3d_tape",
        // Главная · инструменты
        "rotate.3d": "i3d_photo3d",
        "checkmark.seal.fill": "i3d_acceptance",
        "checkmark.shield.fill": "i3d_quote_check",
        "checkmark.shield": "i3d_quote_check",
        "receipt.fill": "i3d_receipt",
        "receipt": "i3d_receipt",
        "photo.on.rectangle.angled": "i3d_gallery",
        // Проект · быстрые плитки, результат дома
        "figure.walk": "i3d_walk",
        "sparkles": "i3d_ai",
        "sparkles.rectangle.stack": "i3d_ai",
        "paintbrush.pointed.fill": "i3d_finish",
        "rublesign": "i3d_estimate",
        "rublesign.circle.fill": "i3d_estimate",
        "house.fill": "i3d_house",
        "cube.fill": "i3d_studio",
        "cube.transparent": "i3d_studio",
        "cube.transparent.fill": "i3d_studio",
        // Дизайн
        "house.and.flag.fill": "i3d_facade_site",
        "doc.viewfinder": "i3d_plan_image",
        "square.dashed": "i3d_dims",
        "point.topleft.down.to.point.bottomright.curvepath": "i3d_trace",
        // Все функции
        "wand.and.stars": "i3d_magic",
        "map.fill": "i3d_parcel",
        "square.split.2x2": "i3d_apartment",
        "view.3d": "i3d_360",
        "film.stack.fill": "i3d_reel",
        "paintroller.fill": "i3d_roller",
        "building.2.fill": "i3d_facade",
        "square.stack.3d.up.fill": "i3d_materials",
        "list.bullet.rectangle.fill": "i3d_full_estimate",
        "square.3.layers.3d": "i3d_slab",
        "cart.fill": "i3d_cart",
        "function": "i3d_calculator",
        "shippingbox.fill": "i3d_box",
        "number": "i3d_count",
        "bag.fill": "i3d_bag",
        "folder.fill": "i3d_folder",
        "waveform": "i3d_voice",
        "hammer.fill": "i3d_hammer",
        "list.clipboard.fill": "i3d_passport",
        "photo.stack.fill": "i3d_photo_diary",
        "text.book.closed.fill": "i3d_journal",
        // Калькуляторы
        "cylinder.split.1x2": "i3d_piles",
        "square.grid.3x3": "i3d_masonry",
        "square.stack.3d.down.right": "i3d_screed",
        "rectangle.fill": "i3d_plaster",
        "paintbrush.pointed": "i3d_finish",
        "square.grid.2x2": "i3d_tiles",
        "line.3.horizontal": "i3d_rebar",
        "house": "i3d_house",
        "drop.halffull": "i3d_concrete",
        "rectangle.split.3x1": "i3d_drywall",
        "thermometer.snowflake": "i3d_insulation",
        "rectangle.split.3x3": "i3d_fence",
        "square.stack.3d.down.right.fill": "i3d_screed",
        "square.grid.3x3.fill": "i3d_masonry",
        "tree.fill": "i3d_facade_site",
        "wrench.and.screwdriver.fill": "i3d_metal",
    ]

    private static let lock = NSLock()
    nonisolated(unsafe) private static var present: [String: Bool] = [:]

    /// Имя картинки для символа, если она есть в каталоге (проверка кэшируется).
    static func asset(for symbol: String) -> String? {
        guard enabled, let name = assets[symbol] else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if let known = present[name] { return known ? name : nil }
        let found = UIImage(named: name) != nil
        present[name] = found
        return found ? name : nil
    }

    /// Картинка для плитки размера `size` — nil, если плитка мелкая или картинки нет.
    static func asset(for symbol: String, size: CGFloat) -> String? {
        size >= minSize ? asset(for: symbol) : nil
    }
}

/// 3D‑объект внутри `GradientIconTile`: мягкая цветная тень палитры снизу и «вздох» — лёгкое покачивание
/// с подскоком (замена `symbolEffect`, у картинки его нет). Касания не ловит, раскладку не двигает.
struct Icon3DGlyph: View {
    let asset: String
    var palette: IconPalette
    var size: CGFloat
    /// Счётчик «вздоха» плитки (тот же, что у SF Symbol).
    var breath: Int = 0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let side = size * Icon3D.scale
        Image(asset)
            .resizable()
            .interpolation(.high)
            .antialiased(true)
            .scaledToFit()
            .frame(width: side, height: side)
            .shadow(color: palette.deep.opacity(0.42), radius: size * 0.035, x: 0, y: size * 0.03)
            .offset(y: -size * 0.02)
            .modifier(Icon3DBreath(trigger: breath, enabled: !reduceMotion))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Покачивание 3D‑значка: −6° → +5° → 0 и подскок 1 → 1,08 → 1 за 0,6 с.
private struct Icon3DBreath: ViewModifier {
    let trigger: Int
    let enabled: Bool

    private struct Pose {
        var angle: Double = 0
        var scale: CGFloat = 1
    }

    @ViewBuilder func body(content: Content) -> some View {
        if enabled {
            content.keyframeAnimator(initialValue: Pose(), trigger: trigger) { view, pose in
                view.rotationEffect(.degrees(pose.angle)).scaleEffect(pose.scale)
            } keyframes: { _ in
                KeyframeTrack(\.angle) {
                    CubicKeyframe(-6, duration: 0.15)
                    CubicKeyframe(5, duration: 0.18)
                    SpringKeyframe(0, duration: 0.27, spring: .bouncy)
                }
                KeyframeTrack(\.scale) {
                    CubicKeyframe(1.08, duration: 0.2)
                    SpringKeyframe(1, duration: 0.4, spring: .bouncy)
                }
            }
        } else {
            content
        }
    }
}

/// Самостоятельный 3D‑значок по SF Symbol (вне `GradientIconTile`): картинка набора с мягкой контактной тенью.
/// Если картинки нет — пусто; вызывающий показывает свой SF Symbol (`Icon3DImage.has(symbol)`).
struct Icon3DImage: View {
    let symbol: String
    var size: CGFloat = 52

    static func has(_ symbol: String) -> Bool { Icon3D.asset(for: symbol) != nil }

    var body: some View {
        if let asset = Icon3D.asset(for: symbol) {
            Image(asset)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: size, height: size)
                .shadow(color: Color.black.opacity(0.18), radius: size * 0.04, x: 0, y: size * 0.035)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}
