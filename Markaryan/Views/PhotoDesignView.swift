import SwiftUI
import PhotosUI
import Photos
import ImageIO
import CoreImage
import CoreImage.CIFilterBuiltins

/// «Дизайн по фото»: a photo of any part of the house — the AI makes a new design,
/// or changes only what the user wrote. Nothing starts until the user has chosen and pressed «Сгенерировать».
/// Every result is saved on the iPhone and can be corrected again in plain words.
struct PhotoDesignView: View {
    /// Дизайн готов — галочка и конфетти (на списании и ошибке их нет).
    @State private var celebrate = false
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var billing = BillingCenter.shared
    /// С чего начать сразу: кнопки «Сфотографировать комнату» и «Из галереи» на вкладке «Дизайн». Срабатывает один раз.
    enum Start { case camera, gallery }
    @MainActor static var startWith: Start?
    /// Стиль, выбранный заранее (из «Галереи идей»).
    var initialStyle: DesignStyle? = nil
    /// Сохранённый дизайн (`PhotoDesignRecord.id`) — открыть сразу.
    private var openRecord: UUID?

    init(initialStyle: DesignStyle? = nil, open record: UUID? = nil) {
        self.initialStyle = initialStyle
        openRecord = record
    }
    @State private var source: UIImage?
    @State private var results: [UIImage] = []
    /// Which model drew each variant (the picked one, or the next one when it failed).
    @State private var resultModels: [String] = []
    @State private var shown = 0
    @State private var room: PhotoDesignRoom?
    @State private var mode: PhotoDesignMode = .redesign
    @State private var style: DesignStyle?
    @State private var wishes = ""
    @State private var correction = ""
    @State private var record: PhotoDesignRecord?
    @State private var library: [PhotoDesignRecord] = []
    @State private var confirmDelete: PhotoDesignRecord?
    @State private var isLoading = false
    /// Какое фото сейчас на экране: сменили фото или открыли другой дизайн во время рендера — готовый кадр прежнего фото
    /// не ляжет к новому (он уже в «Мои файлы»).
    @State private var photoToken = UUID()
    @State private var error: String?
    @State private var pickerItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var showGallery = false
    @State private var captured: UIImage?
    @State private var shareFile: SharedFile?
    @State private var saved = false
    @State private var addedToProject = false
    @State private var opened: FloorPlanDetailView.PhotoSheetItem?
    /// The client's own tile, facade, sanitary ware… for the render.
    @State private var materials: [MaterialReference] = []
    /// Проверка фото до платного вызова: тёмное, пересвеченное, смазанное, маленькое.
    @State private var quality: PhotoQuality.Report?
    @State private var checkingQuality = false
    /// «Всё равно продолжить» — для этого фото больше не предупреждаем.
    @State private var qualityAccepted = false
    @State private var qualityNudge = 0
    /// Ключ варианта, ответ на который не дошёл (связь, срок): тот же запрос ещё раз забирает готовый кадр.
    @State private var pending: (signature: String, key: String)?
    /// Последний выбор: что на фото, что сделать и стиль — подставляются при следующем открытии.
    @AppStorage("photoDesign.room") private var savedRoom = ""
    @AppStorage("photoDesign.mode") private var savedMode = ""
    @AppStorage("photoDesign.style") private var savedStyle = ""
    @State private var restoredChoices = false
    /// «Оставить как есть»: окно и дверь, трубы и розетки, пол.
    @State private var keep: Set<PhotoDesignKeep> = [.openings, .pipes]
    @FocusState private var correctionFocused: Bool

    private var current: UIImage? { results.indices.contains(shown) ? results[shown] : nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if source == nil {
                    header
                    StepsBar(steps: ["Фото", "Стиль", "Результат"], current: 0, hint: "сфотографируйте комнату или выберите фото")
                    FeatureGuideCard(.photoDesign)
                }
                // Как в макете: сначала результат («как станет»), под ним — снова выбор стиля для следующего варианта.
                if let source, let current { resultCard(before: source, after: current) }
                if isLoading { loadingCard }
                if let error {
                    Label(error.tr, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.danger)
                }
                sourceCard
                if source != nil {
                    settings
                    MaterialReferencesSection(items: $materials, screen: "Дизайн по фото / Live", room: room?.title ?? "не выбрано")
                    qualityBanner
                    generateButton
                }
                savedDesigns
                if !store.photorealAvailable {
                    InfoNote(text: "Дизайн по фото сейчас недоступен: картинки ИИ не подключены.")
                }
            }
            .padding(20)
            .animation(.spring(response: 0.45, dampingFraction: 0.86), value: results.count)
            .animation(.spring(response: 0.45, dampingFraction: 0.86), value: source != nil)
            .readableWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .screenBackground()
        .overlay { MaketSuccess(isPresented: $celebrate) }
        .navigationTitle("Дизайн по фото").helperScreen("Дизайн по фото").featureIntro(.photoDesign)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: pickerItem) { _, item in Task { await load(item) } }
        .sheet(isPresented: $showCamera) { CameraCaptureView(image: $captured).ignoresSafeArea() }
        .photosPicker(isPresented: $showGallery, selection: $pickerItem, matching: .images)
        .onChange(of: captured) { _, image in
            guard let image else { return }
            captured = nil
            start(with: image)
        }
        .onAppear {
            library = PhotoDesignLibrary.all()
            restoreChoices()
            startIfAsked()
            if record == nil, source == nil, let saved = library.first(where: { $0.id == openRecord }) { open(saved) }
        }
        .confirmationDialog("Удалить этот дизайн с iPhone?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }), titleVisibility: .visible) {
            Button("Удалить", role: .destructive) {
                if let item = confirmDelete {
                    PhotoDesignLibrary.delete(item.id)
                    if record?.id == item.id { record = nil }
                    withAnimation(.snappy) { library = PhotoDesignLibrary.all() }
                }
                confirmDelete = nil
            }
        } message: {
            Text("Оплаченное останется в «Профиль → История кредитов → Оплаченные».")
        }
        .sheet(item: $shareFile) { file in ActivityShareSheet(items: [file.url]) }
        .sheet(item: $opened) { item in NavigationStack { RenderResultView(image: item.image, title: "Дизайн".tr + " · " + (room ?? .other).title.tr) } }
    }

    /// Камера или галерея — сразу, как только экран приехал: лист поверх идущего перехода iOS может не показать.
    private func startIfAsked() {
        guard let start = Self.startWith else { return }
        Self.startWith = nil
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            if start == .camera, UIImagePickerController.isSourceTypeAvailable(.camera) { showCamera = true } else { showGallery = true }
        }
    }

    // MARK: Parts

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            KickerLabel("Фото → новый дизайн", icon: "camera.aperture")
            Text("Снимите помещение —\nувидьте его обновлённым").font(.system(.title, design: .default, weight: .heavy)).tracking(-0.8)
                .foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            Text("ИИ сохранит стены, окна и ракурс, а отделку, мебель и свет сделает в выбранном стиле. Все результаты сохраняются на iPhone.")
                .font(.subheadline).foregroundStyle(Theme.muted)
        }
    }

    private var sourceCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let source {
                ZStack(alignment: .topTrailing) {
                    Image(uiImage: source).resizable().scaledToFill()
                        .frame(maxWidth: .infinity).frame(height: 260).clipped()
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                    Text("Исходное фото").font(.footnote.weight(.bold)).padding(.horizontal, 9).padding(.vertical, 5)
                        .foregroundStyle(.white).glassSurface(in: MaketPlate(), tone: .dark).padding(10)
                }
                .overlay(alignment: .bottomLeading) {
                    Label(String(format: "%@ · сейчас".tr, (room ?? .other).title.tr), systemImage: "camera.fill")
                        .font(.footnote.weight(.bold)).foregroundStyle(.white)
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .glassSurface(in: MaketPlate(), tone: .dark).padding(10)
                }
                .transition(.scale(scale: 0.97).combined(with: .opacity))
            } else {
                // Пусто — крупная витрина «было → стало», чтобы сразу было понятно, что получится.
                BeforeAfterWipe()
                    .frame(height: 200)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                    .overlay(alignment: .topLeading) {
                        Text("Было → стало").font(.footnote.weight(.heavy)).padding(.horizontal, 9).padding(.vertical, 5)
                            .foregroundStyle(.white).glassSurface(in: MaketPlate(), tone: .dark).padding(10)
                    }
            }
            HStack(spacing: 10) {
                Button { showCamera = true } label: {
                    Label(source == nil ? "Снять сейчас" : "Новое фото", systemImage: "camera.fill").font(.buttonLabel)
                        .frame(maxWidth: .infinity).frame(minHeight: 52).foregroundStyle(Theme.onAccent)
                        .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
                }
                .buttonStyle(PremiumPressStyle())
                .disabled(!UIImagePickerController.isSourceTypeAvailable(.camera))
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Label("Из галереи", systemImage: "photo.on.rectangle").font(.buttonLabel)
                        .frame(maxWidth: .infinity).frame(minHeight: 52).foregroundStyle(Theme.accent)
                        .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .softCard()
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Оба режима видны сразу — карточками: что даёт каждый и сколько стоит вариант, до нажатия.
            VStack(alignment: .leading, spacing: 8) {
                settingsLabel("Что сделать", icon: "wand.and.stars", palette: .violet)
                MaketChoiceList(modeChoices, selection: $mode)
            }
            VStack(alignment: .leading, spacing: 8) {
                settingsLabel("Что на фото", icon: "photo.fill", palette: .blue, highlight: room == nil)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(PhotoDesignRoom.allCases.enumerated()), id: \.element) { index, item in
                            GlassChip(item.title, icon: item.icon, palette: IconPalette.cycle(index), selected: room == item) {
                                withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { room = item }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                settingsLabel(mode == .redesign ? "Стиль" : "Стиль (необязательно)", icon: "paintpalette.fill", palette: .pink,
                              highlight: mode == .redesign && style == nil)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        if mode == .refine {
                            Button { style = nil } label: {
                                VStack(spacing: 5) {
                                    Image(systemName: "circle.slash").font(.title2).frame(width: 86, height: 86)
                                        .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(style == nil ? Theme.accent : Theme.stroke, lineWidth: style == nil ? 2 : 1))
                                    Text("Как есть").font(.footnote.weight(.semibold))
                                }
                                .foregroundStyle(Theme.muted)
                            }
                            .buttonStyle(.plain)
                        }
                        ForEach(DesignStyle.all) { item in
                            Button { Haptics.selection(); withAnimation(.spring(response: 0.4, dampingFraction: 0.82)) { style = item } } label: {
                                PhotoDesignStyleTile(style: item, selected: style?.id == item.id)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(style?.id == item.id ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 6).padding(.horizontal, 2)
                }
                if let style { Text(style.summary.tr).font(.footnote).foregroundStyle(Theme.muted) }
            }
            VStack(alignment: .leading, spacing: 8) {
                settingsLabel("Оставить как есть", icon: "lock.fill", palette: .green)
                HStack(spacing: 8) {
                    ForEach(PhotoDesignKeep.allCases) { item in
                        let on = keep.contains(item)
                        Button {
                            Haptics.selection()
                            if on { keep.remove(item) } else { keep.insert(item) }
                        } label: {
                            HStack(spacing: 5) {
                                if on { Image(systemName: "checkmark").font(.caption.weight(.bold)) }
                                Text(item.title.tr).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                            }
                            .foregroundStyle(on ? Theme.onSelectedChip : Theme.ink)
                            .padding(.horizontal, 12).padding(.vertical, 9)
                            .background(on ? Theme.selectedChip : Theme.panel, in: MaketPlate())
                            .overlay(MaketPlate().strokeBorder(Theme.hairline, lineWidth: 0.75))
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.96))
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                settingsLabel("Примечание", icon: "text.bubble.fill", palette: .amber)
                TextField(room == .bathroom ? "Например: душ вместо ванны, крупная светлая плитка, тёплый свет" : room == .kitchen ? "Например: фасады цвета шалфея, столешница под камень, открытые полки" : "Например: светлый пол, больше хранения, рабочее место у окна", text: $wishes, axis: .vertical)
                    .lineLimit(2...5).padding(14).softCard(radius: 18)
            }
        }
        .onChange(of: room) { _, value in if let value { savedRoom = value.rawValue } }
        .onChange(of: mode) { _, value in savedMode = value.rawValue }
        .onChange(of: style?.id) { _, value in if let value { savedStyle = value } }
    }

    /// Предупреждение о качестве фото — прямо над кнопкой, до платного вызова.
    private var qualityBanner: some View {
        let retake: (() -> Void)? = UIImagePickerController.isSourceTypeAvailable(.camera) ? { showCamera = true } : nil
        return PhotoQualityBanner(report: qualityAccepted ? nil : quality, checking: checkingQuality, nudge: qualityNudge,
                                  onRetake: retake, onBrighten: { brighten() },
                                  onContinue: { withAnimation(.snappy) { qualityAccepted = true } })
    }

    /// Заголовок настройки: объёмная плитка и название; пока не выбрано — акцентом.
    private func settingsLabel(_ title: String, icon: String, palette: IconPalette, highlight: Bool = false) -> some View {
        HStack(spacing: 10) {
            GradientIconTile(icon, palette: palette, size: 30, selected: highlight)
            Text(title.tr).font(.cardTitle).foregroundStyle(highlight ? Theme.accent : Theme.ink)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    /// Два режима с пояснением и ценой одного варианта. Русские ключи.
    private var modeChoices: [MaketChoice<PhotoDesignMode>] {
        [
            MaketChoice(id: PhotoDesignMode.redesign, symbol: "sparkles", title: "Новый дизайн",
                        detail: "Новая отделка, мебель и свет в выбранном стиле. Стены, окна и ракурс останутся на месте.",
                        badge: modePrice(.redesign), badgeKind: .assistant, palette: .violet),
            MaketChoice(id: PhotoDesignMode.refine, symbol: "pencil.and.outline", title: "Доработать мой",
                        detail: "Всё остаётся как есть — ИИ меняет только то, что вы напишете в примечании.",
                        badge: modePrice(.refine), badgeKind: .assistant, palette: .blue)
        ]
    }

    /// Цена одного варианта в режиме — та же, что на кнопке «Показать», если выбрать этот режим.
    private func modePrice(_ value: PhotoDesignMode) -> String {
        if packLeft > 0 { return "Из пакета".tr }
        if let record, value == .redesign, let style, let made = record.style, made != style.id {
            return MaketPrice.label(MaketPrice.credits(.photoDesignStyle))
        }
        return MaketPrice.label(MaketPrice.credits(.photoDesign))
    }

    /// What is still to choose before the AI may start; nil — everything is chosen.
    private var missingChoice: String? {
        if room == nil { return "Выберите, что на фото" }
        if mode == .redesign && style == nil { return "Выберите стиль" }
        if mode == .refine && style == nil && wishes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Напишите, что изменить, или выберите стиль" }
        // Нераспознанный образец в рендер не попадёт — не даём заплатить за картинку без него.
        if materials.contains(where: \.recognizing) { return "Подождите: ИИ распознаёт ваш материал" }
        if materials.contains(where: { $0.failure != nil }) { return "Материал не распознан — повторите или уберите его" }
        return nil
    }

    /// Цена следующего варианта: новый стиль к уже сделанному дизайну — «другой стиль», иначе — вариант (цены — с сервера).
    private var variantPrice: Int? {
        if let record, mode == .redesign, let style, let made = record.style, made != style.id {
            return MaketPrice.credits(.photoDesignStyle)
        }
        return MaketPrice.credits(.photoDesign)
    }

    /// Остался пакет картинок — платится из него, а не кредитами.
    private var packLeft: Int {
        guard billing.me?.enabled == true else { return 0 }
        return billing.me?.packs?[BillingView.packKey("imageEdit")] ?? 0
    }

    /// Цена варианта на кнопке и в блоке: «4 кр.», «бесплатно» или «Из пакета».
    private var variantLabel: String { packLeft > 0 ? "Из пакета".tr : MaketPrice.label(variantPrice) }

    /// Блок цены до запуска: «4 кр. | за один вариант · ≈ 30 секунд / У вас 38 кр. · не выйдет — вернём».
    private var priceBox: some View {
        HStack(spacing: 12) {
            Text(variantLabel)
                .maketFont(26, .heavy, relativeTo: .title).tracking(-0.5).monospacedDigit()
                .foregroundStyle(Theme.assistant).lineLimit(1).minimumScaleFactor(0.6)
            Rectangle().fill(Theme.hairline).frame(width: 1, height: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text("за один вариант · ≈ 30 секунд").font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                Group {
                    if let balance = MaketPrice.balance {
                        Text(String(format: "У вас %@ · не выйдет — вернём".tr, CreditsText.count(balance)))
                    } else {
                        Text("Не выйдет — кредиты вернутся сами")
                    }
                }
                .font(.footnote).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.75))
    }

    /// «Показать · 4 кр.» и «Отменить» — как в макете; пока не всё выбрано, подсказка над кнопкой.
    private var generateButton: some View {
        VStack(alignment: .leading, spacing: 10) {
            priceBox
            if let missingChoice, !isLoading {
                Label(missingChoice.tr, systemImage: "hand.point.up.left.fill").font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                    .symbolEffect(.bounce, value: missingChoice)
            }
            MaketButtonRow {
                MaketButton(title: isLoading ? "ИИ работает…" : String(format: "Показать · %@".tr, variantLabel), icon: "wand.and.stars", fill: true) { generate() }
                    .disabled(isLoading || missingChoice != nil)
                MaketButton(title: isLoading ? "Закрыть" : "Отменить", primary: false) { dismiss() }
            }
        }
    }

    /// Designs made earlier: stored on the iPhone with the source photo and every variant.
    @ViewBuilder private var savedDesigns: some View {
        if !library.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader("Мои дизайны по фото")
                ForEach(Array(library.enumerated()), id: \.element.id) { index, item in
                    // Рядом с карточкой — видимая кнопка «Удалить» (раньше — только долгим нажатием).
                    HStack(spacing: 6) {
                        Button { open(item) } label: { PhotoDesignRow(record: item) }
                            .buttonStyle(PremiumCardPressStyle())
                            .contextMenu {
                                Button(role: .destructive) { confirmDelete = item } label: { Label("Удалить", systemImage: "trash") }
                            }
                        Button { Haptics.tap(); confirmDelete = item } label: {
                            Image(systemName: "trash").font(.subheadline.weight(.bold)).foregroundStyle(Theme.danger)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.92))
                        .accessibilityLabel("Удалить")
                    }
                    .appearStagger(index: index)
                }
                Text("Касание — открыть дизайн и все его варианты.").font(.footnote).foregroundStyle(Theme.muted)
            }
        }
    }

    private var loadingCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SkeletonBlock(height: 200, radius: 20)
            HStack(spacing: 12) {
                GradientIconTile("wand.and.stars", palette: .violet, size: 38)
                    .symbolEffect(.pulse, isActive: isLoading)
                VStack(alignment: .leading, spacing: 3) {
                    Text("ИИ создаёт дизайн").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text("Обычно 20–60 секунд. Не закрывайте экран — результат сохранится на iPhone.").font(.footnote).foregroundStyle(Theme.muted)
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    private func resultCard(before: UIImage, after: UIImage) -> some View {
        let fixPrice = packLeft > 0 ? "Из пакета".tr : MaketPrice.label(MaketPrice.credits(.photoDesign))
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(String(format: "%@ · как станет".tr, (room ?? .other).title.tr)).font(.title3.weight(.heavy)).foregroundStyle(Theme.ink)
                Text([style?.title.tr, String(format: "вариант %lld из %lld".tr, shown + 1, results.count)].compactMap { $0 }.joined(separator: " · "))
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
            // Шторка «Сейчас / Как станет» с меткой «Сделано ИИ».
            BeforeAfterSlider(before: before, after: after)
                .frame(height: 300)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .onTapGesture(count: 2) { opened = FloorPlanDetailView.PhotoSheetItem(image: after) }
            if resultModels.indices.contains(shown) {
                Label("Сделано: \(resultModels[shown])", systemImage: "cpu").font(.footnote).foregroundStyle(Theme.muted)
            }
            // Варианты, а рядом сразу «Ещё вариант» и «Поправить» — с ценой до запуска.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(results.enumerated()), id: \.offset) { index, image in
                        Image(uiImage: image).resizable().scaledToFill().frame(width: 84, height: 64).clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(index == shown ? Theme.accent : .clear, lineWidth: 2))
                            .overlay(alignment: .topLeading) {
                                Text(verbatim: "\(index + 1)").font(.footnote.weight(.bold)).foregroundStyle(.white)
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(.black.opacity(0.55), in: MaketPlate()).padding(5)
                            }
                            .onTapGesture { Haptics.selection(); withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { shown = index } }
                            .accessibilityLabel(Text(String(format: "вариант %lld из %lld".tr, index + 1, results.count)))
                            .accessibilityAddTraits(.isButton)
                    }
                    variantTile("Ещё вариант", icon: "sparkles", price: variantLabel, color: Theme.assistant) { generate() }
                        .disabled(isLoading || missingChoice != nil)
                    variantTile("Поправить", icon: "pencil", price: fixPrice, color: Theme.inkSecondary) { correctionFocused = true }
                        .disabled(isLoading)
                }
                .padding(.vertical, 2)
            }
            VStack(alignment: .leading, spacing: 8) {
                TextField("Что поправить: сделай стены темнее, убери люстру, добавь растения", text: $correction, axis: .vertical)
                    .focused($correctionFocused)
                    .lineLimit(1...4).padding(12).fieldSurface()
                if correctionFocused || !correction.isEmpty {
                    MaketButton(title: String(format: "Поправить · %@".tr, fixPrice), icon: "wand.and.rays", fill: true) { correct(after) }
                        .disabled(isLoading || correction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            if let style { styleContents(style) }
            // «Что дальше»: смета по этому фото — главная карточка с ценой; ниже — сохранить, в проект, отправить.
            VStack(alignment: .leading, spacing: 10) {
                Text("Что дальше").font(.headline.weight(.bold)).foregroundStyle(Theme.ink)
                NavigationLink { PhotoRoomView(initialPhotos: [before]) } label: {
                    MaketChoiceCardLabel(symbol: "list.bullet.rectangle.portrait", title: "Посчитать смету",
                                         detail: "ИИ оценит размеры комнаты по этому фото и посчитает материалы и работы.",
                                         badge: "Советуем", priceKind: "vision")
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                MaketActionGroup {
                    MaketActionRow(symbol: addedToProject ? "checkmark" : "folder.badge.plus",
                                   title: addedToProject ? "Добавлено в проект" : "Добавить в проект",
                                   detail: "Картинка появится в фото объекта.", separator: true) { addToProject(after) }
                    MaketActionRow(symbol: saved ? "checkmark" : "square.and.arrow.down",
                                   title: saved ? "Сохранено в «Фото»" : "Сохранить в «Фото»",
                                   detail: "В полном качестве, без водяного знака.", separator: true) { saveToPhotos(after) }
                    MaketActionRow(symbol: "paperplane", title: "Отправить",
                                   detail: "Заказчику или мастеру — в мессенджер или почту.") { share(after) }
                }
            }
            Text("Двигайте ползунок: слева — было, справа — стало. Двойное касание — на весь экран. Все варианты сохранены в «Моих дизайнах».").font(.footnote).foregroundStyle(Theme.muted)
        }
        .padding(16)
        .softCard()
    }

    /// Плитка в ряду вариантов: «Ещё вариант · 4 кр.», «Поправить · 4 кр.».
    private func variantTile(_ title: String, icon: String, price: String, color: Color, action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            VStack(spacing: 2) {
                Image(systemName: icon).font(.subheadline.weight(.bold))
                Text(title.tr).font(.footnote.weight(.bold)).lineLimit(1).minimumScaleFactor(0.8)
                Text(price).font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted).lineLimit(1)
            }
            .foregroundStyle(color)
            .frame(width: 96, height: 64)
            .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.hairline, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
        }
        .buttonStyle(PressScaleStyle(scale: 0.96))
    }

    /// «Что в этом дизайне»: палитра и материалы выбранного стиля.
    private func styleContents(_ style: DesignStyle) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Что в этом дизайне").font(.headline.weight(.bold)).foregroundStyle(Theme.ink)
                Spacer()
                Text("цены — в смете по обмеру").font(.footnote).foregroundStyle(Theme.muted)
            }
            VStack(spacing: 0) {
                ForEach(Array(style.materials.enumerated()), id: \.offset) { index, name in
                    HStack(spacing: 12) {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(style.palette.indices.contains(index) ? (Color(hex: style.palette[index]) ?? Theme.panelRaised) : Theme.panelRaised)
                            .frame(width: 34, height: 34)
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.75))
                        Text(name.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        Spacer()
                    }
                    .padding(.vertical, 7)
                    if index < style.materials.count - 1 { Divider().overlay(Theme.hairline).padding(.leading, 46) }
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 4)
            .glassPanel(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.75))
        }
    }

    // MARK: Actions

    private func start(with image: UIImage) {
        photoToken = UUID()
        source = image
        results = []
        resultModels = []
        shown = 0
        record = nil
        error = nil
        saved = false
        addedToProject = false
        quality = nil
        qualityAccepted = false
        checkQuality(image)
    }

    /// Последний выбор человека; стиль из «Галереи идей» важнее запомненного.
    private func restoreChoices() {
        guard !restoredChoices else { return }
        restoredChoices = true
        if let initialStyle {
            style = initialStyle
        } else if style == nil, let saved = DesignStyle.all.first(where: { $0.id == savedStyle }) {
            style = saved
        }
        if room == nil { room = PhotoDesignRoom(rawValue: savedRoom) }
        if let saved = PhotoDesignMode(rawValue: savedMode) { mode = saved }
    }

    /// Локальная проверка (без сети и кредитов); ответ для старого фото не нужен.
    private func checkQuality(_ image: UIImage) {
        checkingQuality = true
        Task {
            let report = await PhotoQuality.assess(image)
            guard source === image else { return }
            withAnimation(.snappy) {
                quality = report
                checkingQuality = false
            }
        }
    }

    /// «Осветлить»: автокоррекция на iPhone, затем новая проверка.
    private func brighten() {
        guard let image = source, !checkingQuality else { return }
        Haptics.tap()
        checkingQuality = true
        Task {
            let lighter = await PhotoQuality.brightened(image)
            guard source === image else { return }
            start(with: lighter)
        }
    }

    /// Opens a saved design: the photo, every variant and the choices it was made with.
    private func open(_ item: PhotoDesignRecord) {
        guard let photo = PhotoDesignLibrary.image("source.jpg", in: item.id) else {
            error = "Файлы этого дизайна не найдены на iPhone."
            return
        }
        photoToken = UUID()
        Haptics.tap()
        withAnimation(.snappy) {
            source = photo
            results = item.versions.compactMap { PhotoDesignLibrary.image($0, in: item.id) }
            resultModels = (item.models ?? []).count == results.count ? (item.models ?? []) : []
            shown = max(0, results.count - 1)
            record = item
            room = PhotoDesignRoom(rawValue: item.room)
            mode = PhotoDesignMode(rawValue: item.mode) ?? .redesign
            style = item.style.flatMap { id in DesignStyle.all.first { $0.id == id } }
            wishes = item.wishes
            error = nil
            saved = false
            addedToProject = false
            // Сохранённый дизайн уже сделан по этому фото — не предупреждаем снова.
            quality = nil
            checkingQuality = false
            qualityAccepted = true
        }
    }

    /// Every new variant goes to the iPhone at once, so nothing is lost when the screen is closed.
    private func persist(_ image: UIImage, model: String) {
        guard let source else { return }
        var item = record ?? PhotoDesignRecord(id: UUID(), date: .now, room: room?.rawValue ?? PhotoDesignRoom.other.rawValue, mode: mode.rawValue, style: style?.id, wishes: wishes, versions: [])
        do {
            if record == nil { try PhotoDesignLibrary.write(source, name: "source.jpg", in: item.id) }
            let name = "v\(item.versions.count + 1).jpg"
            try PhotoDesignLibrary.write(image, name: name, in: item.id)
            try PhotoDesignLibrary.writeThumbnail(image, in: item.id)
            item.versions.append(name)
            item.models = (item.models ?? []) + [model]
            item.date = .now
            item.style = style?.id ?? item.style
            try PhotoDesignLibrary.save(item)
            record = item
            library = PhotoDesignLibrary.all()
        } catch {
            self.error = String(format: "Результат не сохранился на iPhone: %@".tr, error.localizedDescription)
        }
    }

    private func load(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        do {
            guard let data = try await item.loadTransferable(type: Data.self),
                  let image = PhotoQuality.downsample(data) ?? UIImage(data: data) else {
                error = "Не удалось открыть фото."
                return
            }
            pickerItem = nil
            start(with: image)
        } catch { self.error = error.localizedDescription; HelperCenter.shared.failed(error) }
    }

    /// A new variant from the source photo.
    private func generate() {
        guard let source, missingChoice == nil else { return }
        // Фото с замечанием: сначала ответ на предупреждение над кнопкой — кредиты не тратятся впустую.
        if quality?.hasIssues == true && !qualityAccepted {
            qualityNudge += 1
            Haptics.warning()
            return
        }
        run(base: source, mode: mode, style: style, wishes: wishes.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// The shown variant changed only as written.
    private func correct(_ image: UIImage) {
        let text = correction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        correction = ""
        run(base: image, mode: .refine, style: nil, wishes: text)
    }

    private func run(base: UIImage, mode: PhotoDesignMode, style: DesignStyle?, wishes: String) {
        guard !isLoading else { return }
        error = nil
        saved = false
        addedToProject = false
        isLoading = true
        UIApplication.shared.isIdleTimerDisabled = true
        let token = photoToken
        // Ключ задачи: обрыв связи или возврат из фона — повтор с тем же ключом, сервер отдаёт готовый кадр без второй оплаты.
        let samplesMark = materials.map { "\($0.id.uuidString)/\($0.placement?.en ?? "")/\($0.method?.en ?? "")/\($0.note)" }.joined(separator: ";")
        let signature = [token.uuidString, "\(results.count)", "\(shown)", mode.rawValue, room?.rawValue ?? "", style?.id ?? "", wishes,
                         keep.map(\.rawValue).sorted().joined(separator: ","), samplesMark].joined(separator: "|")
        let requestKey: String
        if let pending, pending.signature == signature { requestKey = pending.key }
        else { requestKey = "photodesign:\(token.uuidString.prefix(8)):\(results.count)\(RenderJobKey.nonce())" }
        pending = (signature, requestKey)
        let started = Date()
        Task {
            var english = wishes.isEmpty ? "" : await store.englishPrompt(wishes)
            let kept = PhotoDesignKeep.allCases.filter { keep.contains($0) }.map(\.english)
            if !kept.isEmpty {
                english += (english.isEmpty ? "" : ". ") + "Keep exactly as in the photo: " + kept.joined(separator: ", ")
            }
            let prompt = mode.prompt(room: room ?? .other, style: style, wishesEnglish: english)
            let samples = await materials.preparedForRender(store)
            do {
                let result = try await RenderRetry.run(track: false) {
                    try await store.photorealRender(base, prompt: prompt, references: samples, requestKey: requestKey)
                }
                pending = nil
                let seconds = Date().timeIntervalSince(started)
                PerfLog.record(kind: .photoDesign, seconds: seconds, firstFrame: seconds, engine: result.title, credits: result.chargedCredits, started: started)
                guard token == photoToken else {
                    isLoading = false
                    UIApplication.shared.isIdleTimerDisabled = false
                    return
                }
                withAnimation(.snappy) {
                    results.append(result.image)
                    // «Сделано: Seedream · Готово за 47 с».
                    resultModels.append(result.title + " · " + PerfText.done(seconds))
                    shown = results.count - 1
                }
                persist(result.image, model: result.title)
                store.track("photo_design")
                store.registerMeaningfulAction()
                celebrate = true
            } catch {
                let stopped = error is CancellationError || (error as? RenderStop) == .cancelled
                PerfLog.record(kind: .photoDesign, seconds: Date().timeIntervalSince(started), outcome: stopped ? .stopped : .failed, started: started)
                // Сервер ответил отказом — кадра нет, следующий запуск новый; обрыв связи — ключ остаётся.
                if error is ClaudeError { pending = nil }
                // Текст правки не пропадает вместе с ошибкой.
                if mode == .refine, style == nil, correction.isEmpty, results.contains(where: { $0 === base }) { correction = wishes }
                self.error = error.localizedDescription; HelperCenter.shared.failed(error)
                Haptics.warning()
            }
            isLoading = false
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    private func saveToPhotos(_ image: UIImage) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async { error = "Разрешите приложению сохранять изображения в Фото." }
                return
            }
            PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            } completionHandler: { success, saveError in
                DispatchQueue.main.async {
                    if success { saved = true } else { error = saveError?.localizedDescription ?? "Не удалось сохранить изображение." }
                }
            }
        }
    }

    private func addToProject(_ image: UIImage) {
        do {
            try store.addProjectPhoto(image, caption: "Дизайн по фото".tr + ": \((room ?? .other).title.tr.lowercased())\(style.map { ", \($0.title.tr.lowercased())" } ?? "")")
            addedToProject = true
            Haptics.success()
        } catch { self.error = error.localizedDescription; HelperCenter.shared.failed(error) }
    }

    private func share(_ image: UIImage) {
        guard let data = BrandGraphics.watermarked(image).jpegData(compressionQuality: 0.92) else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Дизайн-\(Brand.name)-\(Int(Date().timeIntervalSince1970)).jpg")
        do {
            try data.write(to: url, options: .atomic)
            shareFile = SharedFile(url: url)
            store.track("photo_design_shared")
        } catch { self.error = error.localizedDescription; HelperCenter.shared.failed(error) }
    }
}

/// A design by photo kept on the iPhone: Application Support/PhotoDesigns/<id>/ — source.jpg, v1.jpg…, thumb.jpg, meta.json.
struct PhotoDesignRecord: Codable, Identifiable, Equatable {
    let id: UUID
    var date: Date
    var room: String
    var mode: String
    var style: String?
    var wishes: String
    var versions: [String]
    /// Which model drew each variant (older records have none).
    var models: [String]? = nil
}

enum PhotoDesignLibrary {
    static var folder: URL {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)) ?? FileManager.default.temporaryDirectory
        let url = base.appendingPathComponent("PhotoDesigns", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func directory(_ id: UUID) -> URL {
        let url = folder.appendingPathComponent(id.uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func all() -> [PhotoDesignRecord] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let folders = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { url -> PhotoDesignRecord? in
            guard let data = try? Data(contentsOf: url.appendingPathComponent("meta.json")) else { return nil }
            return try? decoder.decode(PhotoDesignRecord.self, from: data)
        }
        .filter { !$0.versions.isEmpty }
        .sorted { $0.date > $1.date }
    }

    static func save(_ record: PhotoDesignRecord) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(record).write(to: directory(record.id).appendingPathComponent("meta.json"), options: .atomic)
        if DataLedger.project(of: .photoDesign, key: record.id.uuidString) == nil { DataLedger.record(.photoDesign, key: record.id.uuidString) }
    }

    static func write(_ image: UIImage, name: String, in id: UUID) throws {
        guard let data = image.jpegData(compressionQuality: 0.92) else { throw CocoaError(.fileWriteUnknown) }
        try data.write(to: directory(id).appendingPathComponent(name), options: [.atomic, .completeFileProtection])
    }

    static func writeThumbnail(_ image: UIImage, in id: UUID) throws {
        let side: CGFloat = 360
        let scale = min(1, side / max(image.size.width, image.size.height, 1))
        let size = CGSize(width: max(1, image.size.width * scale), height: max(1, image.size.height * scale))
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        try write(small, name: "thumb.jpg", in: id)
    }

    static func image(_ name: String, in id: UUID) -> UIImage? {
        UIImage(contentsOfFile: folder.appendingPathComponent(id.uuidString, isDirectory: true).appendingPathComponent(name).path)
    }

    /// Удалить дизайн: оплаченные варианты уходят в «Оплаченные» (Профиль → История кредитов).
    static func delete(_ id: UUID) {
        DataDeletion.remove(.photoDesign, key: id.uuidString, title: "Дизайн по фото")
    }
}

struct PhotoDesignRow: View {
    let record: PhotoDesignRecord

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let thumb = PhotoDesignLibrary.image("thumb.jpg", in: record.id) {
                    Image(uiImage: thumb).resizable().scaledToFill()
                } else {
                    Theme.panelRaised
                }
            }
            .frame(width: 88, height: 66).clipped()
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                let room = PhotoDesignRoom(rawValue: record.room) ?? .other
                let style = record.style.flatMap { id in DesignStyle.all.first { $0.id == id } }
                Text(verbatim: "\(room.title.tr)\(style.map { " · \($0.title.tr)" } ?? "")").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text("\(record.date.formatted(date: .abbreviated, time: .shortened)) · вариантов: \(record.versions.count)")
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.faint)
        }
        .padding(10)
        .softCard(radius: 20)
    }
}

// MARK: - Проверка фото перед ИИ (на iPhone: без сети и без кредитов)

/// Тёмное, пересвеченное, смазанное или слишком маленькое фото: ИИ ошибается, а кредиты уходят.
/// Яркость и резкость (дисперсия лапласиана) считаются по серой копии ≤ 512 px, размер — по самому фото.
/// Используют «Дизайн по фото», «Примерка отделки» и «Счёт по фото».
enum PhotoQuality {
    /// Средняя яркость 0…1.
    static let darkBelow = 0.18
    static let brightAbove = 0.92
    /// Дисперсия лапласиана на копии 512 px: у резких снимков — сотни и тысячи, у сильно смазанных — единицы.
    static let blurBelow = 12.0
    /// Короткая сторона, px.
    static let minShortSide: CGFloat = 720
    private static let sampleSide = 512
    private static let ciContext = CIContext(options: [.cacheIntermediates: false])

    struct Report: Equatable {
        var dark = false
        var overexposed = false
        var blurred = false
        var small = false
        /// Средняя яркость 0…1.
        var luminance = 0.5

        var hasIssues: Bool { dark || overexposed || blurred || small }

        /// Что не так — русские ключи каталога, по одному на строку.
        var problems: [String] {
            var list: [String] = []
            if dark { list.append("Фото тёмное — ИИ может ошибиться") }
            if overexposed { list.append("Фото пересвечено — детали потеряются") }
            if blurred { list.append("Фото смазано — держите телефон неподвижно") }
            if small { list.append("Фото слишком маленькое") }
            return list
        }

        /// Сводка по нескольким фото: любое замечание любого фото.
        func merged(with other: Report) -> Report {
            Report(dark: dark || other.dark, overexposed: overexposed || other.overexposed, blurred: blurred || other.blurred,
                   small: small || other.small, luminance: min(luminance, other.luminance))
        }
    }

    /// Фото из галереи сразу в разумном размере (48 Мп целиком в память не берём), с учётом поворота. Не увеличивает.
    static func downsample(_ data: Data, maxPixel: Int = 2560) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        var limit = maxPixel
        if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
           max(width, height) > 0 {
            limit = min(maxPixel, max(width, height))
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: limit
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }

    /// Оценка вне главного потока (доли секунды).
    static func assess(_ image: UIImage) async -> Report {
        let small = min(image.size.width, image.size.height) * image.scale < minShortSide
        guard let cgImage = image.cgImage else { return Report(small: small) }
        let measured = await Task.detached(priority: .userInitiated) { PhotoQuality.measure(cgImage) }.value
        guard let measured else { return Report(small: small) }
        let dark = measured.luminance < darkBelow
        // У тёмного фото мало контраста — «смазано» в этом случае не пишем, главное — свет.
        return Report(dark: dark, overexposed: measured.luminance > brightAbove,
                      blurred: !dark && measured.sharpness < blurBelow, small: small, luminance: measured.luminance)
    }

    /// «Осветлить»: автокоррекция iOS, а если всё ещё темно — плюс экспозиция.
    static func brightened(_ image: UIImage) async -> UIImage {
        guard let cgImage = image.cgImage else { return image }
        let scale = image.scale, orientation = image.imageOrientation
        let output = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            var picture = CIImage(cgImage: cgImage)
            for filter in picture.autoAdjustmentFilters(options: [CIImageAutoAdjustmentOption.redEye: false]) {
                filter.setValue(picture, forKey: kCIInputImageKey)
                if let adjusted = filter.outputImage { picture = adjusted }
            }
            guard var result = PhotoQuality.ciContext.createCGImage(picture, from: picture.extent) else { return nil }
            if let level = PhotoQuality.measure(result)?.luminance, level < 0.3 {
                let exposure = CIFilter.exposureAdjust()
                exposure.inputImage = CIImage(cgImage: result)
                exposure.ev = Float(min(2, max(0.3, log2(0.42 / max(level, 0.02)))))
                if let lighter = exposure.outputImage, let rendered = PhotoQuality.ciContext.createCGImage(lighter, from: lighter.extent) {
                    result = rendered
                }
            }
            return result
        }.value
        guard let output else { return image }
        return UIImage(cgImage: output, scale: scale, orientation: orientation)
    }

    /// Средняя яркость (0…1) и дисперсия лапласиана по серой копии ≤ 512 px.
    static func measure(_ image: CGImage) -> (luminance: Double, sharpness: Double)? {
        let long = max(image.width, image.height)
        guard long > 0 else { return nil }
        let scale = min(1, Double(sampleSide) / Double(long))
        let width = max(3, Int((Double(image.width) * scale).rounded()))
        let height = max(3, Int((Double(image.height) * scale).rounded()))
        var pixels = [UInt8](repeating: 0, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let gray = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            gray.interpolationQuality = .high
            gray.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        var total = 0
        for value in pixels { total += Int(value) }
        let luminance = Double(total) / Double(width * height) / 255
        var sum = 0.0, squares = 0.0
        for y in 1..<(height - 1) {
            let row = y * width
            for x in 1..<(width - 1) {
                let center = Int(pixels[row + x]) * 4
                let laplacian = center - Int(pixels[row + x - 1]) - Int(pixels[row + x + 1])
                    - Int(pixels[row - width + x]) - Int(pixels[row + width + x])
                let value = Double(laplacian)
                sum += value
                squares += value * value
            }
        }
        let count = Double((width - 2) * (height - 2))
        let mean = sum / count
        return (luminance, squares / count - mean * mean)
    }
}

/// Карточка над кнопкой ИИ: что не так с фото и три выхода — переснять, осветлить (тёмное), всё равно продолжить.
/// Ничего не рисует, пока проверка не нашла замечаний.
struct PhotoQualityBanner: View {
    let report: PhotoQuality.Report?
    var checking = false
    /// Растёт, когда нажали ИИ, не ответив на предупреждение, — значок подпрыгивает.
    var nudge = 0
    var onRetake: (() -> Void)? = nil
    var onBrighten: (() -> Void)? = nil
    let onContinue: () -> Void

    var body: some View {
        if checking {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Проверяем фото…").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
            }
            .accessibilityElement(children: .combine)
        } else if let report, report.hasIssues {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.title3).foregroundStyle(Theme.orange)
                        .symbolEffect(.bounce, value: nudge)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(report.problems, id: \.self) { problem in
                            Text(problem.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                HStack(spacing: 8) {
                    if let onRetake { chip("Переснять", icon: "camera.fill", action: onRetake) }
                    if report.dark, let onBrighten { chip("Осветлить", icon: "sun.max.fill", action: onBrighten) }
                    Spacer(minLength: 0)
                }
                Button { Haptics.tap(); onContinue() } label: {
                    Text("Всё равно продолжить").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted).underline()
                }
                .buttonStyle(.plain)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.stroke, lineWidth: 1))
            .transition(.opacity.combined(with: .move(edge: .top)))
        }
    }

    private func chip(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title.tr, systemImage: icon).font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .glassPanel(in: MaketPlate(), chip: true)
        }
        .buttonStyle(.plain)
    }
}

/// Before / after with a draggable divider.
struct BeforeAfterSlider: View {
    let before: UIImage
    let after: UIImage
    /// Картинка «как станет» нарисована ИИ — метка «Сделано ИИ» в углу (правило «Макета»: ИИ‑результат всегда подписан).
    var madeByAI = true
    @State private var split: CGFloat = 0.5

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width, height = geo.size.height
            ZStack(alignment: .leading) {
                Image(uiImage: after).resizable().scaledToFill().frame(width: width, height: height).clipped()
                Image(uiImage: before).resizable().scaledToFill().frame(width: width, height: height).clipped()
                    .mask(alignment: .leading) { Rectangle().frame(width: max(0, width * split)) }
                Rectangle().fill(.white).frame(width: 2, height: height).offset(x: width * split - 1)
                Image(systemName: "arrow.left.and.right").font(.caption.weight(.bold)).foregroundStyle(Theme.paperInk)
                    .frame(width: 34, height: 34).background(.white, in: MaketPlate()).shadow(color: Theme.raisedShadow, radius: 8, y: 3)
                    .offset(x: width * split - 17)
                Text("Сейчас").font(.footnote.weight(.bold)).padding(.horizontal, 9).padding(.vertical, 5)
                    .foregroundStyle(.white).glassSurface(in: MaketPlate(), tone: .dark)
                    .frame(maxHeight: .infinity, alignment: .top).padding(10)
                Text("Как станет").font(.footnote.weight(.bold)).padding(.horizontal, 9).padding(.vertical, 5)
                    .foregroundStyle(.white).glassSurface(in: MaketPlate(), tone: .dark)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(10)
                if madeByAI {
                    MadeByAIBadge()
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).padding(10)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                split = min(1, max(0, value.location.x / max(1, width)))
            })
        }
    }
}

/// Метка «Сделано ИИ» на картинках, которые нарисовал ИИ (дизайн по фото, рендер, примерка, план по фото).
struct MadeByAIBadge: View {
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "sparkles").font(.caption2.weight(.bold))
            Text("Сделано ИИ").font(.footnote.weight(.bold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 9).padding(.vertical, 5)
        .glassSurface(in: MaketPlate(), tone: .dark)
        .accessibilityElement(children: .combine)
    }
}

/// «Оставить как есть» в дизайне по фото: что ИИ не трогает.
enum PhotoDesignKeep: String, CaseIterable, Identifiable {
    case openings, pipes, floor
    var id: String { rawValue }

    /// Русский ключ.
    var title: String {
        switch self {
        case .openings: "Окно и дверь"
        case .pipes: "Трубы и розетки"
        case .floor: "Пол"
        }
    }

    var english: String {
        switch self {
        case .openings: "windows and doors (position, size, frames)"
        case .pipes: "pipes, risers, sockets and switches"
        case .floor: "the floor covering"
        }
    }
}

/// Стиль в ряду «Дизайн по фото»: квадрат 86 pt с картинкой стиля и галочкой, подпись снизу.
struct PhotoDesignStyleTile: View {
    let style: DesignStyle
    let selected: Bool

    var body: some View {
        VStack(spacing: 5) {
            StyleRoomIllustration(palette: style.palette)
                .frame(width: 86, height: 86)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(selected ? Theme.accent : .clear, lineWidth: 2))
                .overlay(alignment: .topTrailing) {
                    if selected {
                        Image(systemName: "checkmark").font(.caption2.weight(.heavy)).foregroundStyle(Theme.onAccent)
                            .frame(width: 22, height: 22).background(Theme.fill, in: MaketPlate()).padding(5)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
            Text(style.title.tr).font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.8)
                .frame(width: 86)
        }
    }
}
