import SwiftUI
import Combine

/// «Сделать дизайн»: назначение → стиль → пожелания. Кнопка с ценой закреплена внизу; комнату в этом стиле можно увидеть сразу.
struct DesignRequestSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var billing = BillingCenter.shared
    @ObservedObject private var previews = StylePreviews.shared
    /// Тип по скану, названию или прошлому варианту.
    var suggested: RoomKind? = nil
    var reason: String? = nil
    /// Комната: по её 3D‑макету рисуется проба стиля.
    var plan: FloorPlan? = nil
    let onSubmit: (String, String, String) -> Void
    /// За человека не выбрано ничего: ИИ начнёт, только когда выбран стиль и нажата кнопка.
    @State private var style: DesignStyle?
    @State private var purpose = ""
    @State private var wishes = ""
    @State private var own: [String: UIImage] = [:]
    @State private var viewing: FloorPlanDetailView.PhotoSheetItem?

    private let purposes = ["Санузел", "Кухня", "Кухня‑гостиная", "Гостиная", "Спальня", "Детская", "Кабинет", "Прихожая", "Студия", "Терраса"]
    private var chosen: RoomKind? { RoomKind.keyword(purpose) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                purposeBlock
                DesignBlock(title: "Стиль", asks: style == nil) {
                    StyleStrip(selection: $style, previews: own)
                    if let style, plan != nil, store.photorealAvailable { myRoom(style) }
                }
                DesignBlock(title: "Пожелания", value: "по желанию") {
                    TextField((chosen == .bathroom ? "Например: душ вместо ванны, место под стиральную машину" : "Например: рабочее место у окна, кровать 180 см").tr,
                              text: $wishes, axis: .vertical)
                        .lineLimit(2...6).padding(14).fieldSurface()
                }
            }
            .padding(20)
            .readableWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .screenBackground()
        .maketPinned {
            PrimaryButton(title: submitTitle, icon: "wand.and.stars") { submit() }
                .maketDisabled(submitReason, dims: false)
            if submitReason == nil {
                Text("Расстановка мебели, отделка и материалы. Обычно 1–2 минуты.").captionStyle().multilineTextAlignment(.center)
            }
        }
        .navigationTitle("Сделать дизайн").helperScreen("Сделать дизайн")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
        .fullScreenCover(item: $viewing) { item in RenderResultView(image: item.image, title: style?.title ?? "Рендер") }
        .onAppear {
            if purpose.isEmpty, let suggested { purpose = suggested.purposeTitle }
            loadOwn()
        }
        .onReceive(previews.saved) { id in if id == plan?.id { withAnimation(.snappy) { loadOwn() } } }
    }

    private func loadOwn() {
        guard let plan else { return }
        own = StylePreviews.all(plan.id)
    }

    // MARK: Назначение

    private var purposeBlock: some View {
        DesignBlock(title: "Какая это комната?", asks: purpose.isEmpty) {
            if let suggested, let line = suggestion(suggested) { Text(verbatim: line).captionStyle().fixedSize(horizontal: false, vertical: true) }
            FlowChips(items: purposes, selection: $purpose)
            if let suggested, let chosen, suggested != chosen {
                Label(String(format: "Похоже на другое: %@. Проверьте, пожалуйста.".tr, suggested.russianName.tr), systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// «Похоже, это кухня — в скане есть плита».
    private func suggestion(_ kind: RoomKind) -> String? {
        String(format: "Похоже, это %@".tr, kind.russianName.tr) + (reason.map { " — \($0.tr)" } ?? "")
    }

    // MARK: Своя комната в этом стиле

    @ViewBuilder private func myRoom(_ style: DesignStyle) -> some View {
        let id = plan.map { StylePreviews.key($0.id, style.id) } ?? ""
        if let run = previews.runs[id] {
            DrawingCard(image: StylePicture.image(style.id), since: run, usual: 40, notes: ["Обычно до минуты. Картинка сохранится у этой комнаты."], height: 170)
        } else if let image = own[style.id] {
            Button { Haptics.tap(); viewing = FloorPlanDetailView.PhotoSheetItem(image: image) } label: {
                Image(uiImage: image).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
                    .overlay(alignment: .topLeading) { MaketTag("Ваша комната", kind: .photo).padding(10) }
                    .overlay(alignment: .bottomTrailing) { MadeByAIBadge().padding(10) }
            }
            .buttonStyle(PressScaleStyle(scale: 0.99))
            .accessibilityLabel(Text(verbatim: "Ваша комната".tr + ". " + style.title.tr))
        } else {
            Button { Haptics.tap(); draw(style) } label: { SecondaryActionLabel(title: previewTitle, icon: "eye") }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                .disabled(!previews.runs.isEmpty)
            Text("Одна картинка, чтобы примерить стиль. Около 30 секунд.").captionStyle()
        }
        if let failure = previews.failures[id] { DesignFailureCard(text: failure) { draw(style) } }
    }

    private var previewTitle: String {
        let name = "Показать мою комнату".tr, price = StudioRenderPricing.hd()
        return price.isLoading ? name : name + " · " + price.text
    }

    private func draw(_ style: DesignStyle) {
        guard let plan else { return }
        previews.draw(style, plan: plan, store: store)
    }

    // MARK: Главная кнопка

    private var submitTitle: String {
        guard let style else { return "Сделать дизайн" }
        let name = String(format: "Сделать дизайн «%@»".tr, style.title.tr)
        guard let credits = billing.credits(for: "json"), billing.me?.enabled == true else { return name }
        return name + " · " + (billing.isEstimate("json") ? "около".tr + " " : "") + CreditsText.count(credits)
    }

    /// Почему кнопка недоступна. Русский ключ; nil — всё выбрано.
    private var submitReason: String? {
        if purpose.isEmpty { return "Выберите, какая это комната." }
        if style == nil { return "Выберите стиль." }
        return nil
    }

    private func submit() {
        guard submitReason == nil, let style else { return }
        onSubmit(style.title, purpose, wishes.trimmingCharacters(in: .whitespacesAndNewlines))
        dismiss()
    }

    /// Комната, одетая в стиль, — для пробы: расстановка и отделка встроенного дизайнера, цвета стен и пола — с карточки
    /// стиля (палитра: стена, пол, акцент, текстиль).
    static func styledProposal(_ item: DesignStyle, plan: FloorPlan) -> DesignProposal? {
        guard var proposal = OfflineDesigner.propose(plan: plan, style: item.title, purpose: "", wishes: "") else { return nil }
        proposal.palette = item.palette
        if let wall = item.palette.first { proposal.walls.color = wall }
        if item.palette.count > 1 { proposal.floor.color = item.palette[1] }
        proposal.renderPromptEnglish = item.english
        return proposal
    }
}

// MARK: - Пробы стилей: «Показать мою комнату»

/// Рисует приложение, а не лист: закрыли — картинка всё равно сохранится у комнаты и будет ждать в этом же листе.
/// Файлы — рядом с «Как станет»: RoomLooks/<комната>-style-<стиль>.jpg.
@MainActor final class StylePreviews: ObservableObject {
    static let shared = StylePreviews()

    /// Когда начали, по «<комната>-style-<стиль>».
    @Published private(set) var runs: [String: Date] = [:]
    @Published private(set) var failures: [String: String] = [:]
    /// Комната, у которой появилась картинка.
    let saved = PassthroughSubject<UUID, Never>()

    static func key(_ plan: UUID, _ style: String) -> String { "\(plan.uuidString)-style-\(style)" }

    private static func url(_ plan: UUID, _ style: String) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("RoomLooks", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent(key(plan, style) + ".jpg")
    }

    static func all(_ plan: UUID) -> [String: UIImage] {
        DesignStyle.all.reduce(into: [:]) { out, style in out[style.id] = UIImage(contentsOfFile: url(plan, style.id).path) }
    }

    /// Точный 3D‑вид от входа → картинка в стиле через общий конвейер. Стиль сначала ставится в 3D (отделка, цвета, мебель):
    /// ИИ добавляет только материалы и свет, а сверка линий сравнивает одно и то же.
    func draw(_ item: DesignStyle, plan: FloorPlan, store: AppStore) {
        let id = Self.key(plan.id, item.id)
        guard runs[id] == nil else { return }
        runs[id] = Date()
        failures[id] = nil
        Task {
            defer { runs[id] = nil }
            let styled = DesignRequestSheet.styledProposal(item, plan: plan)
            guard let shot = Room3DBuilder.interiorShots(plan: plan, proposal: styled).first,
                  let sketch = await LockedShots.roomAsync(plan: plan, proposal: styled, shot: shot) else {
                failures[id] = "Не получилось снять вид комнаты. Проверьте размеры и попробуйте ещё раз."
                return
            }
            var recipe = RenderRecipe(feature: .design, view: .interior, fov: sketch.fov, aspect: "4:3")
            recipe.light = .day
            recipe.outside = .plain
            // Только материалы и цвета стиля: вид комнаты, размеры и отделка — в фактах.
            recipe.style = item.english
            // Свой «почерк» у каждого стиля этой комнаты: пробы не тянут материалы друг у друга.
            let job = RenderJobState.shared("style-\(plan.id)-\(item.id)")
            job.begin(frames: 1)
            do {
                // Свой ключ на нажатие: повтор после обрыва получает ту же картинку без второй оплаты.
                let result = try await LockedShots.render(sketch, recipe: recipe, facts: Room3DBuilder.facts(plan: plan, proposal: styled),
                                                          requestKey: "render:style-\(plan.id)-\(item.id):\(UUID().uuidString.prefix(8))",
                                                          library: .renders, useAnchor: false, job: job, store: store)
                guard !result.fallback else {
                    // ИИ исказил комнату: её точный 3D‑вид за «комнату в этом стиле» не выдаём, кредиты сервер вернул.
                    failures[id] = result.fallbackMessage(" ")
                    Haptics.warning()
                    return
                }
                if let data = result.image.jpegData(compressionQuality: 0.88) { try? data.write(to: Self.url(plan.id, item.id), options: .atomic) }
                Haptics.success()
                saved.send(plan.id)
            } catch {
                failures[id] = error.localizedDescription
                HelperCenter.shared.offerTopUp(error)
            }
        }
    }
}

/// A tiny interior drawn in four colours: wall, floor, sofa, accent.
struct StyleRoomIllustration: View {
    let palette: [String]
    private func color(_ index: Int, _ fallback: Color) -> Color { palette.indices.contains(index) ? (Color(hex: palette[index]) ?? fallback) : fallback }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let wall = color(0, .gray), floor = color(1, .brown), sofa = color(2, .black), accent = color(3, .orange)
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [wall, wall.opacity(0.82)], startPoint: .top, endPoint: .bottom)
                // Window with daylight
                RoundedRectangle(cornerRadius: 3).fill(LinearGradient(colors: [Color.white.opacity(0.95), Color(red: 0.80, green: 0.88, blue: 0.95)], startPoint: .top, endPoint: .bottom))
                    .frame(width: w * 0.22, height: h * 0.38).offset(x: w * 0.66, y: h * 0.12)
                Rectangle().fill(sofa.opacity(0.35)).frame(width: 1.5, height: h * 0.38).offset(x: w * 0.77 - 0.75, y: h * 0.12)
                // Picture on the wall
                RoundedRectangle(cornerRadius: 2).fill(accent.opacity(0.85))
                    .overlay(RoundedRectangle(cornerRadius: 2).stroke(sofa.opacity(0.4), lineWidth: 1))
                    .frame(width: w * 0.16, height: h * 0.18).offset(x: w * 0.22, y: h * 0.18)
                // Floor
                Path { path in
                    path.move(to: CGPoint(x: 0, y: h * 0.68)); path.addLine(to: CGPoint(x: w, y: h * 0.68))
                    path.addLine(to: CGPoint(x: w, y: h)); path.addLine(to: CGPoint(x: 0, y: h)); path.closeSubpath()
                }
                .fill(LinearGradient(colors: [floor, floor.opacity(0.75)], startPoint: .top, endPoint: .bottom))
                // Rug
                Ellipse().fill(accent.opacity(0.35)).frame(width: w * 0.5, height: h * 0.12).offset(x: w * 0.16, y: h * 0.80)
                // Sofa
                RoundedRectangle(cornerRadius: 5).fill(sofa).frame(width: w * 0.46, height: h * 0.14).offset(x: w * 0.12, y: h * 0.52)
                RoundedRectangle(cornerRadius: 6).fill(sofa.opacity(0.9)).frame(width: w * 0.50, height: h * 0.12).offset(x: w * 0.10, y: h * 0.62)
                RoundedRectangle(cornerRadius: 3).fill(accent).frame(width: w * 0.09, height: h * 0.08).offset(x: w * 0.16, y: h * 0.55)
                // Floor lamp
                Rectangle().fill(sofa.opacity(0.8)).frame(width: 1.5, height: h * 0.36).offset(x: w * 0.66, y: h * 0.40)
                MaketPlate().fill(accent.opacity(0.9)).frame(width: w * 0.08, height: h * 0.06).offset(x: w * 0.625, y: h * 0.36)
                Circle().fill(Color.yellow.opacity(0.18)).frame(width: w * 0.22, height: w * 0.22).blur(radius: 8).offset(x: w * 0.555, y: h * 0.26)
                // Plant
                Circle().fill(Color(red: 0.36, green: 0.52, blue: 0.36)).frame(width: w * 0.10, height: w * 0.10).offset(x: w * 0.84, y: h * 0.55)
                RoundedRectangle(cornerRadius: 2).fill(floor.opacity(0.9)).frame(width: w * 0.06, height: h * 0.08).offset(x: w * 0.86, y: h * 0.63)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Wrapping chips (simple flow layout).
struct FlowChips: View {
    let items: [String]
    @Binding var selection: String
    var body: some View {
        FlowLayout(spacing: 8) {
            ForEach(items, id: \.self) { item in
                Button { Haptics.tap(); selection = item } label: {
                    Text(item.tr).font(.subheadline.weight(.semibold)).padding(.horizontal, 15).padding(.vertical, 10)
                        .background {
                            if selection == item { MaketPlate().fill(Theme.accentGradient) } else { MaketPlate().fill(Theme.panel) }
                        }
                        .overlay(MaketPlate().strokeBorder(selection == item ? Color.clear : Theme.stroke, lineWidth: 1))
                        .foregroundStyle(selection == item ? Theme.onAccent : Theme.ink)
                        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: selection == item)
                }
                .buttonStyle(.pressScale)
            }
        }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? 360
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > maxWidth && x > 0 { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(maxWidth, widest), height: y + rowHeight)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX && x > bounds.minX { x = bounds.minX; y += rowHeight + spacing; rowHeight = 0 }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
