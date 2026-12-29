import SwiftUI

// MARK: - Рисунок оживает
// Линии листка загораются золотом прямо на снимке, потом план поднимается в 3D. Где линии на снимке — `PlanReading.trace`; ИИ не показал
// место — сразу 3D. Листок всегда можно открыть снова и сверить.

struct PlanAliveCard: View {
    let sheet: PlanImageDraft.Sheet?
    let plans: [FloorPlan]
    let level: Int
    @Binding var selected: UUID?

    private enum Side: Hashable { case paper, model }

    @State private var side: Side = .paper
    /// Сколько линий уже загорелось и насколько выросли стены, 0…1.
    @State private var drawn = 0.0
    @State private var rise = 0.0
    /// Для этого листа уже показали.
    @State private var played: Set<Int> = []
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topTrailing) {
                Group {
                    if side == .paper, let sheet, let image = sheet.image {
                        PlanTracePicture(image: image, trace: sheet.reading.trace(aspect: image.size.width / max(1, image.size.height)), drawn: drawn)
                    } else {
                        MaketModelView(layout: MaketLayout.cached(plans, level: level), threeD: true, selected: $selected, showChips: true, compactChips: true,
                                       insets: EdgeInsets(top: 48, leading: 4, bottom: 8, trailing: 4), rise: rise)
                    }
                }
                .frame(maxWidth: .infinity).frame(height: 300)
                .transition(.opacity)
                if sheet?.image != nil {
                    MaketSegments(selection: Binding(get: { side }, set: { turn($0) }), items: [(.paper, "Листок", nil), (.model, "3D", nil)])
                }
            }
        }
        .padding(12).softCard()
        .task(id: sheet?.index) { await play() }
    }

    private func turn(_ next: Side) {
        withAnimation(.easeInOut(duration: 0.3)) { side = next }
        if next == .model, rise < 1 { withAnimation(.easeOut(duration: 0.9)) { rise = 1 } }
        if next == .paper { drawn = 1 }
    }

    /// Линии → пауза → стены вверх. Второй раз к тому же листу — сразу готовый 3D.
    private func play() async {
        let index = sheet?.index ?? -1
        guard !played.contains(index), !still, let sheet, let image = sheet.image,
              sheet.reading.trace(aspect: image.size.width / max(1, image.size.height)) != nil else {
            side = .model
            withAnimation(still ? nil : .easeOut(duration: 1)) { rise = 1 }
            played.insert(index)
            return
        }
        played.insert(index)
        side = .paper
        drawn = 0
        rise = 0
        try? await Task.sleep(for: .milliseconds(450))
        guard !Task.isCancelled else { return }
        withAnimation(.easeInOut(duration: 1.7)) { drawn = 1 }
        try? await Task.sleep(for: .milliseconds(2100))
        guard !Task.isCancelled, side == .paper else { return }
        Haptics.tap()
        withAnimation(.easeInOut(duration: 0.5)) { side = .model }
        withAnimation(.easeOut(duration: 1.2).delay(0.25)) { rise = 1 }
    }
}

/// Снимок листка и золотые линии поверх него.
private struct PlanTracePicture: View {
    let image: UIImage
    let trace: PlanReading.Trace?
    let drawn: Double

    var body: some View {
        Image(uiImage: image).resizable().scaledToFit()
            .overlay {
                if let trace {
                    ZStack {
                        Color.black.opacity(0.28 * drawn)
                        TraceShape(lines: trace.lines.filter { $0.kind == .wall }).trim(from: 0, to: drawn)
                            .stroke(Theme.fill, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                            .shadow(color: Theme.fill.opacity(0.9), radius: 6)
                        TraceShape(lines: trace.lines.filter { $0.kind == .window }).trim(from: 0, to: drawn)
                            .stroke(Theme.rgb(0x7CC7FF), style: StrokeStyle(lineWidth: 6, lineCap: .round))
                        TraceShape(lines: trace.lines.filter { $0.kind != .wall && $0.kind != .window }).trim(from: 0, to: drawn)
                            .stroke(Theme.onScene, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityLabel(Text("Картинка плана"))
    }
}

private struct TraceShape: Shape {
    let lines: [PlanReading.Trace.Line]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for line in lines {
            path.move(to: CGPoint(x: rect.minX + line.x0 * rect.width, y: rect.minY + line.y0 * rect.height))
            path.addLine(to: CGPoint(x: rect.minX + line.x1 * rect.width, y: rect.minY + line.y1 * rect.height))
        }
        return path
    }
}

/// Непонятная цифра крупно: кусок листка вокруг неё, сама она обведена.
struct PlanDoubtPicture: View {
    let image: UIImage
    /// Доли картинки: x, y, ширина, высота.
    let box: [Double]
    @State private var bright = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        GeometryReader { place in
            let cut = crop(place.size)
            let scale = place.size.width / cut.width
            Image(uiImage: image).resizable()
                .frame(width: image.size.width * scale, height: image.size.height * scale)
                .offset(x: -cut.minX * scale, y: -cut.minY * scale)
                .frame(width: place.size.width, height: place.size.height, alignment: .topLeading)
                .overlay(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.Day.danger, lineWidth: 4)
                        .background(Theme.fill.opacity(bright ? 0.35 : 0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .frame(width: box[2] * image.size.width * scale + 20, height: box[3] * image.size.height * scale + 16)
                        .offset(x: (box[0] * image.size.width - cut.minX) * scale - 10, y: (box[1] * image.size.height - cut.minY) * scale - 8)
                }
        }
        .frame(height: 170)
        .background(Theme.paper)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
        .accessibilityHidden(true)
        .onAppear {
            guard !still else { return }
            withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) { bright = true }
        }
    }

    /// Кусок листка с цифрой посередине: она занимает треть ширины, но листок не мельче, чем есть.
    private func crop(_ size: CGSize) -> CGRect {
        let w = image.size.width, h = image.size.height, shape = size.height / max(1, size.width)
        let width = min(w, max(CGFloat(box[2]) * w * 3.2, CGFloat(box[3]) * h * 2.4 / max(0.1, shape), w * 0.28)), height = width * shape
        let x = CGFloat(box[0] + box[2] / 2) * w - width / 2, y = CGFloat(box[1] + box[3] / 2) * h - height / 2
        return CGRect(x: min(max(0, x), max(0, w - width)), y: min(max(0, y), max(0, h - height)), width: width, height: height)
    }
}
