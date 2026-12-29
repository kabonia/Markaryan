import Combine
import SwiftUI

// MARK: - Размеры поверх камеры и снимка
// Линии с засечками и подписями — одинаковые на камере рулетки, на фото для мастера и в «Размерах по фото». Где встать подписям —
// Core/RulerBoard.swift (`PhotoMarks`), здесь только краски.

struct MarksOverlay: View {
    /// Закрашенный кусок стены: углы на экране.
    struct Fill: Equatable {
        var corners: [CGPoint]
        /// Вычтенное окно — рамкой, а не краской.
        var isGap = false
        var text = ""
    }

    var lines: [PhotoMarks.Line]
    var fills: [Fill] = []
    /// Прозрачность закрашенной стены: пока ведут третью точку, она светлее.
    var paint = 0.42
    /// Крупнее на снимке: он больше экрана.
    var scale: CGFloat = 1

    var body: some View {
        Canvas { context, size in draw(context, size) }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var font: UIFont { UIFont.monospacedDigitSystemFont(ofSize: 16 * scale, weight: .bold) }

    private func plate(_ text: String) -> CGSize {
        let size = (text as NSString).size(withAttributes: [.font: font])
        return CGSize(width: size.width + 18 * scale, height: size.height + 9 * scale)
    }

    static func color(_ tone: PhotoMarks.Tone) -> Color {
        switch tone {
        case .plain, .check: return Theme.sceneAccent
        case .sure: return Theme.rgb(0x57D68D)
        }
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize) {
        for fill in fills where fill.corners.count >= 3 {
            var path = Path()
            path.addLines(fill.corners)
            path.closeSubpath()
            if fill.isGap {
                context.stroke(path, with: .color(Theme.onScene), style: StrokeStyle(lineWidth: 2.5 * scale, dash: [8 * scale, 6 * scale]))
            } else {
                context.fill(path, with: .color(Theme.fill.opacity(paint)))
            }
        }
        for fill in fills where fill.isGap && !fill.text.isEmpty {
            let middle = fill.corners.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.x, y: $0.y + $1.y) }
            let count = CGFloat(max(1, fill.corners.count))
            label(fill.text, in: rect(CGPoint(x: middle.x / count, y: middle.y / count), fill.text), color: Theme.onScene, context)
        }
        let placed = PhotoMarks.place(lines, in: size) { plate($0) }.placed
        for mark in placed { line(mark, context) }
        for mark in placed { label(mark.text, in: mark.plate, color: Self.color(mark.tone), context) }
    }

    private func rect(_ center: CGPoint, _ text: String) -> CGRect {
        let box = plate(text)
        return CGRect(x: center.x - box.width / 2, y: center.y - box.height / 2, width: box.width, height: box.height)
    }

    private func line(_ mark: PhotoMarks.Placed, _ context: GraphicsContext) {
        var path = Path()
        path.move(to: mark.a)
        path.addLine(to: mark.b)
        // Засечки поперёк концов — как на чертеже.
        let length = max(1, hypot(mark.b.x - mark.a.x, mark.b.y - mark.a.y)), half = 8 * scale
        let nx = -(mark.b.y - mark.a.y) / length * half, ny = (mark.b.x - mark.a.x) / length * half
        for (point, seen) in [(mark.a, mark.aSeen), (mark.b, mark.bSeen)] where seen {
            path.move(to: CGPoint(x: point.x - nx, y: point.y - ny))
            path.addLine(to: CGPoint(x: point.x + nx, y: point.y + ny))
        }
        context.stroke(path, with: .color(Color.black.opacity(0.45)), style: StrokeStyle(lineWidth: 6 * scale, lineCap: .round))
        context.stroke(path, with: .color(Self.color(mark.tone)), style: StrokeStyle(lineWidth: 3 * scale, lineCap: .round))
    }

    private func label(_ text: String, in rect: CGRect, color: Color, _ context: GraphicsContext) {
        context.fill(Path(roundedRect: rect, cornerRadius: 8 * scale), with: .color(Theme.photoTag))
        context.draw(Text(verbatim: text).font(.system(size: 16 * scale, weight: .bold).monospacedDigit()).foregroundColor(color), at: CGPoint(x: rect.midX, y: rect.midY))
    }
}

/// Снимок с размерами одной картинкой — для мастера и «Фото».
@MainActor enum MarksPicture {
    /// `size` — размер экрана, в котором посчитаны точки: на картинке они там же.
    static func make(_ image: UIImage, size: CGSize, lines: [PhotoMarks.Line], fills: [MarksOverlay.Fill] = [], caption: String = "") -> UIImage {
        guard size.width > 1, size.height > 1 else { return image }
        let picture = ZStack(alignment: .bottom) {
            Image(uiImage: image).resizable().frame(width: size.width, height: size.height)
            MarksOverlay(lines: lines, fills: fills).frame(width: size.width, height: size.height)
            if !caption.isEmpty {
                Text(verbatim: caption).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.onScene).multilineTextAlignment(.center)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(Theme.photoTag, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(.horizontal, 14).padding(.bottom, 18)
            }
        }
        .frame(width: size.width, height: size.height)
        .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: picture)
        renderer.scale = max(1, min(4, max(image.size.width * image.scale / size.width, 2)))
        return renderer.uiImage ?? image
    }
}

// MARK: - Прилипло: точка ушла от крестика к углу или краю

struct MagnetPoint: View {
    let point: CGPoint
    /// Русский ключ: «к углу», «к краю».
    let title: String

    var body: some View {
        ZStack {
            Circle().fill(Theme.fill).frame(width: 20, height: 20)
                .overlay { Circle().strokeBorder(Theme.onAccent, lineWidth: 2.5) }
                .position(point)
            Text(title.tr).font(.footnote.weight(.bold)).foregroundStyle(Theme.onAccent)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Theme.fill, in: Capsule())
                .fixedSize()
                .position(x: point.x, y: point.y - 34)
        }
        .shadow(color: .black.opacity(0.4), radius: 3)
        .allowsHitTesting(false)
        .transition(.scale(scale: 0.6).combined(with: .opacity))
        .accessibilityHidden(true)
    }
}

// MARK: - Что мерили: подпись голосом

/// Одна фраза голосом: начали — сказали — после паузы она закончена сама.
@MainActor final class PhraseListener: ObservableObject {
    @Published private(set) var listening = false
    @Published private(set) var text = ""
    private let voice = VoiceCommandRecognizer()
    private var watch: Set<AnyCancellable> = []
    private var quiet: Task<Void, Never>?
    private var done: ((String) -> Void)?
    /// Тишина после слов, с.
    private static let pause = 1.6

    /// `done` — что сказали; `problem` — нет разрешения или микрофон занят, уже переведено.
    func listen(_ done: @escaping (String) -> Void, problem: @escaping (String) -> Void) {
        guard !listening else { finish(); return }
        self.done = done
        text = ""
        watch = []
        voice.$listening.dropFirst().sink { [weak self] on in
            // Телефон закончил сам: сказанное не теряем.
            if !on { Task { @MainActor in self?.finish() } }
            self?.listening = on
        }.store(in: &watch)
        voice.$text.dropFirst().sink { [weak self] heard in self?.heard(heard) }.store(in: &watch)
        voice.$problem.dropFirst().sink { text in if let text { problem(text) } }.store(in: &watch)
        Task { await voice.start() }
    }

    private func heard(_ words: String) {
        guard !words.isEmpty else { return }
        text = words
        quiet?.cancel()
        quiet = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(Self.pause))
            if !Task.isCancelled { self?.finish() }
        }
    }

    func finish() {
        quiet?.cancel()
        let said = text, tell = done
        done = nil
        voice.stop()
        listening = false
        if !said.isEmpty { tell?(said) }
    }

    /// Экран закрыли: микрофон выключен, сказанное не нужно.
    func cancel() {
        quiet?.cancel()
        done = nil
        voice.stop()
        listening = false
    }
}

/// Говорит человек — подпись встаёт к последнему замеру, а размер ложится в названную комнату. «Влезет шкаф 180?» — ответ сразу.
struct RulerVoiceButton: View {
    let hear: (String) -> Void
    /// Нет разрешения или микрофон занят — уже переведено.
    let problem: (String) -> Void
    @StateObject private var phrase = PhraseListener()

    var body: some View {
        CameraStripButton(symbol: phrase.listening ? "stop.fill" : "mic.fill", title: phrase.listening ? "Слушаю" : "Назвать") {
            phrase.listen(hear, problem: problem)
        }
        .onDisappear { phrase.cancel() }
        .accessibilityHint(Text("Скажите, что меряете, и в какую комнату записать"))
    }
}

// MARK: - Поверх камеры рулетки

/// Замеры, краска на стене и крестик у угла. Следит за `RulerOverlay` сам: кнопки рулетки с каждым кадром не перерисовываются.
struct RulerOverlayView: View {
    @ObservedObject var overlay: RulerOverlay

    var body: some View {
        ZStack {
            MarksOverlay(lines: overlay.lines, fills: overlay.fills)
            if let magnet = overlay.magnet { MagnetPoint(point: magnet.point, title: magnet.title) }
        }
        .allowsHitTesting(false)
        .animation(.spring(response: 0.25, dampingFraction: 0.75), value: overlay.magnet?.kind)
    }
}

// MARK: - Все размеры на одном фото

struct RulerPhoto: Identifiable {
    let id = UUID()
    let image: UIImage
    /// Сколько размеров не вошло в кадр — и сколько всего.
    let missing: Int
    let total: Int
    let marks: [RulerMark]
    /// Подпись снимка в «Фото»: «Ниша под шкаф», у стены и пола — их размеры; пусто — «Размеры».
    let caption: String
}

/// Снимок с размерами: отправить мастеру или положить в комнату.
struct RulerPhotoSheet: View {
    let photo: RulerPhoto
    let again: () -> Void

    private struct Shared: Identifiable { let id = UUID() }
    @EnvironmentObject private var store: AppStore
    @State private var sending: Shared?
    @State private var kept = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                WindowHeader(title: "Фото с размерами")
                Image(uiImage: photo.image).resizable().scaledToFit().frame(maxWidth: .infinity).frame(maxHeight: 440)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                    .accessibilityLabel(Text(verbatim: photo.marks.isEmpty ? photo.caption : photo.marks.map(ARMeasureModel.caption).joined(separator: ", ")))
                if photo.missing > 0 {
                    Label(String(format: "В кадр вошло %lld из %lld. Отойдите, чтобы было видно все размеры.".tr, photo.total - photo.missing, photo.total), systemImage: "arrow.up.left.and.arrow.down.right")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accentDeep).fixedSize(horizontal: false, vertical: true)
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                PrimaryButton(title: "Отправить мастеру", icon: "paperplane") { sending = Shared() }
                MaketButtonRow {
                    if kept {
                        Label(store.floorPlans.isEmpty ? "Сохранено в объект" : "Фото в комнате", systemImage: "checkmark.circle.fill").font(.headline).foregroundStyle(Theme.success).frame(minHeight: 48)
                    } else {
                        RulerRoomMenu(title: store.floorPlans.isEmpty ? "В фото объекта" : "В фото комнаты") { keep(in: $0) }
                    }
                    MaketButton(title: "Переснять", icon: "camera", primary: false, fill: true) { again() }
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 24)
            .readableWidth()
        }
        .screenBackground()
        .sheet(item: $sending) { _ in ActivityShareSheet(items: [BrandGraphics.watermarked(photo.image)]) }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(Theme.Radius.sheet)
    }

    /// Комната — та, что выбрали; без неё — просто в фото объекта.
    private func keep(in room: UUID?) {
        do {
            _ = try store.addProjectPhoto(photo.image, caption: photo.caption.isEmpty ? "Размеры".tr : photo.caption, roomID: room, wall: nil, hidden: nil, takenAt: Date())
            withAnimation(.snappy) { kept = true }
            Haptics.success()
        } catch {
            HelperCenter.shared.failed(error, action: "Рулетка")
        }
    }
}

/// Куда положить: комнаты объекта списком, одна комната — сразу в неё, нет комнат — в объект.
struct RulerRoomMenu: View {
    /// Русский ключ.
    let title: String
    var icon = "square.split.bottomrightquarter"
    let pick: (UUID?) -> Void
    @EnvironmentObject private var store: AppStore

    var body: some View {
        if store.floorPlans.count > 1 {
            Menu {
                ForEach(store.floorPlans) { plan in Button(plan.name.tr) { pick(plan.id) } }
            } label: { MaketButtonFace(title: title, icon: icon, kind: .second) }
        } else {
            Button { Haptics.tap(); pick(store.floorPlans.first?.id) } label: { MaketButtonFace(title: title, icon: icon, kind: .second) }
                .buttonStyle(PressScaleStyle(scale: 0.98))
        }
    }
}

/// «Записать в комнату»: размеры остаются в ней — на вкладке «Размеры» и в списке для мастера.
struct RulerRoomRow: View {
    let marks: [RulerMark]
    @EnvironmentObject private var store: AppStore
    /// Куда записали.
    @State private var saved: String?

    var body: some View {
        if let saved {
            Label(String(format: "Записано в «%@»".tr, saved), systemImage: "checkmark.circle.fill").font(.headline).foregroundStyle(Theme.success).frame(minHeight: 48)
        } else if !store.floorPlans.isEmpty {
            RulerRoomMenu(title: "Записать в комнату", icon: "square.and.pencil") { room in
                guard let room, let plan = store.floorPlans.first(where: { $0.id == room }) else { return }
                store.noteSizes(marks, room: room)
                withAnimation(.snappy) { saved = plan.name.tr }
                Haptics.success()
            }
        }
    }
}

extension AppStore {
    /// Замеры рулеткой — в комнату. Тот же замер (подписали ещё раз) заменяет прежнюю запись, второй не появляется.
    func noteSizes(_ marks: [RulerMark], room: UUID) {
        guard !marks.isEmpty, var plan = floorPlans.first(where: { $0.id == room }) else { return }
        var measure = plan.measure ?? RoomMeasure(method: MaketMeasureLog.recorded(plan)?.rawValue)
        for mark in marks {
            measure.notes.removeAll { $0.id == mark.id || (!mark.title.isEmpty && $0.title == mark.title && abs($0.length - mark.length) < 0.001) }
            let title = mark.title.isEmpty ? "Размер".tr : mark.title
            measure.notes.append(RoomMeasure.Note(id: mark.id, title: MeasuredRoomNames.unique(title, among: measure.notes.map(\.title)), length: mark.length, date: Date()))
        }
        plan.measure = measure
        savePlan(plan)
        track("ruler_noted")
    }

    /// Запись больше не нужна; «Отменить» возвращает её на место.
    func dropNote(_ note: RoomMeasure.Note, room: UUID) {
        guard var plan = floorPlans.first(where: { $0.id == room }) else { return }
        plan.measure?.drop(note.id)
        savePlan(plan)
        UndoCenter.shared.deleted("Размер удалён".tr) { [weak self] in
            guard let self, var plan = self.floorPlans.first(where: { $0.id == room }) else { return }
            plan.measure?.restore(note)
            self.savePlan(plan)
        }
    }
}

/// «Записано рулеткой» на вкладке «Размеры» комнаты.
struct RoomNotesCard: View {
    let plan: FloorPlan
    @EnvironmentObject private var store: AppStore

    var body: some View {
        let notes = plan.measure?.notes ?? []
        if !notes.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                SectionHeader("Записано рулеткой", inCard: true)
                ForEach(notes) { note in
                    HStack(spacing: 10) {
                        Text(verbatim: note.title).font(.body).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Text(verbatim: Units.length(note.length)).font(.headline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.ink)
                        Button { store.dropNote(note, room: plan.id) } label: {
                            Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted).frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.9))
                        .accessibilityLabel(Text(verbatim: "Удалить".tr + ": " + note.title))
                    }
                    .frame(minHeight: 48)
                    .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
                }
            }
            .padding(.leading, 16).padding(.trailing, 6).padding(.vertical, 10).softCard()
        }
    }
}
