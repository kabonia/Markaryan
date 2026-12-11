import SwiftUI

// MARK: - «Снимок этого вида»: черновик (бесплатно, сразу), рендер HD (цена на кнопке), 360° и кино‑прогулка

/// Пропорция снимка: 4:3, 16:9, 9:16.
enum StudioRenderAspect: String, CaseIterable, Identifiable {
    case standard, wide, tall
    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: return "4:3"
        case .wide: return "16:9"
        case .tall: return "9:16"
        }
    }

    /// Ширина к высоте.
    var ratio: CGFloat {
        switch self {
        case .standard: return 4.0 / 3.0
        case .wide: return 16.0 / 9.0
        case .tall: return 9.0 / 16.0
        }
    }

    /// Размер кадра в этой пропорции, длинная сторона — `long` пикселей.
    func size(long: CGFloat) -> CGSize {
        ratio >= 1 ? CGSize(width: long, height: (long / ratio).rounded()) : CGSize(width: (long * ratio).rounded(), height: long)
    }

    /// Середина кадра в этой пропорции: лишнее срезается с краёв. Только запасной путь — кадр снимается сразу в пропорции
    /// (`ProStudioView.framedShot`).
    func cropped(_ image: UIImage) -> UIImage {
        let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        guard pixels.width > 1, pixels.height > 1 else { return image }
        let current = pixels.width / pixels.height
        guard abs(current - ratio) > 0.01 else { return image }
        let target = current > ratio
            ? CGSize(width: (pixels.height * ratio).rounded(), height: pixels.height)
            : CGSize(width: pixels.width, height: (pixels.width / ratio).rounded())
        return LockedShots.filled(image, size: target)
    }
}

/// Лист с рельса (камера) и кнопки «ИИ‑дизайн»: пропорция, «Черновик» и «Рендер HD» рядом, «360° здесь», «Кино‑прогулка».
/// Действия выполняет студия, лист только зовёт их (и закрывается сам — это делает студия).
struct StudioRenderSheet: View {
    @Binding var aspect: StudioRenderAspect
    /// Цена рендера: «120 кредитов», «Из пакета»; nil — бесплатно.
    let hdPrice: String?
    /// Рендер уже рисуется.
    let busy: Bool
    /// Строки «360° здесь» и «Кино‑прогулка» (у комнат; снаружи их нет). Обе открывают прогулку — цену 360° по числу
    /// точек показывает её кнопка «Живой рендер 360°», цена одной точки здесь ввела бы в заблуждение.
    let showsWalks: Bool
    let draft: () -> Void
    let hd: () -> Void
    let live360: () -> Void
    let cine: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                PillSegmented(selection: $aspect,
                              segments: StudioRenderAspect.allCases.map { PillSegment($0.title, value: $0) },
                              style: .neutral)
                HStack(spacing: 10) {
                    draftButton
                    hdButton
                }
                if showsWalks {
                    VStack(spacing: 0) {
                        row("360° здесь", detail: "в прогулке".tr, icon: "view.3d", live360)
                        Rectangle().fill(Theme.stroke).frame(height: 0.75).padding(.leading, 62)
                        row("Видеоролик прогулки", detail: nil, icon: "film", cine)
                    }
                    .softCard(radius: 20)
                }
                Text("Не понравился рендер — перерисовка бесплатно. Цена всегда на кнопке, до запуска.")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 18)
            .padding(.top, 22)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(StudioChromeMetrics.cardRadius)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            Text("Снимок этого вида")
                .font(.system(size: 20, weight: .heavy)).tracking(-0.4)
                .foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            Button { Haptics.tap(); dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.inkSecondary)
                    .frame(width: 32, height: 32)
                    .background(Theme.panelRaised, in: Circle())
                    .tapArea(6)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Закрыть"))
        }
    }

    /// «Черновик · бесплатно, сразу»: кадр этого вида без ИИ.
    private var draftButton: some View {
        Button { Haptics.tap(); draft() } label: {
            VStack(alignment: .leading, spacing: 5) {
                Image(systemName: "camera").font(.system(size: 20, weight: .semibold)).foregroundStyle(Theme.accent)
                    .padding(.bottom, 4)
                Text("Черновик").font(.system(size: 16, weight: .heavy)).foregroundStyle(Theme.ink)
                Text("бесплатно, сразу").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.muted)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, minHeight: 92, alignment: .leading)
            .padding(14)
            .softCard(radius: 20)
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.pressScale)
    }

    /// «Рендер HD · N кредитов»: фотореализм этого вида, цена до запуска.
    private var hdButton: some View {
        Button { Haptics.tap(); hd() } label: {
            VStack(alignment: .leading, spacing: 5) {
                Image(systemName: busy ? "hourglass" : "sparkles").font(.system(size: 20, weight: .semibold))
                    .padding(.bottom, 4)
                Text("Рендер HD").font(.system(size: 16, weight: .heavy))
                Text(hdPrice ?? "бесплатно".tr).font(.system(size: 12.5, weight: .bold)).monospacedDigit().opacity(0.9)
            }
            .foregroundStyle(Theme.onAccent)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, minHeight: 92, alignment: .leading)
            .padding(14)
            .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .shadow(color: Theme.accent.opacity(0.3), radius: 10, x: 0, y: 6)
            .opacity(busy ? 0.6 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.pressScale)
        .disabled(busy)
    }

    private func row(_ title: String, detail: String?, icon: String, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.accent)
                    .frame(width: 36, height: 36)
                    .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                Text(title.tr).font(.system(size: 15.5, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                Spacer(minLength: 8)
                if let detail {
                    Text(detail).font(.system(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(Theme.muted).lineLimit(1)
                }
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.faint)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 58)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
