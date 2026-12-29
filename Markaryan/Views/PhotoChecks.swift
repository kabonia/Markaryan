import SwiftUI
import UIKit

// MARK: - Снимок до оплаты и ответ, который не сошёлся

extension View {
    /// Тёмный, смазанный или мелкий снимок ИИ прочитает плохо — говорим до оплаты. Кнопку ИИ предупреждение не держит,
    /// убирается одним касанием. `paper` — лист: белое поле на нём не пересвет. «Переснять» отдаёт новые снимки и те, вместо которых они сняты.
    func photoQuality(_ images: [UIImage], paper: Bool = false, replace: @escaping (_ bad: [UIImage], _ fresh: [PickedPhoto]) -> Void) -> some View {
        modifier(PhotoQualityCheck(images: images, paper: paper, replace: replace))
    }
}

private struct PhotoQualityCheck: ViewModifier {
    let images: [UIImage]
    let paper: Bool
    let replace: ([UIImage], [PickedPhoto]) -> Void

    @State private var report: PhotoQuality.Report?
    @State private var bad: [UIImage] = []
    /// «Всё равно продолжить»: об этих снимках больше не спрашиваем.
    @State private var accepted: [UIImage] = []
    @State private var source: PhotoSource?

    func body(content: Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            content
            PhotoQualityBanner(report: report, onRetake: { source = PhotoSource.hasCamera ? .camera : .gallery }) {
                withAnimation(.snappy) { accepted += bad; report = nil }
            }
        }
        .photoSource($source, limit: max(1, bad.count)) { replace(bad, $0) }
        .task(id: images.map(ObjectIdentifier.init)) { await look() }
    }

    private func look() async {
        var found: PhotoQuality.Report?, worst: [UIImage] = []
        for image in images where !accepted.contains(where: { $0 === image }) {
            var one = await PhotoQuality.assess(image)
            guard !Task.isCancelled else { return }
            if paper { one.overexposed = false }
            guard one.hasIssues else { continue }
            worst.append(image)
            found = found.map { $0.merged(with: one) } ?? one
        }
        bad = worst
        withAnimation(.snappy) { report = found }
    }
}

/// Итог на бумаге не равен сумме прочитанных строк: на сколько, где смотреть и «Переснять».
struct MismatchNote: View {
    let gap: Double
    /// Строки, которые стоит проверить, отмечены ниже.
    let marked: Bool
    let retake: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                Text(verbatim: String(format: (marked ? "Не сходится на %@ — проверьте эти строки" : "Не сходится на %@ — проверьте строки и сумму").tr, CalculationEngine.money(abs(gap))))
                    .foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
            }
            .font(.callout.weight(.semibold))
            Button { Haptics.tap(); retake() } label: { SecondaryActionLabel(title: "Переснять", icon: "camera") }
                .buttonStyle(PressScaleStyle(scale: 0.98))
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }
}
