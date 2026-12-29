import Foundation
import UIKit
import AVFoundation
import CoreImage
import ImageIO
import Vision

// MARK: - «Видео для клиента»: сборка ролика по сценарию ReelScript
// 1) Озвучка: AVSpeechSynthesizer.write → буферы PCM → настоящая длина речи → сцены и субтитры под голос.
// 2) Кадры 1080 × 1920 или 1920 × 1080, 30 к/с: CoreGraphics рисует прямо в CVPixelBuffer из пула адаптера
//    AVAssetWriter (H.264), медленный наезд, наплывы, субтитры на мягкой тёмной подложке, знак приложения в углу.
// 3) Речь — одной дорожкой AAC (тишина между сценами), звук и видео — в один .mp4 (AVMutableComposition + экспорт).
// Работает не на главном потоке, с прогрессом и отменой; каждый кадр — в своём autoreleasepool.

/// Откуда взять картинку ролика: файл (рендер, фото, кадр прогулки, картинка из приложения) или кадр из видео.
enum ReelAsset: Hashable {
    case file(URL)
    case videoFrame(URL, seconds: Double)

    /// Картинка не больше `maxPixel` по длинной стороне: ImageIO уменьшает сразу при чтении — память не растёт.
    func image(maxPixel: Int) async -> CGImage? {
        switch self {
        case .file(let url):
            return await Task.detached(priority: .userInitiated) { ReelImages.downsample(url, maxPixel: maxPixel) }.value
        case .videoFrame(let url, let seconds):
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: maxPixel, height: maxPixel)
            let tolerance = CMTime(seconds: 0.4, preferredTimescale: 600)
            generator.requestedTimeToleranceBefore = tolerance
            generator.requestedTimeToleranceAfter = tolerance
            return try? await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
        }
    }
}

enum ReelImages {
    static func downsample(_ url: URL, maxPixel: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: maxPixel]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Маленькая размытая копия — фон карточки сметы (растягивается на весь кадр, размытие скрывает увеличение).
    static func blurred(_ image: CGImage) -> CGImage? {
        let input = CIImage(cgImage: image)
        let longest = max(input.extent.width, input.extent.height)
        guard longest > 0 else { return nil }
        let scale = min(1, 360 / longest)
        let small = input.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let output = small.clampedToExtent().applyingGaussianBlur(sigma: 10).cropped(to: small.extent)
        return CIContext(options: nil).createCGImage(output, from: small.extent)
    }
}

/// Цвета ролика — те же, что токены дня (Theme), но в UIColor: рисуем не на главном потоке.
private enum ReelInk {
    private static func rgb(_ hex: UInt32) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    /// Текст на белой карточке.
    static let accent = rgb(0x55585D)
    /// Жёлтая заливка полос и знака.
    static let signal = rgb(0xFFC400)
    static let ink = rgb(0x17181A)
    static let muted = rgb(0x55585D)
    static let track = rgb(0xECECE9)
    static let shade = rgb(0x0B0C0D)
    /// Финал: графит, чуть светлее сверху.
    static let hero = [rgb(0x2B2D31), rgb(0x1F2124), rgb(0x17181A)]
}

/// Холст кадра: контекст с началом координат слева сверху и единица масштаба (1 — кадр 1080 по короткой стороне).
private struct ReelCanvas {
    let ctx: CGContext
    let size: CGSize
    var unit: CGFloat { min(size.width, size.height) / 1080 }
    var vertical: Bool { size.height > size.width * 1.05 }
    /// Вертикальный и квадратный: поля узкие, текст во всю ширину.
    var narrow: Bool { size.height > size.width * 0.95 }
    var bounds: CGRect { CGRect(origin: .zero, size: size) }
}

// MARK: - Кадр ролика

/// Рисует кадр ролика в момент t. Один и тот же код — для видео и для превью любого размера.
struct ReelFrameRenderer {
    let script: ReelScript
    /// Картинки по номерам `script.stills`.
    let images: [CGImage?]
    /// Размытые копии (по номеру картинки) — фон карточки сметы.
    let blurred: [Int: CGImage]
    let mark: CGImage?
    let logo: CGImage?
    var quality: CGInterpolationQuality = .medium

    static let colorSpace: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    /// Кадр — в буфер видео (32BGRA).
    func render(into buffer: CVPixelBuffer, time: Double) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: Self.colorSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return }
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        draw(in: ctx, size: CGSize(width: width, height: height), time: time)
    }

    /// Кадр‑картинка (превью раскадровки).
    func poster(size: CGSize, time: Double) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            draw(in: context.cgContext, size: size, time: time)
        }
    }

    /// Рисует в контекст с началом координат слева сверху (как в UIKit).
    func draw(in ctx: CGContext, size: CGSize, time t: Double) {
        UIGraphicsPushContext(ctx)
        defer { UIGraphicsPopContext() }
        let canvas = ReelCanvas(ctx: ctx, size: size)
        ctx.setFillColor(UIColor.black.cgColor)
        ctx.fill(canvas.bounds)
        ctx.interpolationQuality = quality
        var ctaAlpha = 0.0
        for item in script.visible(at: t) where script.scenes.indices.contains(item.index) {
            let scene = script.scenes[item.index]
            if scene.kind == .cta { ctaAlpha = max(ctaAlpha, item.alpha) }
            let local = max(0, t - scene.start)
            if item.alpha < 0.999 {
                ctx.saveGState()
                ctx.setAlpha(CGFloat(item.alpha))
                ctx.beginTransparencyLayer(auxiliaryInfo: nil)
                drawScene(scene, progress: item.progress, local: local, canvas)
                ctx.endTransparencyLayer()
                ctx.restoreGState()
            } else {
                drawScene(scene, progress: item.progress, local: local, canvas)
            }
        }
        if ctaAlpha < 0.99 { drawMark(canvas, alpha: 1 - ctaAlpha) }
        if let shown = script.caption(at: t) { drawCaption(shown.caption, alpha: shown.alpha, canvas) }
    }

    private func drawScene(_ scene: ReelScene, progress: Double, local: Double, _ c: ReelCanvas) {
        switch scene.kind {
        case .title: drawTitle(scene, progress: progress, local: local, c)
        case .image: drawImageScene(scene, progress: progress, local: local, c)
        case .estimate: drawEstimate(scene, local: local, c)
        case .cta: drawCTA(scene, local: local, c)
        case .compare: drawCompare(scene, progress: progress, local: local, c)
        }
    }

    /// Шторка: слева «стало», справа «было», оба кадра едут одинаково.
    private func drawCompare(_ scene: ReelScene, progress: Double, local: Double, _ c: ReelCanvas) {
        let u = c.unit, w = c.size.width, h = c.size.height
        if !drawPhoto(scene.still, move: scene.move, progress: progress, c) { drawHero(c) }
        let x = w * CGFloat(ReelWipe.after(at: local, duration: scene.duration))
        if x > 0.5 {
            c.ctx.saveGState()
            c.ctx.clip(to: CGRect(x: 0, y: 0, width: x, height: h))
            _ = drawPhoto(scene.other, move: scene.move, progress: progress, c)
            c.ctx.restoreGState()
        }
        topShade(c)
        if x > 1, x < w - 1 {
            c.ctx.setFillColor(UIColor.white.cgColor)
            c.ctx.fill(CGRect(x: x - 3 * u, y: 0, width: 6 * u, height: h))
        }
        // Слово живёт на своей половине и гаснет, когда ей не хватает места.
        let font = UIFont.systemFont(ofSize: 44 * u, weight: .heavy), top = markOrigin(c).y + 92 * u, margin = markOrigin(c).x
        func word(_ text: String, right: Bool, room: CGFloat) {
            let label = attributed(text, font: font, color: right ? .white : ReelInk.ink), size = label.size()
            let box = CGSize(width: ceil(size.width) + 44 * u, height: ceil(size.height) + 20 * u)
            let alpha = min(1, max(0, (room - box.width - margin) / (40 * u)))
            guard alpha > 0.01 else { return }
            let rect = CGRect(x: right ? w - margin - box.width : margin, y: top, width: box.width, height: box.height)
            c.ctx.saveGState()
            c.ctx.setAlpha(alpha)
            let tone = right ? UIColor.black.withAlphaComponent(0.5) : ReelInk.signal
            tone.setFill()
            UIBezierPath(roundedRect: rect, cornerRadius: rect.height / 2).fill()
            label.draw(at: CGPoint(x: rect.minX + 22 * u, y: rect.minY + 10 * u))
            c.ctx.restoreGState()
        }
        word(scene.headline, right: false, room: x)
        word(scene.kicker, right: true, room: w - x)
    }

    // MARK: Сцены

    private func drawTitle(_ scene: ReelScene, progress: Double, local: Double, _ c: ReelCanvas) {
        if !drawPhoto(scene.still, move: scene.move, progress: progress, c) { drawHero(c) }
        let u = c.unit, w = c.size.width, h = c.size.height
        shade(c, from: h * (c.vertical ? 0.36 : 0.28), to: h, top: 0, bottom: 0.84)
        topShade(c)

        let margin = (c.narrow ? 72 : 110) * u
        let width = c.narrow ? w - margin * 2 : min(w * 0.62, w - margin * 2)
        let bottom = c.vertical ? h * 0.76 : h - 118 * u

        // Капсулы фактов: площадь, комнаты, этажи, стиль.
        let chipFont = UIFont.systemFont(ofSize: 32 * u, weight: .semibold)
        let chipPad = CGSize(width: 22 * u, height: 12 * u), gap = 12 * u
        var rows: [[(NSAttributedString, CGSize)]] = [[]]
        var rowWidth: CGFloat = 0
        for item in scene.items {
            let label = attributed(item, font: chipFont, color: .white)
            let size = label.size()
            let chip = CGSize(width: ceil(size.width) + chipPad.width * 2, height: ceil(size.height) + chipPad.height * 2)
            if rowWidth > 0 && rowWidth + gap + chip.width > width { rows.append([]); rowWidth = 0 }
            rows[rows.count - 1].append((label, chip))
            rowWidth += (rowWidth > 0 ? gap : 0) + chip.width
        }
        rows = rows.filter { !$0.isEmpty }
        let chipHeight = rows.first?.first?.1.height ?? 0
        let chipsBlock = rows.isEmpty ? 0 : CGFloat(rows.count) * chipHeight + CGFloat(rows.count - 1) * gap

        // Название: до трёх строк, длинное — мельче.
        var size = (c.vertical ? 104 : 100) * u
        var headline = attributed(scene.headline, font: .systemFont(ofSize: size, weight: .heavy), color: .white, kern: -0.022 * size, lineHeight: size * 1.04)
        var headlineSize = measure(headline, width: width)
        while headlineSize.height > size * 1.04 * 3.2 && size > 56 * u {
            size *= 0.9
            headline = attributed(scene.headline, font: .systemFont(ofSize: size, weight: .heavy), color: .white, kern: -0.022 * size, lineHeight: size * 1.04)
            headlineSize = measure(headline, width: width)
        }
        let kicker = attributed(scene.kicker, font: .systemFont(ofSize: 30 * u, weight: .heavy), color: ReelInk.signal, kern: 3 * u)
        let kickerSize = measure(kicker, width: width)

        let chipsTop = bottom - chipsBlock
        let headlineTop = chipsTop - (chipsBlock > 0 ? 30 * u : 0) - headlineSize.height
        let kickerTop = headlineTop - 16 * u - kickerSize.height

        withShadow(c, blur: 18 * u, alpha: 0.35) {
            let k = ReelEase.appear(local, start: 0.1, length: 0.6)
            draw(kicker, in: CGRect(x: margin, y: kickerTop + (1 - k) * 30 * u, width: width, height: kickerSize.height), alpha: k, c)
            let a = ReelEase.appear(local, start: 0.22, length: 0.7)
            draw(headline, in: CGRect(x: margin, y: headlineTop + (1 - a) * 44 * u, width: width, height: headlineSize.height + 4 * u), alpha: a, c)
        }
        var y = chipsTop
        for (rowIndex, row) in rows.enumerated() {
            var x = margin
            for (index, chip) in row.enumerated() {
                let appear = ReelEase.appear(local, start: 0.45 + Double(rowIndex * 3 + index) * 0.07, length: 0.5)
                let rect = CGRect(x: x, y: y + (1 - appear) * 24 * u, width: chip.1.width, height: chip.1.height)
                c.ctx.saveGState()
                c.ctx.setAlpha(CGFloat(appear))
                let capsule = UIBezierPath(roundedRect: rect, cornerRadius: rect.height / 2)
                UIColor.white.withAlphaComponent(0.16).setFill()
                capsule.fill()
                UIColor.white.withAlphaComponent(0.38).setStroke()
                capsule.lineWidth = 1.5 * u
                capsule.stroke()
                chip.0.draw(at: CGPoint(x: rect.minX + chipPad.width, y: rect.minY + chipPad.height))
                c.ctx.restoreGState()
                x += chip.1.width + gap
            }
            y += chipHeight + gap
        }
    }

    private func drawImageScene(_ scene: ReelScene, progress: Double, local: Double, _ c: ReelCanvas) {
        if !drawPhoto(scene.still, move: scene.move, progress: progress, c) { drawHero(c) }
        let u = c.unit, h = c.size.height
        shade(c, from: h * 0.52, to: h, top: 0, bottom: 0.5)
        topShade(c)
        guard !scene.headline.isEmpty else { return }
        // Подпись кадра — стеклянная капсула с «живой» мятной точкой под знаком приложения.
        let appear = min(ReelEase.appear(local, start: 0.3, length: 0.5), ReelEase.out((scene.duration - local - 0.15) / 0.4))
        guard appear > 0.01 else { return }
        let label = attributed(scene.headline, font: .systemFont(ofSize: 34 * u, weight: .bold), color: .white)
        let size = label.size()
        let dot = 14 * u
        let pad = CGSize(width: 24 * u, height: 13 * u)
        let origin = markOrigin(c)
        let rect = CGRect(x: origin.x, y: origin.y + 64 * u + 26 * u + (1 - appear) * 16 * u,
                          width: ceil(size.width) + pad.width * 2 + dot + 12 * u, height: ceil(size.height) + pad.height * 2)
        c.ctx.saveGState()
        c.ctx.setAlpha(CGFloat(appear))
        let capsule = UIBezierPath(roundedRect: rect, cornerRadius: rect.height / 2)
        UIColor.black.withAlphaComponent(0.38).setFill()
        capsule.fill()
        UIColor.white.withAlphaComponent(0.22).setStroke()
        capsule.lineWidth = 1.2 * u
        capsule.stroke()
        let dotRect = CGRect(x: rect.minX + pad.width, y: rect.midY - dot / 2, width: dot, height: dot)
        ReelInk.signal.withAlphaComponent(0.3).setFill()
        UIBezierPath(ovalIn: dotRect.insetBy(dx: -4 * u, dy: -4 * u)).fill()
        ReelInk.signal.setFill()
        UIBezierPath(ovalIn: dotRect).fill()
        label.draw(at: CGPoint(x: dotRect.maxX + 12 * u, y: rect.minY + pad.height))
        c.ctx.restoreGState()
    }

    private func drawEstimate(_ scene: ReelScene, local: Double, _ c: ReelCanvas) {
        let u = c.unit, w = c.size.width, h = c.size.height
        if let index = scene.still, let background = blurred[index] {
            let zoom = 1.08 + 0.05 * CGFloat(min(1, local / 6))
            drawImage(background, in: fill(background, in: c.bounds, zoom: zoom), c)
            c.ctx.setFillColor(UIColor.black.withAlphaComponent(0.34).cgColor)
            c.ctx.fill(c.bounds)
        } else {
            drawHero(c)
        }
        let cardWidth = c.narrow ? w - 64 * u * 2 : min(w * 0.52, 1000 * u)
        let pad = 56 * u
        let inner = cardWidth - pad * 2

        let kicker = attributed(scene.kicker, font: .systemFont(ofSize: 28 * u, weight: .heavy), color: ReelInk.accent, kern: 3 * u)
        let kickerHeight = measure(kicker, width: inner).height
        // Сумма «бежит» от нуля; шрифт подбирается по итоговой сумме, чтобы строка не прыгала.
        let total = script.facts.estimateTotal ?? 0
        var totalSize = (c.vertical ? 92 : 84) * u
        let finalText = attributed(scene.headline, font: .monospacedDigitSystemFont(ofSize: totalSize, weight: .heavy), color: ReelInk.ink, kern: -0.02 * totalSize)
        let finalWidth = finalText.size().width
        if finalWidth > inner { totalSize *= inner / finalWidth }
        let running = total * ReelEase.out((local - 0.35) / 1.3)
        let shownTotal = local >= 1.65 ? scene.headline : ReelText.money(running, currency: script.facts.currency, language: script.language)
        let totalText = attributed(shownTotal, font: .monospacedDigitSystemFont(ofSize: totalSize, weight: .heavy), color: ReelInk.ink, kern: -0.02 * totalSize)
        let totalHeight = ceil(totalText.size().height)
        let detail = scene.detail.isEmpty ? nil : attributed(scene.detail, font: .systemFont(ofSize: 32 * u, weight: .medium), color: ReelInk.muted)
        let detailHeight = detail.map { measure($0, width: inner).height } ?? 0

        let rowFont = UIFont.systemFont(ofSize: 30 * u, weight: .semibold)
        let amountFont = UIFont.monospacedDigitSystemFont(ofSize: 30 * u, weight: .bold)
        let rowText = ceil(rowFont.lineHeight)
        let bar = 12 * u, rowGap = 26 * u
        let rowHeight = rowText + 12 * u + bar
        let rowsBlock = scene.rows.isEmpty ? 0 : 40 * u + CGFloat(scene.rows.count) * rowHeight + CGFloat(scene.rows.count - 1) * rowGap

        let cardHeight = pad + kickerHeight + 14 * u + totalHeight + (detail == nil ? 0 : 8 * u + detailHeight) + rowsBlock + pad
        let appear = ReelEase.appear(local, start: 0.05, length: 0.55)
        let center = c.vertical ? h * 0.46 : h * 0.5
        let card = CGRect(x: (w - cardWidth) / 2, y: center - cardHeight / 2 + (1 - appear) * 70 * u, width: cardWidth, height: cardHeight)

        c.ctx.saveGState()
        c.ctx.setAlpha(CGFloat(appear))
        let shape = UIBezierPath(roundedRect: card, cornerRadius: 44 * u)
        c.ctx.saveGState()
        c.ctx.setShadow(offset: .zero, blur: 60 * u, color: UIColor.black.withAlphaComponent(0.32).cgColor)
        UIColor.white.setFill()
        shape.fill()
        c.ctx.restoreGState()

        var y = card.minY + pad
        draw(kicker, in: CGRect(x: card.minX + pad, y: y, width: inner, height: kickerHeight), alpha: 1, c)
        y += kickerHeight + 14 * u
        totalText.draw(at: CGPoint(x: card.minX + pad, y: y))
        y += totalHeight
        if let detail {
            y += 8 * u
            draw(detail, in: CGRect(x: card.minX + pad, y: y, width: inner, height: detailHeight), alpha: 1, c)
            y += detailHeight
        }
        if !scene.rows.isEmpty {
            y += 20 * u
            ReelInk.track.setFill()
            UIBezierPath(rect: CGRect(x: card.minX + pad, y: y, width: inner, height: max(1, 2 * u))).fill()
            y += 20 * u
            for (index, row) in scene.rows.enumerated() {
                let amount = attributed(row.amount, font: amountFont, color: ReelInk.ink)
                let amountWidth = ceil(amount.size().width)
                let title = attributed(row.title, font: rowFont, color: ReelInk.ink, truncate: true)
                draw(title, in: CGRect(x: card.minX + pad, y: y, width: inner - amountWidth - 20 * u, height: rowText), alpha: 1, c)
                amount.draw(at: CGPoint(x: card.maxX - pad - amountWidth, y: y))
                let track = CGRect(x: card.minX + pad, y: y + rowText + 12 * u, width: inner, height: bar)
                ReelInk.track.setFill()
                UIBezierPath(roundedRect: track, cornerRadius: bar / 2).fill()
                let grow = ReelEase.appear(local, start: 0.6 + Double(index) * 0.12, length: 0.7)
                let filled = CGRect(x: track.minX, y: track.minY, width: max(bar, track.width * CGFloat(row.share * grow)), height: bar)
                if grow > 0.01 { fillGradient(UIBezierPath(roundedRect: filled, cornerRadius: bar / 2), colors: [ReelInk.signal, ReelInk.signal], horizontal: filled, c) }
                y += rowHeight + rowGap
            }
        }
        c.ctx.restoreGState()
    }

    private func drawCTA(_ scene: ReelScene, local: Double, _ c: ReelCanvas) {
        drawHero(c)
        let u = c.unit, w = c.size.width, h = c.size.height
        // Мягкое светлое пятно за знаком.
        if let glow = CGGradient(colorsSpace: Self.colorSpace, colors: [UIColor.white.withAlphaComponent(0.2).cgColor, UIColor.white.withAlphaComponent(0).cgColor] as CFArray,
                                 locations: [0, 1]) {
            let center = CGPoint(x: w / 2, y: h * (c.vertical ? 0.34 : 0.3))
            c.ctx.drawRadialGradient(glow, startCenter: center, startRadius: 0, endCenter: center, endRadius: min(w, h) * 0.7, options: [])
        }
        let width = w - (c.narrow ? 90 : 300) * u * 2
        let markSize = (c.vertical ? 220 : 170) * u
        let headlineSize = (c.vertical ? 66 : 60) * u
        let headline = attributed(scene.headline, font: .systemFont(ofSize: headlineSize, weight: .heavy), color: .white, kern: -0.02 * headlineSize,
                                  alignment: .center, lineHeight: headlineSize * 1.1)
        let headlineHeight = measure(headline, width: width).height
        let lines: [NSAttributedString] = scene.items.enumerated().map { index, line in
            switch index {
            case 0: return attributed(line, font: .systemFont(ofSize: 46 * u, weight: .bold), color: .white, alignment: .center)
            case 1: return attributed(line, font: .monospacedDigitSystemFont(ofSize: 42 * u, weight: .semibold), color: UIColor.white.withAlphaComponent(0.95), alignment: .center)
            default: return attributed(line, font: .systemFont(ofSize: 36 * u, weight: .semibold), color: ReelInk.signal, alignment: .center)
            }
        }
        let lineHeights = lines.map { measure($0, width: width).height }
        let logoHeight: CGFloat = (logo != nil && !scene.items.isEmpty) ? 120 * u : 0
        let block = markSize + 48 * u + headlineHeight + (lines.isEmpty ? 0 : 44 * u + logoHeight + (logoHeight > 0 ? 26 * u : 0)
                                                           + lineHeights.reduce(0, +) + CGFloat(max(0, lines.count - 1)) * 12 * u)
        var y = (h - block) / 2 - (c.vertical ? h * 0.04 : 0)

        // Знак приложения «выпрыгивает».
        let pop = ReelEase.back(min(1, local / 0.6))
        let markAlpha = ReelEase.appear(local, start: 0, length: 0.35)
        let scale = 0.82 + 0.18 * CGFloat(pop)
        let markRect = CGRect(x: w / 2 - markSize * scale / 2, y: y + markSize * (1 - scale) / 2, width: markSize * scale, height: markSize * scale)
        c.ctx.saveGState()
        c.ctx.setAlpha(CGFloat(markAlpha))
        c.ctx.saveGState()
        c.ctx.setShadow(offset: .zero, blur: 40 * u, color: UIColor.black.withAlphaComponent(0.3).cgColor)
        UIColor.white.setFill()
        UIBezierPath(roundedRect: markRect.insetBy(dx: -6 * u, dy: -6 * u), cornerRadius: markRect.width * 0.25 + 6 * u).fill()
        c.ctx.restoreGState()
        if let mark {
            c.ctx.saveGState()
            UIBezierPath(roundedRect: markRect, cornerRadius: markRect.width * 0.24).addClip()
            drawImage(mark, in: markRect, c)
            c.ctx.restoreGState()
        } else {
            fillGradient(UIBezierPath(roundedRect: markRect, cornerRadius: markRect.width * 0.24), colors: [ReelInk.signal, ReelInk.signal], horizontal: nil, c)
        }
        c.ctx.restoreGState()
        y += markSize + 48 * u

        let a = ReelEase.appear(local, start: 0.2, length: 0.55)
        let drop = CGFloat(1 - a) * 30 * u
        withShadow(c, blur: 16 * u, alpha: 0.25) {
            draw(headline, in: CGRect(x: (w - width) / 2, y: y + drop, width: width, height: headlineHeight + 4 * u), alpha: a, c)
        }
        y += headlineHeight
        guard !lines.isEmpty else { return }
        y += 44 * u
        if logoHeight > 0, let logo {
            let ratio = CGFloat(logo.width) / CGFloat(max(1, logo.height))
            let logoWidth = min(width * 0.6, logoHeight * ratio)
            let tile = CGRect(x: w / 2 - logoWidth / 2 - 22 * u, y: y - 14 * u, width: logoWidth + 44 * u, height: logoHeight + 28 * u)
            let la = ReelEase.appear(local, start: 0.35, length: 0.5)
            c.ctx.saveGState()
            c.ctx.setAlpha(CGFloat(la))
            UIColor.white.setFill()
            UIBezierPath(roundedRect: tile, cornerRadius: 26 * u).fill()
            drawImage(logo, in: CGRect(x: w / 2 - logoWidth / 2, y: y, width: logoWidth, height: logoWidth / max(ratio, 0.01)).fitting(height: logoHeight), c)
            c.ctx.restoreGState()
            y += logoHeight + 26 * u
        }
        for (index, line) in lines.enumerated() {
            let la = ReelEase.appear(local, start: 0.42 + Double(index) * 0.1, length: 0.5)
            draw(line, in: CGRect(x: (w - width) / 2, y: y + (1 - la) * 20 * u, width: width, height: lineHeights[index] + 2 * u), alpha: la, c)
            y += lineHeights[index] + 12 * u
        }
    }

    // MARK: Знак и субтитры

    private func markOrigin(_ c: ReelCanvas) -> CGPoint {
        let u = c.unit
        return CGPoint(x: (c.vertical ? 60 : 56) * u, y: c.vertical ? c.size.height * 0.085 : 48 * u)
    }

    /// Знак приложения слева сверху: иконка и название.
    private func drawMark(_ c: ReelCanvas, alpha: Double) {
        guard alpha > 0.01 else { return }
        let u = c.unit
        let origin = markOrigin(c)
        let side = 64 * u
        let icon = CGRect(x: origin.x, y: origin.y, width: side, height: side)
        c.ctx.saveGState()
        c.ctx.setAlpha(CGFloat(alpha))
        if let mark {
            c.ctx.saveGState()
            UIBezierPath(roundedRect: icon, cornerRadius: side * 0.24).addClip()
            drawImage(mark, in: icon, c)
            c.ctx.restoreGState()
        } else {
            fillGradient(UIBezierPath(roundedRect: icon, cornerRadius: side * 0.24), colors: [ReelInk.signal, ReelInk.signal], horizontal: nil, c)
        }
        let name = attributed(script.language.brand, font: .systemFont(ofSize: 32 * u, weight: .bold), color: UIColor.white.withAlphaComponent(0.95))
        let size = name.size()
        withShadow(c, blur: 12 * u, alpha: 0.4) {
            name.draw(at: CGPoint(x: icon.maxX + 16 * u, y: icon.midY - size.height / 2))
        }
        c.ctx.restoreGState()
    }

    /// Субтитр: 1–2 строки по центру на мягкой тёмной подложке; вертикальный ролик — выше нижних кнопок Reels.
    private func drawCaption(_ caption: ReelCaption, alpha: Double, _ c: ReelCanvas) {
        guard alpha > 0.01, !caption.lines.isEmpty else { return }
        let u = c.unit, w = c.size.width, h = c.size.height
        let pad = CGSize(width: 30 * u, height: 16 * u)
        let maxWidth = w - (c.narrow ? 90 : 300) * u * 2 - pad.width * 2
        var fontSize = (c.vertical ? 54 : 46) * u
        let widest = caption.lines.map { attributed($0, font: .systemFont(ofSize: fontSize, weight: .bold), color: .white).size().width }.max() ?? 0
        if widest > maxWidth { fontSize *= maxWidth / widest }
        let text = attributed(caption.lines.joined(separator: "\n"), font: .systemFont(ofSize: fontSize, weight: .bold), color: .white,
                              alignment: .center, lineHeight: fontSize * 1.2)
        let size = measure(text, width: maxWidth + 2)
        let bottom = c.vertical ? h * 0.79 : h - 64 * u
        let box = CGRect(x: (w - size.width) / 2 - pad.width, y: bottom - size.height - pad.height * 2,
                         width: size.width + pad.width * 2, height: size.height + pad.height * 2)
        c.ctx.saveGState()
        c.ctx.setAlpha(CGFloat(alpha))
        UIColor.black.withAlphaComponent(0.56).setFill()
        UIBezierPath(roundedRect: box, cornerRadius: 24 * u).fill()
        text.draw(with: box.insetBy(dx: pad.width, dy: pad.height), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        c.ctx.restoreGState()
    }

    // MARK: Помощники рисования

    /// Картинка сцены с медленным наездом; false — картинки нет.
    private func drawPhoto(_ index: Int?, move: ReelMove?, progress: Double, _ c: ReelCanvas) -> Bool {
        guard let index, images.indices.contains(index), let image = images[index], image.width > 0, image.height > 0 else { return false }
        let imageAspect = Double(image.width) / Double(image.height)
        let path = move ?? ReelMove(from: ReelFocus(x: 0.5, y: 0.5, zoom: 1), to: ReelFocus(x: 0.5, y: 0.5, zoom: 1.08))
        let crop = path.crop(imageAspect: imageAspect, frameAspect: Double(c.size.width / c.size.height), progress: progress)
        let pixelWidth = CGFloat(image.width), pixelHeight = CGFloat(image.height)
        let scale = c.size.width / max(1, CGFloat(crop.width) * pixelWidth)
        let rect = CGRect(x: -CGFloat(crop.x) * pixelWidth * scale, y: -CGFloat(crop.y) * pixelHeight * scale,
                          width: pixelWidth * scale, height: pixelHeight * scale)
        drawImage(image, in: rect, c)
        return true
    }

    /// CGImage в контексте с началом слева сверху: переворачиваем только на время рисования.
    private func drawImage(_ image: CGImage, in rect: CGRect, _ c: ReelCanvas) {
        c.ctx.saveGState()
        c.ctx.translateBy(x: rect.minX, y: rect.maxY)
        c.ctx.scaleBy(x: 1, y: -1)
        c.ctx.draw(image, in: CGRect(origin: .zero, size: rect.size))
        c.ctx.restoreGState()
    }

    /// Прямоугольник, которым картинка заполняет `bounds` (с запасом `zoom`).
    private func fill(_ image: CGImage, in bounds: CGRect, zoom: CGFloat) -> CGRect {
        let scale = max(bounds.width / CGFloat(max(1, image.width)), bounds.height / CGFloat(max(1, image.height))) * zoom
        let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        return CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2, width: size.width, height: size.height)
    }

    /// Графитовый фон финала 135°.
    private func drawHero(_ c: ReelCanvas) {
        guard let gradient = CGGradient(colorsSpace: Self.colorSpace, colors: ReelInk.hero.map(\.cgColor) as CFArray, locations: [0, 0.5, 1]) else { return }
        c.ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: c.size.width, y: c.size.height), options: [])
    }

    /// Затемнение по вертикали от прозрачного к тёмному (#060E16).
    private func shade(_ c: ReelCanvas, from y0: CGFloat, to y1: CGFloat, top: CGFloat, bottom: CGFloat) {
        guard let gradient = CGGradient(colorsSpace: Self.colorSpace,
                                        colors: [ReelInk.shade.withAlphaComponent(top).cgColor, ReelInk.shade.withAlphaComponent(bottom).cgColor] as CFArray,
                                        locations: [0, 1]) else { return }
        c.ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: y0), end: CGPoint(x: 0, y: y1), options: [.drawsAfterEndLocation])
    }

    /// Лёгкое затемнение сверху — под знаком приложения.
    private func topShade(_ c: ReelCanvas) {
        guard let gradient = CGGradient(colorsSpace: Self.colorSpace,
                                        colors: [UIColor.black.withAlphaComponent(0.34).cgColor, UIColor.black.withAlphaComponent(0).cgColor] as CFArray,
                                        locations: [0, 1]) else { return }
        c.ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: c.size.height * (c.vertical ? 0.2 : 0.26)), options: [])
    }

    private func fillGradient(_ path: UIBezierPath, colors: [UIColor], horizontal rect: CGRect?, _ c: ReelCanvas) {
        guard let gradient = CGGradient(colorsSpace: Self.colorSpace, colors: colors.map(\.cgColor) as CFArray, locations: [0, 1]) else { return }
        let box = rect ?? path.bounds
        c.ctx.saveGState()
        path.addClip()
        if rect != nil {
            c.ctx.drawLinearGradient(gradient, start: CGPoint(x: box.minX, y: box.midY), end: CGPoint(x: box.maxX, y: box.midY), options: [])
        } else {
            c.ctx.drawLinearGradient(gradient, start: CGPoint(x: box.minX, y: box.minY), end: CGPoint(x: box.maxX, y: box.maxY), options: [])
        }
        c.ctx.restoreGState()
    }

    private func withShadow(_ c: ReelCanvas, blur: CGFloat, alpha: CGFloat, _ body: () -> Void) {
        c.ctx.saveGState()
        c.ctx.setShadow(offset: .zero, blur: blur, color: UIColor.black.withAlphaComponent(alpha).cgColor)
        body()
        c.ctx.restoreGState()
    }

    private func attributed(_ string: String, font: UIFont, color: UIColor, kern: CGFloat = 0, alignment: NSTextAlignment = .left,
                            lineHeight: CGFloat? = nil, truncate: Bool = false) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineBreakMode = truncate ? .byTruncatingTail : .byWordWrapping
        if let lineHeight {
            paragraph.minimumLineHeight = lineHeight
            paragraph.maximumLineHeight = lineHeight
        }
        return NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color, .kern: kern, .paragraphStyle: paragraph])
    }

    private func measure(_ text: NSAttributedString, width: CGFloat) -> CGSize {
        let rect = text.boundingRect(with: CGSize(width: max(1, width), height: .greatestFiniteMagnitude),
                                     options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        return CGSize(width: ceil(rect.width), height: ceil(rect.height))
    }

    private func draw(_ text: NSAttributedString, in rect: CGRect, alpha: Double, _ c: ReelCanvas) {
        guard alpha > 0.01 else { return }
        c.ctx.saveGState()
        c.ctx.setAlpha(CGFloat(alpha))
        text.draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        c.ctx.restoreGState()
    }
}

private extension CGRect {
    /// Тот же центр, высота не больше `height` (пропорции сохраняются).
    func fitting(height limit: CGFloat) -> CGRect {
        guard height > limit, height > 0 else { return self }
        let scale = limit / height
        return CGRect(x: midX - width * scale / 2, y: midY - limit / 2, width: width * scale, height: limit)
    }
}

// MARK: - Голос за кадром

/// Голоса iPhone для озвучки: лучшие (премиум, улучшенные) сверху; «новогодние» и личный голос не берём.
enum ReelVoices {
    static func voices(for language: ReelLanguage) -> [AVSpeechSynthesisVoice] {
        let prefix = language.rawValue
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix(prefix) && !$0.voiceTraits.contains(.isNoveltyVoice) && !$0.voiceTraits.contains(.isPersonalVoice) }
            .sorted { rank($0, language) == rank($1, language) ? $0.name < $1.name : rank($0, language) > rank($1, language) }
    }

    private static func rank(_ voice: AVSpeechSynthesisVoice, _ language: ReelLanguage) -> Int {
        var value = voice.quality.rawValue * 10
        if language == .en { value += voice.language == "en-US" ? 2 : voice.language == "en-GB" ? 1 : 0 }
        // Испанский — как в приложении; китайский — путунхуа, а не кантонский.
        if language == .es, voice.language == "es-ES" { value += 2 }
        if language == .zh, voice.language == "zh-CN" { value += 20 }
        return value
    }

    /// Выбранный голос или лучший установленный для языка ролика.
    static func voice(id: String?, language: ReelLanguage) -> AVSpeechSynthesisVoice? {
        if let id, let chosen = AVSpeechSynthesisVoice(identifier: id), chosen.language.hasPrefix(language.rawValue) { return chosen }
        return voices(for: language).first ?? AVSpeechSynthesisVoice(language: language.voiceCode)
    }

    static func qualityTitle(_ voice: AVSpeechSynthesisVoice) -> String {
        switch voice.quality {
        case .premium: return "Премиум".tr
        case .enhanced: return "Улучшенный".tr
        default: return "Обычный".tr
        }
    }

    /// Темп речи ролика: чуть бодрее обычного.
    static func rate(_ language: ReelLanguage) -> Float {
        AVSpeechUtteranceDefaultSpeechRate * (language == .ru ? 1.04 : 1.0)
    }
}

/// Синтезатор пишет речь в буферы PCM (в динамик ничего не звучит). Живёт на главном потоке, как требует AVSpeechSynthesizer.
@MainActor final class ReelSpeech {
    private let synthesizer = AVSpeechSynthesizer()
    private let voice: AVSpeechSynthesisVoice?
    private let rate: Float

    init(voiceID: String?, language: ReelLanguage) {
        voice = ReelVoices.voice(id: voiceID, language: language)
        rate = ReelVoices.rate(language)
    }

    /// Речь одной фразы; пусто — голос недоступен или синтезатор промолчал.
    func record(_ text: String) async -> [AVAudioPCMBuffer] {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.rate = rate
        let collector = ReelSpeechCollector()
        return await withCheckedContinuation { continuation in
            collector.start(continuation)
            synthesizer.write(utterance) { @Sendable buffer in collector.receive(buffer) }
            Task.detached { await collector.watch() }
        }
    }
}

/// Собирает буферы речи. Синтезатор зовёт с внутренней очереди, поэтому — под замком.
final class ReelSpeechCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var buffers: [AVAudioPCMBuffer] = []
    private var continuation: CheckedContinuation<[AVAudioPCMBuffer], Never>?
    private var started = Date()
    private var last: Date?

    func start(_ continuation: CheckedContinuation<[AVAudioPCMBuffer], Never>) {
        lock.withLock {
            self.continuation = continuation
            started = Date()
        }
    }

    func receive(_ buffer: AVAudioBuffer) {
        guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else { finish(); return }
        let copy = Self.copy(pcm)
        lock.withLock {
            if let copy { buffers.append(copy) }
            last = Date()
        }
    }

    func finish() {
        let pending: (CheckedContinuation<[AVAudioPCMBuffer], Never>, [AVAudioPCMBuffer])? = lock.withLock {
            guard let continuation else { return nil }
            self.continuation = nil
            return (continuation, buffers)
        }
        if let pending { pending.0.resume(returning: pending.1) }
    }

    /// Сторож: синтезатор не сказал «конец» — заканчиваем сами.
    func watch() async {
        while true {
            try? await Task.sleep(nanoseconds: 250_000_000)
            // Тишина 1,5 с после речи; 10 с без единого буфера (голос не скачан); 45 с — предел на одну фразу.
            let state: (done: Bool, quiet: Bool, stale: Bool) = lock.withLock {
                let elapsed = Date().timeIntervalSince(started)
                return (continuation == nil, last.map { Date().timeIntervalSince($0) > 1.5 } ?? false,
                        (last == nil && elapsed > 10) || elapsed > 45)
            }
            if state.done { return }
            if state.quiet || state.stale { finish(); return }
        }
    }

    /// Буфер синтезатора может переиспользоваться после вызова — копируем данные.
    static func copy(_ source: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let copy = AVAudioPCMBuffer(pcmFormat: source.format, frameCapacity: source.frameLength) else { return nil }
        copy.frameLength = source.frameLength
        let from = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: source.audioBufferList))
        let to = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        for (a, b) in zip(from, to) {
            guard let src = a.mData, let dst = b.mData else { continue }
            memcpy(dst, src, Int(min(a.mDataByteSize, b.mDataByteSize)))
        }
        return copy
    }

    static func seconds(_ buffers: [AVAudioPCMBuffer]) -> Double {
        guard let rate = buffers.first?.format.sampleRate, rate > 0 else { return 0 }
        return Double(buffers.reduce(0) { $0 + Int($1.frameLength) }) / rate
    }
}

// MARK: - Сборка ролика

enum ReelComposer {
    enum Stage: Equatable { case voice, frames, finishing }

    enum Failure: LocalizedError {
        case writer, export
        var errorDescription: String? { "Не получилось собрать видео — попробуйте ещё раз.".tr }
    }

    struct Request {
        var script: ReelScript
        /// Картинки по номерам `script.stills`.
        var assets: [ReelAsset?]
        var voiceOver: Bool
        var voiceIdentifier: String?
        /// Рассказывает Ника; её голоса сейчас нет — голос iPhone.
        var nika = false
        var music = ReelMusic.none
        var mark: UIImage?
        var logo: UIImage?
        /// Имя файла без расширения.
        var fileName: String
    }

    static let fps = 30
    /// Длинная сторона картинок для видео: хватает на 1920 и не держит лишнего в памяти.
    static let imagePixels = 2048

    static var folder: URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Reels", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Собирает ролик и возвращает .mp4 во временной папке. Вызывать через await: работа идёт не на главном потоке.
    /// Отмена задачи останавливает сборку и убирает недописанные файлы.
    /// `voice` — уже записанная речь этого рассказа (`record`): второй и третий формат её не пишут заново.
    static func render(_ request: Request, voice: Voice? = nil, progress: @escaping @Sendable (Double, Stage) -> Void) async throws -> URL {
        cleanOldFiles()
        let stamp = String(UUID().uuidString.prefix(8))
        let silent = folder.appendingPathComponent("frames-\(stamp).mp4")
        let narration = folder.appendingPathComponent("voice-\(stamp).m4a")
        let output = folder.appendingPathComponent(fileName(request.fileName, stamp: stamp))
        defer {
            for url in [silent, narration] { try? FileManager.default.removeItem(at: url) }
        }

        // 1. Голос: настоящая длина речи → сцены и субтитры под голос.
        var script = request.script
        var audio: Voice = voice ?? [:]
        if request.voiceOver, voice == nil {
            progress(0.01, .voice)
            audio = await record(request) { progress(0.12 * $0, .voice) }
            try Task.checkCancellation()
        }
        if !audio.isEmpty { script = script.retimed(speech: audio.mapValues { Double($0.count) / ReelMusic.rate }) }

        // 2. Картинки — по одной, уменьшенные при чтении.
        var images: [CGImage?] = []
        for index in script.stills.indices {
            try Task.checkCancellation()
            let asset = index < request.assets.count ? request.assets[index] : nil
            images.append(await asset?.image(maxPixel: imagePixels))
        }
        var blurred: [Int: CGImage] = [:]
        for scene in script.scenes where scene.kind == .estimate {
            if let index = scene.still, images.indices.contains(index), let image = images[index], let blur = ReelImages.blurred(image) { blurred[index] = blur }
        }
        let renderer = ReelFrameRenderer(script: script, images: images, blurred: blurred, mark: request.mark?.cgImage, logo: request.logo?.cgImage)

        // 3. Кадры.
        progress(0.13, .frames)
        try await writeVideo(renderer, to: silent) { progress(0.13 + 0.81 * $0, .frames) }
        try Task.checkCancellation()

        // 4. Звук и видео — в один файл. Не вышло со звуком — отдаём ролик с субтитрами без звука, а не ошибку.
        progress(0.95, .finishing)
        try? FileManager.default.removeItem(at: output)
        var done = false
        let sound = mix(audio, script: script, music: request.music)
        if !sound.isEmpty, (try? ReelSound.write(sound, rate: ReelMusic.rate, to: narration)) != nil {
            done = (try? await mux(video: silent, audio: narration, to: output, passthrough: true)) != nil
            try Task.checkCancellation()
            if !done { done = (try? await mux(video: silent, audio: narration, to: output, passthrough: false)) != nil }
        }
        if !done {
            try? FileManager.default.removeItem(at: output)
            try FileManager.default.moveItem(at: silent, to: output)
        }
        progress(1, .finishing)
        return output
    }

    /// Раскадровка: по кадру из каждой сцены (после появления надписей) — для превью на экране.
    static func posters(_ script: ReelScript, images: [CGImage?], mark: UIImage?, logo: UIImage?, width: CGFloat) -> [UIImage] {
        var blurred: [Int: CGImage] = [:]
        for scene in script.scenes where scene.kind == .estimate {
            if let index = scene.still, images.indices.contains(index), let image = images[index], let blur = ReelImages.blurred(image) { blurred[index] = blur }
        }
        var renderer = ReelFrameRenderer(script: script, images: images, blurred: blurred, mark: mark?.cgImage, logo: logo?.cgImage)
        renderer.quality = .high
        let size = CGSize(width: width, height: (width / CGFloat(script.format.aspect)).rounded())
        return script.scenes.map { scene in
            renderer.poster(size: size, time: posterTime(scene))
        }
    }

    /// Момент сцены для превью: надписи уже появились, наплыв следующей ещё не начался.
    static func posterTime(_ scene: ReelScene) -> Double {
        let local: Double
        switch scene.kind {
        case .title: local = min(1.4, scene.duration * 0.5)
        case .image: local = scene.duration * 0.5
        case .estimate: local = min(2.6, scene.duration - ReelScript.fade - 0.05)
        case .cta: local = min(1.6, scene.duration - 0.1)
        // Шторка посередине: видно и «было», и «стало».
        case .compare: local = scene.duration * 0.37
        }
        return scene.start + max(0, local)
    }

    static func fileName(_ title: String, stamp: String) -> String {
        let clean = title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (clean.isEmpty ? "Reel" : String(clean.prefix(60))) + " \(stamp.prefix(4)).mp4"
    }

    /// Старые недописанные файлы прошлых сборок — прочь (больше суток).
    private static func cleanOldFiles() {
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for url in urls {
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if Date().timeIntervalSince(date) > 24 * 3600 { try? FileManager.default.removeItem(at: url) }
        }
    }

    // MARK: Голос

    /// Речь сцен: номер сцены → отсчёты моно с частотой `ReelMusic.rate`.
    typealias Voice = [Int: [Float]]

    /// Записать рассказ: голос Ники, если он сейчас есть, иначе голос iPhone. Один голос на весь ролик.
    static func record(_ request: Request, progress: (Double) -> Void) async -> Voice {
        let lines = request.script.scenes.filter { !$0.narration.isEmpty }
        guard request.voiceOver, !lines.isEmpty else { return [:] }
        // Голосом Ники читает наш сервер: слова рассказа уходят туда только с согласия, без него — голос iPhone.
        if request.nika, await AIConsent.require(.text), let sounds = await HumanVoice.recording(lines.map(\.narration)), sounds.count == lines.count {
            var out: Voice = [:]
            for (scene, data) in zip(lines, sounds) {
                guard let samples = SpeechFile.samples(data), samples.count > 4_000 else { out = [:]; break }
                out[scene.id] = halved(samples)
            }
            if !out.isEmpty { progress(1); return out }
        }
        let script = request.script
        let speech = await MainActor.run { ReelSpeech(voiceID: request.voiceIdentifier, language: script.language) }
        var out: Voice = [:]
        for (index, scene) in lines.enumerated() {
            if Task.isCancelled { break }
            let samples = ReelSound.mono(await speech.record(scene.narration), rate: ReelMusic.rate)
            if Double(samples.count) > ReelMusic.rate * 0.2 { out[scene.id] = samples }
            progress(Double(index + 1) / Double(lines.count))
        }
        return out
    }

    /// 44 100 → 22 050: пары отсчётов складываются в один.
    private static func halved(_ samples: [Float]) -> [Float] {
        (0..<(samples.count / 2)).map { (samples[$0 * 2] + samples[$0 * 2 + 1]) / 2 }
    }

    /// Рассказ и музыка — одной дорожкой: каждая фраза со своей сценой, музыка под голосом стихает. Пусто — ролик без звука.
    private static func mix(_ audio: Voice, script: ReelScript, music: ReelMusic) -> [Float] {
        guard !audio.isEmpty || music != .none else { return [] }
        let rate = ReelMusic.rate
        var out = music.samples(seconds: script.duration)
        let speech = script.scenes.compactMap { scene in audio[scene.id].map { scene.speechStart...(scene.speechStart + Double($0.count) / rate) } }
        // Громкость меняется плавно — хватает сотни шагов в секунду.
        let step = 220
        for start in stride(from: 0, to: out.count, by: step) {
            let level = Float(ReelMusic.level(at: Double(start) / rate, speech: speech))
            for i in start..<min(start + step, out.count) { out[i] *= level }
        }
        for scene in script.scenes {
            guard let samples = audio[scene.id] else { continue }
            let from = Int(scene.speechStart * rate)
            // Все фразы — одной громкости.
            let peak = samples.reduce(Float(0)) { max($0, abs($1)) }, gain = peak > 0.05 ? min(3, 0.85 / peak) : 1
            for (i, value) in samples.enumerated() where from + i < out.count { out[from + i] = max(-1, min(1, out[from + i] + value * gain)) }
        }
        return out
    }

    // MARK: Видео

    private static func writeVideo(_ renderer: ReelFrameRenderer, to url: URL, progress: (Double) -> Void) async throws {
        let format = renderer.script.format
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: format.width,
            AVVideoHeightKey: format.height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 10_000_000,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoExpectedSourceFrameRateKey: fps,
                AVVideoMaxKeyFrameIntervalKey: fps * 2,
            ] as [String: Any],
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: format.width,
            kCVPixelBufferHeightKey as String: format.height,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ])
        guard writer.canAdd(input) else { throw Failure.writer }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? Failure.writer }
        writer.startSession(atSourceTime: .zero)
        let total = max(1, Int((renderer.script.duration * Double(fps)).rounded()))
        do {
            for frame in 0..<total {
                try Task.checkCancellation()
                while !input.isReadyForMoreMediaData {
                    if writer.status == .failed { throw writer.error ?? Failure.writer }
                    try await Task.sleep(nanoseconds: 2_000_000)
                }
                guard let pool = adaptor.pixelBufferPool else { throw writer.error ?? Failure.writer }
                let appended: Bool = autoreleasepool {
                    var buffer: CVPixelBuffer?
                    guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer else { return false }
                    renderer.render(into: buffer, time: Double(frame) / Double(fps))
                    return adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(fps)))
                }
                guard appended else { throw writer.error ?? Failure.writer }
                if frame % 5 == 0 { progress(Double(frame) / Double(total)) }
            }
            input.markAsFinished()
            await writer.finishWriting()
            guard writer.status == .completed else { throw writer.error ?? Failure.writer }
        } catch {
            if writer.status == .writing { writer.cancelWriting() }
            try? FileManager.default.removeItem(at: url)
            throw error
        }
        progress(1)
    }

    /// Видео без звука + дорожка речи → один .mp4. passthrough — без перекодирования (AAC), иначе — заново (PCM).
    static func mux(video: URL, audio: URL, to url: URL, passthrough: Bool) async throws {
        let composition = AVMutableComposition()
        let videoAsset = AVURLAsset(url: video)
        let audioAsset = AVURLAsset(url: audio)
        guard let videoTrack = try await videoAsset.loadTracks(withMediaType: .video).first,
              let compositionVideo = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw Failure.export
        }
        let videoDuration = try await videoAsset.load(.duration)
        try compositionVideo.insertTimeRange(CMTimeRange(start: .zero, duration: videoDuration), of: videoTrack, at: .zero)
        guard let audioTrack = try await audioAsset.loadTracks(withMediaType: .audio).first,
              let compositionAudio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw Failure.export
        }
        let audioDuration = try await audioAsset.load(.duration)
        try compositionAudio.insertTimeRange(CMTimeRange(start: .zero, duration: min(audioDuration, videoDuration)), of: audioTrack, at: .zero)

        guard let session = AVAssetExportSession(asset: composition, presetName: passthrough ? AVAssetExportPresetPassthrough : AVAssetExportPresetHighestQuality) else {
            throw Failure.export
        }
        try? FileManager.default.removeItem(at: url)
        session.shouldOptimizeForNetworkUse = true
        if #available(iOS 18.0, *) {
            try await session.export(to: url, as: .mp4)
        } else {
            session.outputURL = url
            session.outputFileType = .mp4
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                session.exportAsynchronously { continuation.resume() }
            }
            guard session.status == .completed else {
                try? FileManager.default.removeItem(at: url)
                throw session.error ?? Failure.export
            }
        }
    }
}

// MARK: - Звук и главное в кадре

/// Готовые отсчёты — в файл .m4a (AAC), моно.
enum ReelSound {
    static func write(_ samples: [Float], rate: Double, to url: URL) throws {
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false) else { throw ReelComposer.Failure.export }
        try? FileManager.default.removeItem(at: url)
        let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1],
                                   commonFormat: .pcmFormatFloat32, interleaved: false)
        let chunk = 32_768
        var at = 0
        while at < samples.count {
            let count = min(chunk, samples.count - at)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)), let out = buffer.floatChannelData?[0] else { throw ReelComposer.Failure.export }
            buffer.frameLength = AVAudioFrameCount(count)
            for i in 0..<count { out[i] = samples[at + i] }
            try file.write(from: buffer)
            at += count
        }
    }

    /// Буферы речи → отсчёты моно с нужной частотой.
    static func mono(_ buffers: [AVAudioPCMBuffer], rate: Double) -> [Float] {
        var out: [Float] = []
        for buffer in buffers where buffer.format.sampleRate > 0 {
            let count = Int(buffer.frameLength)
            guard count > 1 else { continue }
            var source = [Float](repeating: 0, count: count)
            if let data = buffer.floatChannelData { for i in 0..<count { source[i] = data[0][i * buffer.stride] } }
            else if let data = buffer.int16ChannelData { for i in 0..<count { source[i] = Float(data[0][i * buffer.stride]) / 32_768 } }
            else if let data = buffer.int32ChannelData { for i in 0..<count { source[i] = Float(data[0][i * buffer.stride]) / 2_147_483_648 } }
            else { continue }
            let step = buffer.format.sampleRate / rate, made = Int(Double(count - 1) / step)
            for i in 0..<made {
                let at = Double(i) * step, low = Int(at), part = Float(at - Double(low))
                out.append(source[low] * (1 - part) + source[min(count - 1, low + 1)] * part)
            }
        }
        return out
    }
}

/// Главное на картинке: куда смотрит глаз. Вертикальный и квадратный кадр вырезают вокруг него.
enum ReelFocusFinder {
    static func focus(_ image: CGImage) async -> (x: Double, y: Double) {
        await Task.detached(priority: .userInitiated) { () -> (x: Double, y: Double) in
            let request = VNGenerateAttentionBasedSaliencyImageRequest()
            guard (try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])) != nil,
                  let box = request.results?.first?.salientObjects?.first?.boundingBox else { return (0.5, 0.5) }
            // У Vision ноль снизу; к самому краю не прижимаемся.
            return (min(0.8, max(0.2, Double(box.midX))), min(0.75, max(0.25, 1 - Double(box.midY))))
        }.value
    }
}
