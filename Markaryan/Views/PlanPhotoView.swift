import SwiftUI
import UniformTypeIdentifiers

// MARK: - «План по фото»: план с бумаги, картинки или из файла
// ИИ находит комнаты, стены, двери и окна → линии рисунка загораются на снимке и встают в 3D → непонятную цифру спрашиваем одним
// касанием → готовая квартира. Листов несколько — это этажи одного дома, они сами встают друг на друга. Прочитанное лежит у своего
// объекта (`PlanImageDraft`): вышли — оно дождётся. Разбор ответа — Core/PlanReading.swift, картинка — PlanPhotoAlive.swift.

struct PlanFromImageView: View {
    /// «Из файла»: сразу выбор файла; файл копии объекта открывается как копия.
    var fromFile = false

    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var drafts = PlanImageDraft.shared
    @ObservedObject private var billing = BillingCenter.shared
    /// Объект, для которого читали план: результат — его.
    @State private var object: UUID?
    /// Снимки, которые ещё не прочитали; отмеченные уйдут к ИИ.
    @State private var pages: [PickedPhoto] = []
    @State private var chosen: Set<UUID> = []
    /// Прочитанные листы и комнаты всего дома по ним.
    @State private var sheets: [PlanImageDraft.Sheet] = []
    @State private var plans: [FloorPlan] = []
    @State private var selected: UUID?
    @State private var level = 0
    /// Своё название; пусто — «Моя квартира», «Мой дом» — по типу объекта.
    @State private var name = ""
    @State private var failure: SavedFailure?
    @State private var importing = false
    @State private var asked = false
    /// Квартира создана, экран закрывается: второе касание не должно создать её ещё раз.
    @State private var created = false
    /// Вписать свою длину вместо вариантов ИИ.
    @State private var typingLength: Doubt?
    @FocusState private var typing: Bool

    private struct Doubt: Identifiable, Equatable {
        let sheet: Int
        let question: PlanReading.Question
        var id: String { "\(sheet)-\(question.index)-\(question.options.first ?? 0)" }
    }

    private var busy: Bool { object.map { drafts.reading.contains($0) } ?? false }
    private var levels: [Int] { Array(Set(plans.map { $0.level ?? 0 })).sorted() }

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
            if !busy, !plans.isEmpty || !pages.isEmpty { ToolbarItem(placement: .topBarTrailing) { Button("Другой план") { restart() } } }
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
        .sheet(item: $typingLength) { doubt in
            MaketNumberSheet(title: "Какая тут длина?".tr, hint: "как написано на плане", initial: doubt.question.options.first ?? 0) { answer(doubt, $0) }
        }
    }

    private static let types: [UTType] = [.pdf, .image, UTType(filenameExtension: "smetapro") ?? .data]

    private func appear() {
        drafts.watching += 1
        if object == nil { object = store.activeProjectID ?? AppStore.looseWorkID }
        restore()
        guard fromFile, !asked, plans.isEmpty, pages.isEmpty, !busy else { return }
        asked = true
        Task { @MainActor in
            // Лист поверх идущего перехода iOS может не показать.
            try? await Task.sleep(for: .milliseconds(450))
            importing = true
        }
    }

    // MARK: Состояния

    @ViewBuilder private var content: some View {
        if busy {
            AIWaitCard(.planPhoto, stage: stage, picture: pages.first?.image)
        } else if !plans.isEmpty {
            check
        } else if !pages.isEmpty {
            if let failure { FailureNote(failure) }
            choose
        } else {
            if let failure { FailureNote(failure) }
            start
        }
    }

    private var stage: String {
        guard let object, let now = drafts.progress[object], now.of > 1 else { return "Находим комнаты и размеры" }
        return String(format: "Готово листов: %lld из %lld".tr, now.done, now.of)
    }

    private var start: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                MaketShelfClipIcon(name: "planfoto", size: 84, playing: true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Снимите план сверху и ровно").font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text("Подойдёт рисунок от руки. У дома снимите все листы — этажи сложатся сами.").font(.body).foregroundStyle(Theme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            if fromFile {
                PrimaryButton(title: "Выбрать файл", icon: "doc") { importing = true }
                Text("Подойдёт картинка, PDF или файл копии объекта.").font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            } else {
                SourcePicker(camera: "Снять план", limit: PlanSheets.most, files: true, pages: 12, pick: add)
            }
        }
        .padding(16).softCard()
    }

    // MARK: Листы до чтения

    private var choose: some View {
        VStack(alignment: .leading, spacing: 12) {
            if pages.count > 1 {
                Text("Какие листы прочитать?").font(.title3.weight(.semibold)).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                Text("Отметьте планы этажей. Остальное не прочитаем и денег не возьмём.").font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 10)], spacing: 10) {
                    ForEach(Array(pages.enumerated()), id: \.element.id) { index, page in thumb(page, index) }
                }
            } else if let page = pages.first {
                Image(uiImage: page.image).resizable().scaledToFit().frame(maxWidth: .infinity).frame(maxHeight: 340)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
                    .accessibilityLabel(Text("Картинка плана"))
            }
            if failure?.needsNewPhotos == true {
                SourcePicker(camera: "Снять ещё раз", gallery: "Другая картинка", files: true, pages: 12) { picked in
                    pages.forEach(drop)
                    add(picked)
                }
            } else {
                SourcePicker(camera: "Снять", limit: PlanSheets.most, files: true, pages: 12, more: "Ещё лист: другой этаж", pick: add)
            }
        }
        .photoQuality(pages.filter { chosen.contains($0.id) }.map(\.image), paper: true) { bad, fresh in
            pages.filter { page in bad.contains { $0 === page.image } }.forEach(drop)
            add(fresh)
        }
        .padding(16).softCard()
    }

    private func thumb(_ page: PickedPhoto, _ index: Int) -> some View {
        let on = chosen.contains(page.id)
        return Button {
            Haptics.selection()
            withAnimation(.snappy) { if on { chosen.remove(page.id) } else if chosen.count < PlanSheets.most { chosen.insert(page.id) } }
        } label: {
            Image(uiImage: page.image).resizable().scaledToFit().frame(maxWidth: .infinity).frame(height: 180).background(Theme.paper)
                .opacity(on ? 1 : 0.55)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(on ? Theme.fill : Theme.stroke, lineWidth: on ? 3 : 1))
                .overlay(alignment: .topTrailing) { MaketCheckMark(on: on).padding(6) }
                .overlay(alignment: .bottomLeading) { MaketTag("\(index + 1)", kind: .photo).padding(6) }
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .accessibilityLabel(Text(verbatim: String(format: "Лист %lld".tr, index + 1)))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: Проверить

    @ViewBuilder private var check: some View {
        PlanAliveCard(sheet: shownSheet, plans: plans, level: level, selected: $selected)
        if levels.count > 1 {
            MaketSegments(selection: $level, items: levels.map { ($0, MaketLayout.floorTitle($0), nil) }, fill: true)
        }
        if let doubt = doubts.first { question(doubt) }
        if !pages.isEmpty { unread } else if let failure { FailureNote(failure) }
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Проверьте комнаты").font(.title3.weight(.semibold)).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                Text(verbatim: sum).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
            }
            .padding(.bottom, 6)
            ForEach(plans.filter { ($0.level ?? 0) == level || levels.count < 2 }) { plan in row(plan) }
            let unsure = sheets.flatMap(\.reading.unsure).map(\.tr)
            if !unsure.isEmpty {
                Label(String(format: "Проверьте площадь: %@. На плане она другая.".tr, unsure.joined(separator: ", ")), systemImage: "exclamationmark.triangle")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
            }
            Text("Площадь не совпала с планом? Стены поправите в «Размерах» комнаты.").font(.subheadline).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 8)
        }
        .padding(16).softCard()
        if sheets.count > 1 { floors }
        VStack(alignment: .leading, spacing: 10) {
            // У одной комнаты название уже есть — с плана.
            if plans.count > 1 {
                Text("Название").font(.subheadline).foregroundStyle(Theme.muted)
                TextField(store.objectKind.ownTitle.tr, text: $name).focused($typing).submitLabel(.done).font(.headline)
                    .padding(.horizontal, 12).frame(minHeight: 48).fieldSurface(12)
                    .accessibilityLabel(Text("Название"))
            }
            if pages.isEmpty, sheets.count < PlanSheets.most {
                SourcePicker(camera: "Снять", limit: PlanSheets.most - sheets.count, files: true, pages: 12, more: "Ещё лист: другой этаж", pick: add)
            }
        }
        .padding(16).softCard()
    }

    /// Лист открытого этажа: на нём и загораются линии.
    private var shownSheet: PlanImageDraft.Sheet? {
        let order = PlanSheets.levels(sheets.map(\.reading.floor))
        return zip(sheets, order).first { $0.1 == level }?.0 ?? sheets.first
    }

    private var sum: String { String(format: "Всего %@".tr, Units.area(plans.reduce(0) { $0 + $1.netFloorArea })) }

    /// Касание строки показывает комнату на макете.
    private func row(_ plan: FloorPlan) -> some View {
        let on = selected == plan.id
        return Button { Haptics.selection(); withAnimation(.snappy) { selected = on ? nil : plan.id } } label: {
            HStack(spacing: 12) {
                MaketCheckMark(on: on)
                Text(plan.name.tr).font(.body.weight(.semibold)).foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Text(verbatim: details(plan)).font(.subheadline).foregroundStyle(Theme.muted).monospacedDigit().multilineTextAlignment(.trailing)
            }
            .padding(.vertical, 8).frame(minHeight: 52).contentShape(Rectangle())
            .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func details(_ plan: FloorPlan) -> String {
        let windows = plan.segments.filter { $0.kind == .window }.count, doors = plan.segments.filter { $0.kind == .door || $0.kind == .opening }.count
        return Units.area(plan.netFloorArea) + "\n" + String(format: "Окон: %lld, дверей: %lld".tr, windows, doors)
    }

    // MARK: Непонятная цифра

    private var doubts: [Doubt] { sheets.flatMap { sheet in sheet.reading.questions.map { Doubt(sheet: sheet.index, question: $0) } } }

    private func question(_ doubt: Doubt) -> some View {
        let left = doubts.count, image = sheets.first { $0.index == doubt.sheet }?.image
        return VStack(alignment: .leading, spacing: 12) {
            if left > 1 { Text(verbatim: String(format: "Непонятных цифр: %lld".tr, left)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accentDeep) }
            if let image, let box = doubt.question.box { PlanDoubtPicture(image: image, box: box).id(doubt.id) }
            Text("Какая тут длина?").font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
            Text(verbatim: String(format: "Комната «%@». Остальные размеры прочитали.".tr, doubt.question.room.tr)).font(.subheadline).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            MaketButtonRow {
                ForEach(doubt.question.options, id: \.self) { value in
                    MaketButton(title: Units.length(value), primary: false, fill: true) { _ = answer(doubt, value) }
                }
                MaketButton(title: "Другая", primary: false, fill: true) { typingLength = doubt }
            }
        }
        .padding(16).softCard()
    }

    /// Ответ двигает стены и соседние комнаты; лист запоминает его. false — с такой длиной комнаты не сходятся.
    private func answer(_ doubt: Doubt, _ length: Double) -> Bool {
        guard let object, let at = sheets.firstIndex(where: { $0.index == doubt.sheet }), let next = sheets[at].reading.answered(doubt.question.index, length: length) else {
            Haptics.warning()
            return false
        }
        PlanImageDraft.update(next, index: doubt.sheet, object: object)
        withAnimation(.snappy) {
            sheets[at].reading = next
            build()
        }
        Haptics.success()
        return true
    }

    // MARK: Этажи

    private var floors: some View {
        let order = PlanSheets.levels(sheets.map(\.reading.floor))
        return VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: String(format: "Этажей: %lld. Сложились сами — проверьте порядок.".tr, levels.count)).font(.headline).foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true).padding(.bottom, 6)
            ForEach(Array(zip(sheets, order)), id: \.0.id) { sheet, floor in
                HStack(spacing: 12) {
                    if let image = sheet.image {
                        Image(uiImage: image).resizable().scaledToFill().frame(width: 56, height: 56).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous)).accessibilityHidden(true)
                    }
                    Text(verbatim: String(format: "Комнат: %lld".tr, sheet.reading.rooms.count)).font(.subheadline).foregroundStyle(Theme.muted)
                    Spacer(minLength: 8)
                    Menu {
                        ForEach(0..<max(levels.count + 1, sheets.count), id: \.self) { value in
                            Button { move(sheet, to: value) } label: {
                                if value == floor { Label(MaketLayout.floorTitle(value), systemImage: "checkmark") } else { Text(verbatim: MaketLayout.floorTitle(value)) }
                            }
                        }
                        Divider()
                        Button(role: .destructive) { drop(sheet) } label: { Label("Убрать лист", systemImage: "trash") }
                    } label: { MaketButtonFace(title: MaketLayout.floorTitle(floor), icon: "chevron.up.chevron.down", kind: .second).fixedSize() }
                }
                .frame(minHeight: 68)
                .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
            }
        }
        .padding(16).softCard()
    }

    private func move(_ sheet: PlanImageDraft.Sheet, to floor: Int) {
        guard let object else { return }
        // Этажи остальных листов — как они стоят сейчас: угаданное становится названным.
        let order = PlanSheets.levels(sheets.map(\.reading.floor))
        withAnimation(.snappy) {
            for index in sheets.indices {
                sheets[index].reading.floor = (sheets[index].index == sheet.index ? floor : order[index]) + 1
                PlanImageDraft.update(sheets[index].reading, index: sheets[index].index, object: object)
            }
            build()
        }
        Haptics.success()
    }

    private func drop(_ sheet: PlanImageDraft.Sheet) {
        guard let object else { return }
        let files = PlanImageDraft.remove(index: sheet.index, object: object)
        withAnimation(.snappy) { sheets.removeAll { $0.index == sheet.index }; build() }
        UndoCenter.shared.deleted("Лист убран".tr, files: [files]) { reload() }
    }

    // MARK: Низ

    private var hasBar: Bool { !busy && (!plans.isEmpty || !pages.isEmpty) }

    @ViewBuilder private var bar: some View {
        if !plans.isEmpty {
            PrimaryButton(title: levels.count > 1 ? "Собрать дом" : (plans.count > 1 ? store.objectKind.createTitle : "Создать комнату"), icon: "checkmark") { create() }
        } else {
            gate(secondary: failure?.needsNewPhotos == true)
        }
    }

    /// Цена — за все отмеченные листы сразу.
    private func gate(secondary: Bool) -> some View {
        let count = chosen.count
        let verb = count > 1 ? String(format: "Прочитать листы: %lld".tr, count) : (failure == nil ? "Прочитать план" : "Попробовать ещё раз")
        return AIGateBox(.planPhoto, items: max(1, count), verb: verb, blocked: count == 0 ? "Отметьте хотя бы один лист" : nil, secondary: secondary) { launch in await read(wish: launch.wish) }
    }

    /// Часть листов прочиталась, часть — ещё нет: остаются здесь же, со своей ценой.
    private var unread: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let failure { FailureNote(failure) }
            Text(verbatim: String(format: "Ещё не прочитано листов: %lld".tr, pages.count)).font(.headline).foregroundStyle(Theme.ink)
            PageStrip(images: pages.map(\.image)) { index in
                withAnimation(.snappy) {
                    drop(pages[index])
                    if pages.isEmpty { failure = nil }
                }
            }
            gate(secondary: true)
        }
        .padding(16).softCard()
    }

    // MARK: Дела

    private func drop(_ page: PickedPhoto) {
        if let object { PlanImageDraft.forget(page.id, object: object) }
        chosen.remove(page.id)
        pages.removeAll { $0.id == page.id }
    }

    private func add(_ picked: [PickedPhoto]) {
        failure = nil
        withAnimation(.snappy) {
            // Длинный PDF — это весь проект: какие страницы — этажи, отмечает человек. Снимки листов отмечены сразу.
            let all = picked.count <= PlanSheets.most
            pages += picked
            if all { for page in picked where chosen.count + sheets.count < PlanSheets.most { chosen.insert(page.id) } }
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
        guard let object, !busy else { return }
        if let lost = drafts.failures[object] { failure = lost; drafts.failures[object] = nil }
        if pages.isEmpty {
            pages = PlanImageDraft.waiting(object)
            chosen = Set(pages.map(\.id))
        }
        reload()
    }

    /// Листы — с диска, комнаты — по ним.
    private func reload() {
        guard let object else { return }
        let found = PlanImageDraft.load(object)
        guard found.map(\.index) != sheets.map(\.index) || plans.isEmpty else { return }
        if name.isEmpty { name = found.compactMap(\.reading.apartment).first { !$0.isEmpty } ?? "" }
        withAnimation(.snappy) {
            sheets = found
            build()
        }
    }

    private func build() {
        let order = PlanSheets.levels(sheets.map(\.reading.floor))
        plans = PlanSheets.house(zip(sheets, order).map { (reading: $0.reading, level: $1) }, name: name)
        if !levels.contains(level) { level = levels.first ?? 0 }
        selected = nil
    }

    /// Прочитанный план оплачен: убираем его с «Отменить».
    private func restart() {
        guard let object else { return }
        let files = PlanImageDraft.trash(object), before = (pages, chosen), note = plans.isEmpty ? "Лист убран" : "Прочитанный план убран"
        withAnimation(.snappy) { plans = []; sheets = []; pages = []; chosen = [] }
        failure = nil
        UndoCenter.shared.deleted(note.tr, files: [files]) {
            (pages, chosen) = before
            restore()
        }
    }

    private struct Job {
        let page: PickedPhoto
        let launch: AILaunch
    }

    /// Один лист: ответ — сразу на диск, выход с экрана, звонок или закрытие приложения его не теряют.
    private static func read(_ job: Job, _ engine: any AIEngine, _ object: UUID) async -> (UUID, Error?) {
        do {
            let answer = try await job.launch.run {
                try await engine.structuredAnswer(system: PlanFromImage.system,
                                                  turns: [ClaudeTurn(role: .user, text: "Прочитай этот план: все помещения с размерами, двери и окна.", image: job.page.image)],
                                                  toolName: "floor_plan", toolDescription: "Помещения плана в метрах: контуры, двери, окна",
                                                  schema: PlanFromImage.schema, maxTokens: 8000)
            }
            let reading = try JSONDecoder().decode(PlanReading.self, from: answer.data)
            guard !PlanFromImage.plans(reading, apartment: "").isEmpty else { throw ClaudeError.unread("", refunded: false) }
            PlanImageDraft.save(answer: answer.data, image: job.page.image, object: object, key: job.launch.key)
            return (job.page.id, nil)
        } catch { return (job.page.id, error) }
    }

    /// Каждый лист — свой запрос со своей ценой и ключом: не прочитался один — остальные не пропали и второй раз не оплачиваются.
    private func read(wish: String) async {
        let wanted = pages.filter { chosen.contains($0.id) }
        guard !wanted.isEmpty, let object, !busy else { return }
        guard let engine = store.claudeClient else { failure = .noServer; return }
        failure = nil
        drafts.begin(object, sheets: wanted.count)
        let price = billing.price(.planPhoto)
        let jobs = await PlanImageDraft.keep(wanted, object: object).map { page, image in
            Job(page: PickedPhoto(id: page.id, image: image), launch: AILaunch(.planPhoto, price: price, key: page.key, wish: wish))
        }
        var lost: (failure: SavedFailure, error: Error)?
        await withTaskGroup(of: (UUID, Error?).self) { group in
            var waiting = jobs[...]
            // По три сразу: дом из пяти листов читается не пять минут, а две.
            for job in waiting.prefix(3) { group.addTask { await Self.read(job, engine, object) } }
            waiting = waiting.dropFirst(3)
            for await (id, error) in group {
                drafts.step(object)
                if let error {
                    // Ответ был, но комнат в нём нет: следующая попытка — уже новый запрос.
                    if SavedFailure.unread(error) != nil { PlanImageDraft.renew(id, object: object) }
                    lost = (SavedFailure(error, reading: .plan), error)
                } else {
                    pages.removeAll { $0.id == id }
                    chosen.remove(id)
                }
                if let job = waiting.popFirst() { group.addTask { await Self.read(job, engine, object) } }
            }
        }
        if let lost {
            failure = lost.failure
            drafts.end(object, failure: lost.failure)
            // Экран открыт — ошибка уже на нём; ушли — скажет общее сообщение.
            let told = lost.failure.told(lost.error)
            if drafts.watching > 0 { HelperCenter.shared.noted(told, action: "План по фото") } else { HelperCenter.shared.failed(told, action: "План по фото") }
        } else {
            drafts.end(object)
            Haptics.success()
        }
        reload()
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
        store.track(levels.count > 1 ? "plan_from_images_house" : "plan_from_image")
        Haptics.success()
        if let id = rooms.first?.apartmentID { store.apartmentToOpen = id } else if let room = rooms.first { store.planToOpen = room.id }
        dismiss()
    }
}
