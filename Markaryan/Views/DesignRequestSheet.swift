import SwiftUI
import QuickLook
import Photos

struct DesignRequestSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    /// Type found by the scan / plan name / previous concept.
    var suggested: RoomKind? = nil
    var reason: String? = nil
    /// The room: its exact 3D model is the base of the style previews.
    var plan: FloorPlan? = nil
    let onSubmit: (String, String, String) -> Void
    /// Nothing is chosen for the user: the AI starts only after the style is picked and «Сгенерировать» is pressed.
    @State private var style: DesignStyle?
    @State private var purpose = ""
    @State private var wishes = ""
    @State private var previews: [String: UIImage] = [:]
    /// Styles whose preview is the exact 3D frame (the AI distorted the room): no «ИИ» badge, and the preview can be redrawn.
    @State private var exactStyles: Set<String> = []
    @State private var loadingStyle: String?
    @State private var previewError: String?
    /// Превью в работе: закрыли лист — превью останавливается (кадр больше никто не увидит, кредиты не тратим).
    @State private var previewTask: Task<Void, Never>?
    @State private var opened: FloorPlanDetailView.PhotoSheetItem?

    private let purposes = ["Санузел", "Кухня", "Кухня‑гостиная", "Гостиная", "Спальня", "Детская", "Кабинет", "Прихожая", "Студия", "Терраса"]
    private var chosen: RoomKind? { RoomKind.keyword(purpose) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                SectionTitle(eyebrow: "ИИ‑дизайнер", title: "Каким будет\nэто помещение?")

                VStack(alignment: .leading, spacing: 10) {
                    sectionLabel("Назначение", icon: "square.split.bottomrightquarter.fill", palette: .blue)
                    if let suggested {
                        Label(String(format: "Определено по скану: %@".tr, suggested.russianName.tr) + (reason.map { " — \($0.tr)" } ?? ""), systemImage: "checkmark.seal.fill")
                            .font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                            .symbolEffect(.bounce, value: suggested.russianName)
                    }
                    FlowChips(items: purposes, selection: $purpose)
                    if let chosen {
                        Text(chosen.allowedShort.tr).font(.footnote).foregroundStyle(Theme.muted)
                        if let suggested, suggested != chosen {
                            Label(String(format: "По скану это %@, а выбрано «%@». Проверьте назначение.".tr, suggested.russianName.tr, purpose.tr), systemImage: "exclamationmark.triangle.fill")
                                .font(.footnote).foregroundStyle(Theme.danger)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 12) {
                    sectionLabel(style == nil ? "Стиль — выберите карточку" : "Стиль", icon: "paintpalette.fill", palette: .violet,
                                 highlight: style == nil)
                    LazyVGrid(columns: AdaptiveGrid.tiles, spacing: 12) {
                        ForEach(Array(DesignStyle.all.enumerated()), id: \.element.id) { index, item in
                            Button { Haptics.selection(); withAnimation(.spring(response: 0.4, dampingFraction: 0.82)) { style = item } } label: {
                                StyleCard(style: item, selected: style?.id == item.id,
                                          preview: exactStyles.contains(item.id) ? nil : previews[item.id], loading: loadingStyle == item.id)
                            }
                            .buttonStyle(PremiumCardPressStyle())
                            .appearStagger(index: index, step: 0.04)
                        }
                    }
                    if let style { selectedStyleCard(style) }
                }

                VStack(alignment: .leading, spacing: 8) {
                    sectionLabel("Пожелания", icon: "text.bubble.fill", palette: .amber)
                    TextField(chosen == .bathroom ? "Например: душ с трапом вместо ванны, подвесной унитаз, место под стиральную машину" : "Например: рабочее место у окна, много хранения, кровать 180 см, светлый пол", text: $wishes, axis: .vertical)
                        .lineLimit(3...6).padding(14).softCard(radius: 18)
                }

                // Одно главное действие листа: цена и что получится — сразу под кнопкой.
                VStack(spacing: 8) {
                    PrimaryButton(title: submitTitle, icon: "wand.and.stars") {
                        guard !purpose.isEmpty, let style else { Haptics.warning(); return }
                        onSubmit(style.title, purpose, wishes.trimmingCharacters(in: .whitespacesAndNewlines))
                        dismiss()
                    }
                    .maketDisabled(submitReason, dims: false)
                    PaidNote(kind: "json")
                    Text("Дизайн — расстановка мебели, отделка и материалы. Рендеры — следующим шагом.")
                        .font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(20)
            .readableWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .screenBackground(mesh: false)
        .navigationTitle("Новый дизайн").helperScreen("Новый дизайн")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } } }
        .sheet(item: $opened) { item in NavigationStack { RenderResultView(image: item.image, title: "Превью".tr + " · " + (style?.title ?? "стиль").tr) } }
        .onAppear { if purpose.isEmpty, let suggested { purpose = suggested.purposeTitle } }
        .onDisappear { previewTask?.cancel() }
        // Ошибка превью относится к своему стилю: выбрали другой — прежняя ошибка не висит под ним.
        .onChange(of: style?.id) { _, _ in if loadingStyle == nil { previewError = nil } }
    }

    private var canSubmit: Bool { !purpose.isEmpty && style != nil }

    /// Почему кнопка недоступна — что выбрать. Русский ключ; nil — всё выбрано.
    private var submitReason: String? {
        if purpose.isEmpty { return "Выберите назначение помещения вверху." }
        if style == nil { return "Выберите карточку стиля — под ней будет видно, что в него входит." }
        return nil
    }

    /// Заголовок блока листа: объёмная плитка и название.
    private func sectionLabel(_ title: String, icon: String, palette: IconPalette, highlight: Bool = false) -> some View {
        HStack(spacing: 10) {
            GradientIconTile(icon, palette: palette, size: 32, selected: highlight)
            Text(title.tr).font(.cardTitle).foregroundStyle(highlight ? Theme.accent : Theme.ink)
                .contentTransition(.opacity)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    /// Подпись главной кнопки: чего не хватает или что будет создано.
    private var submitTitle: String {
        if purpose.isEmpty { return "Выберите назначение" }
        guard let style else { return "Выберите стиль" }
        return String(format: "Сгенерировать дизайн «%@»".tr, style.title.tr)
    }

    /// Превью стиля — второстепенное действие: одна картинка, чтобы примерить стиль до дизайна.
    private func previewButton(_ style: DesignStyle, redraw: Bool = false) -> some View {
        let loading: Bool = loadingStyle == style.id
        return VStack(alignment: .leading, spacing: 8) {
            Button { previewTask?.cancel(); previewTask = Task { await makePreview(style) } } label: {
                if loading {
                    HStack(spacing: 8) {
                        ProgressView().tint(Theme.accent)
                        Text("ИИ рисует вашу комнату… ~30 с").font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(Theme.accent)
                    .frame(maxWidth: .infinity).frame(minHeight: 54).padding(.horizontal, 16)
                    .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                } else {
                    SecondaryActionLabel(title: redraw ? "Перерисовать" : "Показать мою комнату в этом стиле",
                                         icon: redraw ? "arrow.clockwise" : "eye.fill")
                }
            }
            .buttonStyle(PremiumPressStyle())
            .disabled(loadingStyle != nil)
            LockedPriceNote(frames: 1)
            Text("Превью — одна картинка, чтобы примерить стиль. Мебель и материалы — в дизайне ниже.")
                .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func selectedStyleCard(_ style: DesignStyle) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(style.title.tr).font(.title3.bold())
                Spacer()
                HStack(spacing: 4) {
                    ForEach(style.palette, id: \.self) { hex in Circle().fill(Color(hex: hex) ?? .gray).frame(width: 16, height: 16) }
                }
            }
            Text(style.summary.tr).font(.subheadline).foregroundStyle(Theme.ink.opacity(0.85))
            FlowLayout(spacing: 6) {
                ForEach(style.materials, id: \.self) { material in
                    Text(material.tr).font(.footnote.weight(.medium)).foregroundStyle(Theme.inkSecondary).padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Theme.panelRaised, in: MaketPlate())
                }
            }
            let exact = exactStyles.contains(style.id)
            if let image = previews[style.id] {
                Image(uiImage: image).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .onTapGesture { opened = FloorPlanDetailView.PhotoSheetItem(image: image) }
                if exact {
                    // The AI distorted the room: this is the exact 3D frame of the style, not an AI preview — it can be redrawn.
                    Label(GeometryLockedRender.fallbackNote.tr, systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(Theme.danger).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Превью вашей комнаты в этом стиле от ИИ. Итоговый рендер будет по готовому дизайну.").font(.footnote).foregroundStyle(Theme.muted)
                }
            }
            if plan != nil && store.photorealAvailable && (previews[style.id] == nil || exact) {
                previewButton(style, redraw: exact)
            }
            if let previewError { Label(previewError.tr, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.danger) }
        }
        .padding(16)
        .panelCard(20)
    }

    /// The exact 3D model of the scan from the entrance → a photoreal picture in the style, through the shared
    /// geometry-locked pipeline (exact sketch passes, recipe on the server, line check on the iPhone, fix retries;
    /// the exact 3D frame with a note if the AI distorts the room).
    /// The style is built in 3D first (its finishes, colours and a furnished layout by the built-in designer), so the
    /// change is already in image 1: the AI only adds realism and the geometry check compares like with like.
    @MainActor private func makePreview(_ item: DesignStyle) async {
        guard let plan else { return }
        loadingStyle = item.id
        previewError = nil
        defer { loadingStyle = nil }
        let styled = Self.styledProposal(item, plan: plan)
        guard let shot = Room3DBuilder.interiorShots(plan: plan, proposal: styled).first,
              let sketch = await LockedShots.roomAsync(plan: plan, proposal: styled, shot: shot) else {
            previewError = "Не удалось построить 3D‑кадр комнаты."
            return
        }
        var recipe = RenderRecipe(feature: .design, view: .interior, fov: sketch.fov, aspect: "4:3")
        recipe.light = .day
        recipe.outside = .plain
        // Only the style's materials and colours (fits the server's style limit and does not invite a new layout);
        // the room kind, sizes and finishes are in the facts.
        recipe.style = item.english
        // Свой «почерк» у каждого стиля этой комнаты: превью разных стилей не тянут материалы друг у друга.
        let job = RenderJobState.shared("style-\(plan.id)-\(item.id)")
        job.begin(frames: 1)
        do {
            // Own key per press: a re-send after a dropped connection or a return from background joins the draw in flight
            // (or gets its cached answer) instead of being billed again; a new press is a new variant, not the cached one.
            let requestKey = "render:style-\(plan.id)-\(item.id):\(UUID().uuidString.prefix(8))"
            let result = try await LockedShots.render(sketch, recipe: recipe, facts: Room3DBuilder.facts(plan: plan, proposal: styled),
                                                      requestKey: requestKey, library: .renders, useAnchor: false, job: job, store: store)
            withAnimation(.snappy) { previews[item.id] = result.image }
            if result.fallback {
                // The fallback note is shown under this style's frame (per style, not as the sheet's last error).
                exactStyles.insert(item.id)
                Haptics.warning()
            } else {
                exactStyles.remove(item.id)
                Haptics.success()
            }
        } catch {
            // Закрыли лист — тихо, без ошибки.
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            previewError = error.localizedDescription
            HelperCenter.shared.offerTopUp(error)
        }
    }

    /// The room dressed in the style for the preview sketch: the built-in designer's layout and finishes for this style,
    /// with the style card's own wall and floor colours (palette: wall, floor, accent, textile).
    static func styledProposal(_ item: DesignStyle, plan: FloorPlan) -> DesignProposal? {
        guard var proposal = OfflineDesigner.propose(plan: plan, style: item.title, purpose: "", wishes: "") else { return nil }
        proposal.palette = item.palette
        if let wall = item.palette.first { proposal.walls.color = wall }
        if item.palette.count > 1 { proposal.floor.color = item.palette[1] }
        proposal.renderPromptEnglish = item.english
        return proposal
    }
}

/// A style in the gallery: an AI preview of the room when made, otherwise a small drawn room in the style's colours.
struct StyleCard: View {
    let style: DesignStyle
    let selected: Bool
    var preview: UIImage? = nil
    var loading = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topTrailing) {
                Group {
                    if let preview {
                        Image(uiImage: preview).resizable().scaledToFill()
                    } else {
                        StyleRoomIllustration(palette: style.palette)
                    }
                }
                .frame(height: 128).frame(maxWidth: .infinity).clipped()
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                if loading {
                    ProgressView().tint(.white).padding(8).background(.black.opacity(0.5), in: MaketPlate()).padding(6)
                } else if preview != nil {
                    Text("ИИ").font(.footnote.weight(.heavy)).padding(.horizontal, 7).padding(.vertical, 4)
                        .background(Theme.accentGradient, in: MaketPlate()).foregroundStyle(Theme.onAccent).padding(6)
                }
                if selected && !loading {
                    Image(systemName: "checkmark.circle.fill").font(.title3).symbolRenderingMode(.palette)
                        .foregroundStyle(Theme.onAccent, Theme.fill)
                        .padding(6)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            Text(style.title.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1)
            Text(style.tagline.tr).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
        }
        .padding(8)
        .softCard(radius: 20)
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(selected ? Theme.accent : .clear, lineWidth: 2))
        .scaleEffect(selected ? 1 : 0.98)
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: selected)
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
