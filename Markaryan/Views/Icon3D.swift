import SwiftUI
import UIKit

// Значки функций: по SF Symbol находится функция, а по ней — её живой ролик (`MaketShelfClip`). У символов без ролика
// и на плитках мельче `Icon3D.minSize` — один спокойный вид: чёрный значок на светлой плитке (`GradientIconTile`).

enum Icon3D {
    /// Мельче этого в ролике ничего не разобрать — там остаётся SF Symbol (ячейки списков, чипы 26–32 pt).
    static let minSize: CGFloat = 34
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
        // Свой символ «receipt» есть только в iOS 18.2: на прежних версиях место осталось бы пустым.
        "doc.text.viewfinder": "i3d_receipt",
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

/// Значок функции по SF Symbol вне `GradientIconTile`: кадр её ролика. Ролика нет — пусто; вызывающий показывает
/// свой SF Symbol (`Icon3DImage.has(symbol)`).
struct Icon3DImage: View {
    let symbol: String
    var size: CGFloat = 52

    static func has(_ symbol: String) -> Bool { MaketShelfClip.forSymbol(symbol) != nil }

    var body: some View {
        if let clip = MaketShelfClip.forSymbol(symbol) {
            MaketShelfClipIcon(name: clip, size: size, playing: true)
        }
    }
}

// MARK: - Какая функция за каким значком

/// Таблица «значок → функция»: по картинке прежнего набора `i3d_…` и по частым SF Symbols находится имя функции
/// `glass-<имя>`, а по нему — её ролик `shelf-<имя>` (`MaketShelfClip`). Сами зелёные стеклянные картинки не показываем.
enum GlassIcon {
    /// `i3d_…` → `glass-…`.
    static let byAsset: [String: String] = [
        "i3d_scan": "glass-scan", "i3d_house_scan": "glass-housescan", "i3d_photo_measure": "glass-photomeasure",
        "i3d_tape": "glass-ruler", "i3d_dims": "glass-ruler", "i3d_plan": "glass-draw", "i3d_trace": "glass-draw",
        "i3d_plan_image": "glass-planfoto", "i3d_photo_design": "glass-dphoto", "i3d_template": "glass-template",
        "i3d_docs": "glass-docs", "i3d_photo3d": "glass-photo3d", "i3d_acceptance": "glass-shield",
        "i3d_quote_check": "glass-quotecheck", "i3d_receipt": "glass-receipt", "i3d_gallery": "glass-photo",
        "i3d_walk": "glass-tour", "i3d_360": "glass-tour", "i3d_ai": "glass-ai", "i3d_finish": "glass-finish",
        "i3d_estimate": "glass-smeta", "i3d_full_estimate": "glass-fullestimate", "i3d_house": "glass-house",
        "i3d_studio": "glass-studio", "i3d_facade_site": "glass-facadesite", "i3d_facade": "glass-facade",
        "i3d_magic": "glass-magic", "i3d_parcel": "glass-parcel", "i3d_apartment": "glass-apartment",
        "i3d_reel": "glass-reel", "i3d_roller": "glass-roller", "i3d_materials": "glass-mats", "i3d_slab": "glass-slab",
        "i3d_cart": "glass-cart", "i3d_calculator": "glass-calc", "i3d_box": "glass-box", "i3d_count": "glass-count",
        "i3d_bag": "glass-bag", "i3d_folder": "glass-folder", "i3d_voice": "glass-voice", "i3d_hammer": "glass-hammer",
        "i3d_passport": "glass-passport", "i3d_photo_diary": "glass-photo", "i3d_journal": "glass-journal",
        "i3d_piles": "glass-piles", "i3d_masonry": "glass-masonry", "i3d_screed": "glass-screed",
        "i3d_plaster": "glass-plaster", "i3d_tiles": "glass-tiles", "i3d_rebar": "glass-rebar",
        "i3d_concrete": "glass-concrete", "i3d_drywall": "glass-drywall", "i3d_insulation": "glass-insulation",
        "i3d_fence": "glass-fence", "i3d_metal": "glass-metal",
    ]

    /// Частые SF Symbols без 3D‑картинки, у которых есть понятная стеклянная.
    static let bySymbol: [String: String] = [
        "cart": "glass-cart", "doc.text": "glass-smeta", "doc.text.fill": "glass-smeta",
        "calendar": "glass-cal", "calendar.badge.clock": "glass-cal",
        "person.2": "glass-crew", "person.2.fill": "glass-crew", "person.3": "glass-team", "person.3.fill": "glass-team",
        "creditcard": "glass-pay", "creditcard.fill": "glass-pay", "banknote": "glass-pay", "banknote.fill": "glass-pay",
        "paperplane": "glass-send", "paperplane.fill": "glass-send", "square.and.arrow.up": "glass-send",
        "camera": "glass-photo", "camera.fill": "glass-photo", "photo": "glass-photo", "photo.fill": "glass-photo",
        "photo.on.rectangle": "glass-photo", "archivebox": "glass-archive", "archivebox.fill": "glass-archive",
        "checkmark.shield": "glass-shield", "cube": "glass-studio", "sofa": "glass-finish", "sofa.fill": "glass-finish",
        "mic": "glass-voice", "mic.fill": "glass-voice", "doc.on.doc": "glass-docs", "doc.on.doc.fill": "glass-docs",
        "square.on.square": "glass-variants", "rectangle.on.rectangle": "glass-variants",
        "camera.viewfinder": "glass-photo", "list.bullet.rectangle": "glass-passport",
        "clock.arrow.circlepath": "glass-journal", "chart.line.uptrend.xyaxis": "glass-pay",
    ]

    /// Имя функции `glass-…` по картинке прежнего набора `i3d_…` (или уже `glass-…`) — если у функции есть ролик.
    static func name(forAsset asset: String) -> String? {
        guard let name = byAsset[asset] ?? (asset.hasPrefix("glass-") ? asset : nil) else { return nil }
        return MaketShelfClip.forGlass(name) == nil ? nil : name
    }

    /// Имя функции `glass-…` по SF Symbol; ролик проверяет `MaketShelfClip.forGlass`.
    static func glass(forSymbol symbol: String) -> String? {
        if let direct = bySymbol[symbol] { return direct }
        return Icon3D.assets[symbol].flatMap { byAsset[$0] }
    }

    /// То же для плитки размера `size`; мельче `Icon3D.minSize` — nil (там символ).
    static func name(forSymbol symbol: String, size: CGFloat) -> String? {
        guard size >= Icon3D.minSize, let name = glass(forSymbol: symbol) else { return nil }
        return MaketShelfClip.forGlass(name) == nil ? nil : name
    }
}

/// Плитка функции по имени `glass-…`: ролик функции (мельче 36 pt — его кадр), углы срезаны скруглением плитки.
struct GlassIconImage: View {
    let name: String
    var size: CGFloat = 52
    /// Скругление; по умолчанию — как у плиток приложения.
    var radius: CGFloat? = nil

    var body: some View {
        MaketShelfClipIcon(name: MaketShelfClip.forGlass(name) ?? name, size: size, playing: true, radius: radius)
    }
}
