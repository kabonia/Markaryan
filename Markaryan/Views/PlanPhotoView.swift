import SwiftUI
import UniformTypeIdentifiers

// MARK: - «План по фото»: план с бумаги, картинки или из файла
// ИИ находит комнаты, стены, двери и окна → человек проверяет → готовая квартира. Прочитанный план лежит у своего объекта
// (`PlanImageDraft`): вышли — он дождётся. Разбор ответа — `PlanFromImage` в RoomCreators.swift.

struct PlanFromImageView: View {
    /// «Из файла»: сразу выбор файла; файл копии объекта открывается как копия.
    var fromFile = false

    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var drafts = PlanImageDraft.shared
    @ObservedObject private var billing = BillingCenter.shared
    /// Объект, для которого читали план: результат — его.
    @State private var object: UUID?
    @State private var image: UIImage?
    /// Страницы PDF, когда их несколько: сначала выбрать, где план.
    @State private var sheets: [PickedPhoto] = []
    @State private var plans: [FloorPlan] = []
    @State private var shown = 0
    /// Своё название; пусто — «Моя квартира», «Мой дом» — по типу объекта.
    @State private var name = ""
    @State private var failure: SavedFailure?
    @State private var importing = false
    @State private var asked = false
    /// Квартира создана, экран закрывается: второе касание не должно создать её ещё раз.
    @State private var created = false
    @FocusState private var typing: Bool

    private var busy: Bool { object.map { drafts.reading.contains($0) } ?? false }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) { content }
                .padding(.horizontal, 20).padding(.vertical, 16)
                .readableWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .screenBackground()
        .modifier(PinnedBar(shown: hasBar) { bar })
        .pageTitle(fromFile ? "План из файла" : "План по фото")
        .toolbar {
            if !plans.isEmpty { ToolbarItem(placement: .topBarTrailing) { Button("Другой план") { restart() } } }
            ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Готово") { typing = false } }
        }
        .hidesFloatingTabBar()
        .helperScreen("План по фото")
        .onAppear(perform: appear)
        .onDisappear { drafts.watching -= 1 }
        .showsResult(plans.isEmpty ? nil : ResultAddress(.planImage, object: object))
        // Чтение, начатое до выхода с экрана, закончилось — показываем его результат или ошибку.
        .onChange(of: busy) { _, now in if !now { restore() } }
        .fileImporter(isPresented: $importing, allowedContentTypes: Self.types) { result in
            if case .success(let url) = result {
                NikaEyes.shared.saw(url)
                take(url)
            }
        }
    }

    private static let types: [UTType] = [.pdf, .image, UTType(filenameExtension: "smetapro") ?? .data]

    private func appear() {
        drafts.watching += 1
        if object == nil { object = store.activeProjectID ?? AppStore.looseWorkID }
        restore()
        guard fromFile, !asked, plans.isEmpty, image == nil, !busy else { return }
        asked = true
        Task { @MainActor in
            // Лист поверх идущего перехода iOS может не показать.
            try? await Task.sleep(for: .milliseconds(450))
            importing = true
        }
    }

    // MARK: Состояния

    @ViewBuilder private var content: some View {
        if !plans.isEmpty {
            check
        } else if busy {
            AIWaitCard(.planPhoto, stage: "Находим комнаты и размеры")
            picture
        } else if !sheets.isEmpty {
            choose
        } else if image != nil {
            if let failure { FailureNote(failure) }
            VStack(alignment: .leading, spacing: 12) {
                picture
                if failure?.needsNewPhotos == true {
                    SourcePicker(camera: "Снять ещё раз", gallery: "Другая картинка", files: true, pages: 12, pick: add)
                } else {
                    SourcePicker(camera: "Снять", files: true, pages: 12, more: "Другая картинка", pick: add)
                }
            }
            .padding(16).softCard()
        } else {
            if let failure { FailureNote(failure) }
            start
        }
    }

    private var start: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                MaketShelfClipIcon(name: "planfoto", size: 84, playing: true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Снимите план сверху и ровно").font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text("От застройщика, БТИ или от руки — главное, чтобы были видны размеры или площади комнат.").font(.body).foregroundStyle(Theme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            if fromFile {
                PrimaryButton(title: "Выбрать файл", icon: "doc") { importing = true }
                Text("Подойдёт картинка, PDF или файл копии объекта.").font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            } else {
                SourcePicker(camera: "Снять план", files: true, pages: 12, pick: add)
            }
        }
        .padding(16).softCard()
    }

    @ViewBuilder private var picture: some View {
        if let image {
            Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: .infinity).frame(maxHeight: 320)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
                .accessibilityLabel(Text("Картинка плана"))
        }
    }

    private var choose: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Выберите страницу").font(.title3.weight(.semibold)).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
            Text("На которой план квартиры.").font(.subheadline).foregroundStyle(Theme.muted)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 10)], spacing: 10) {
                ForEach(Array(sheets.enumerated()), id: \.element.id) { index, page in
                    Button { Haptics.tap(); withAnimation(.snappy) { image = page.image; sheets = []; failure = nil } } label: {
                        Image(uiImage: page.image).resizable().scaledToFit().frame(maxWidth: .infinity).frame(height: 180).background(Theme.paper)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.stroke, lineWidth: 1))
                            .overlay(alignment: .bottomLeading) { MaketTag("\(index + 1)", kind: .photo).padding(6) }
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.97))
                    .accessibilityLabel(Text(verbatim: String(format: "Страница %lld".tr, index + 1)))
                }
            }
        }
        .padding(16).softCard()
    }

    // MARK: Проверить

    @ViewBuilder private var check: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: plans.indices.contains(shown) ? plans[shown].name.tr : "").font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
                Spacer(minLength: 4)
                Text(verbatim: sum).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
            }
            if plans.indices.contains(shown) { FloorPlanCanvas(plan: plans[shown]).frame(height: 280).clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)) }
        }
        .padding(16).softCard()
        VStack(alignment: .leading, spacing: 0) {
            Text("Проверьте комнаты").font(.title3.weight(.semibold)).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader).padding(.bottom, 6)
            ForEach(Array(plans.enumerated()), id: \.element.id) { index, plan in row(plan, index) }
        }
        .padding(16).softCard()
        VStack(alignment: .leading, spacing: 8) {
            // У одной комнаты название уже есть — с плана.
            if plans.count > 1 {
                Text("Название").font(.subheadline).foregroundStyle(Theme.muted)
                TextField(store.objectKind.ownTitle.tr, text: $name).focused($typing).submitLabel(.done).font(.headline)
                    .padding(.horizontal, 12).frame(minHeight: 48).fieldSurface(12)
                    .accessibilityLabel(Text("Название"))
            }
            Text("Площадь не совпала с планом? Стены можно поправить потом — на вкладке «Размеры» комнаты.").font(.subheadline).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16).softCard()
        if image != nil {
            VStack(alignment: .leading, spacing: 10) {
                Text("Сверьте с картинкой").font(.cardTitle).foregroundStyle(Theme.ink)
                picture
            }
            .padding(16).softCard()
        }
    }

    private var sum: String { String(format: "Всего %@".tr, Units.area(plans.reduce(0) { $0 + $1.netFloorArea })) }

    /// Касание строки показывает комнату на чертеже.
    private func row(_ plan: FloorPlan, _ index: Int) -> some View {
        Button { Haptics.selection(); withAnimation(.snappy) { shown = index } } label: {
            HStack(spacing: 12) {
                MaketCheckMark(on: shown == index)
                Text(plan.name.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Text(verbatim: details(plan)).font(.subheadline).foregroundStyle(Theme.muted).monospacedDigit().multilineTextAlignment(.trailing)
            }
            .padding(.vertical, 8).frame(minHeight: 52).contentShape(Rectangle())
            .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(shown == index ? .isSelected : [])
    }

    private func details(_ plan: FloorPlan) -> String {
        let windows = plan.segments.filter { $0.kind == .window }.count, doors = plan.segments.filter { $0.kind == .door || $0.kind == .opening }.count
        return Units.area(plan.netFloorArea) + "\n" + String(format: "Окон: %lld, дверей: %lld".tr, windows, doors)
    }

    // MARK: Низ

    private var hasBar: Bool { !plans.isEmpty || (image != nil && !busy && sheets.isEmpty) }

    @ViewBuilder private var bar: some View {
        if !plans.isEmpty {
            PrimaryButton(title: plans.count > 1 ? store.objectKind.createTitle : "Создать комнату", icon: "checkmark") { create() }
        } else {
            AIGateBox(.planPhoto, verb: failure == nil ? "Прочитать план" : "Попробовать ещё раз", secondary: failure?.needsNewPhotos == true) { _ in await read() }
        }
    }

    // MARK: Дела

    private func add(_ picked: [PickedPhoto]) {
        failure = nil
        withAnimation(.snappy) {
            if picked.count > 1 { sheets = picked; image = nil } else { image = picked.first?.image; sheets = [] }
        }
    }

    private func take(_ url: URL) {
        if url.pathExtension.lowercased() == "smetapro" {
            Task { await store.restoreBackupFile(url) }
            return
        }
        Task {
            let pages = await Task.detached(priority: .userInitiated) { HouseBuildBox(value: PickedPhoto.pages(url, limit: 12)) }.value
            if pages.value.isEmpty {
                failure = SavedFailure("Файл не открылся: нужна картинка или PDF без пароля.")
            } else { add(pages.value) }
        }
    }

    private func restore() {
        guard let object, plans.isEmpty, !busy else { return }
        if let lost = drafts.failures[object] { failure = lost; drafts.failures[object] = nil }
        guard let draft = PlanImageDraft.load(object) else { return }
        let apartment = draft.reading.apartment.flatMap { $0.isEmpty ? nil : $0 } ?? name
        let made = PlanFromImage.plans(draft.reading, apartment: apartment)
        guard !made.isEmpty else { return }
        name = apartment
        if let saved = draft.image { image = saved }
        failure = nil
        shown = 0
        withAnimation(.snappy) { plans = made }
    }

    /// Прочитанный план оплачен: убираем его с «Отменить».
    private func restart() {
        guard let object else { return }
        let files = PlanImageDraft.trash(object)
        drafts.dropKey(object)
        withAnimation(.snappy) { plans = []; image = nil; sheets = [] }
        failure = nil
        UndoCenter.shared.deleted("Прочитанный план убран".tr, files: [files]) { restore() }
    }

    private func read() async {
        guard let image, let object, !busy else { return }
        guard let engine = store.claudeClient else { failure = .noServer; return }
        failure = nil
        drafts.begin(object)
        let launch = AILaunch(.planPhoto, price: billing.price(.planPhoto), key: drafts.key(object))
        do {
            let answer = try await launch.run {
                try await engine.structuredAnswer(system: PlanFromImage.system,
                                                  turns: [ClaudeTurn(role: .user, text: "Прочитай этот план: все помещения с размерами, двери и окна.", image: image)],
                                                  toolName: "floor_plan", toolDescription: "Помещения плана в метрах: контуры, двери, окна",
                                                  schema: PlanFromImage.schema, maxTokens: 8000)
            }
            let reading = try JSONDecoder().decode(PlanReading.self, from: answer.data)
            if let apartment = reading.apartment, !apartment.isEmpty { name = apartment }
            let made = PlanFromImage.plans(reading, apartment: name)
            guard !made.isEmpty else { throw ClaudeError.unread("", refunded: false) }
            // Оплаченный ответ — сразу на диск: выход с экрана, звонок или закрытие приложения его не теряют.
            PlanImageDraft.save(answer: answer.data, image: image, object: object)
            drafts.dropKey(object)
            shown = 0
            withAnimation(.snappy) { plans = made }
            drafts.end(object)
            Haptics.success()
        } catch {
            // Ответ был, но комнат в нём нет: следующая попытка — уже новый запрос.
            if SavedFailure.unread(error) != nil { drafts.dropKey(object) }
            let lost = SavedFailure(error, reading: .plan)
            failure = lost
            drafts.end(object, failure: lost)
            // Экран открыт — ошибка уже на нём; ушли — скажет общее сообщение.
            let told = lost.told(error)
            if drafts.watching > 0 { HelperCenter.shared.noted(told, action: "План по фото") } else { HelperCenter.shared.failed(told, action: "План по фото") }
        }
    }

    private func create() {
        guard !created else { return }
        created = true
        typing = false
        let clean = name.trimmingCharacters(in: .whitespaces), apartment = clean.isEmpty ? store.objectKind.ownTitle.tr : clean
        // На плане одна комната — она сама по себе: не «квартира» из одной комнаты.
        let alone = plans.count == 1
        let rooms = plans.map { plan -> FloorPlan in
            var plan = plan
            plan.apartmentID = alone ? nil : plan.apartmentID
            plan.apartmentName = alone ? nil : apartment
            return plan.measured(.photo)
        }
        store.floorPlans.append(contentsOf: rooms)
        if let object { PlanImageDraft.clear(object) }
        store.track("plan_from_image")
        Haptics.success()
        if let id = rooms.first?.apartmentID { store.apartmentToOpen = id } else if let room = rooms.first { store.planToOpen = room.id }
        dismiss()
    }
}
