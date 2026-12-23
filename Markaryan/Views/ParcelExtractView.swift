import PhotosUI
import SwiftUI
import UIKit
import VisionKit

// MARK: - «Взять из выписки»: PDF с Госуслуг или фото бумаги
//
// PDF с текстом читаем на iPhone — сразу и бесплатно. Скан и фото читает ИИ: цена на кнопке, чтение живёт дольше экрана
// (ParcelReading). Прочитанное сперва показываем: чертёж и поля, где всё можно поправить, — и только потом пишем в участок.

struct ParcelExtractView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var reading = ParcelReading.shared
    @ObservedObject private var billing = BillingCenter.shared
    @ObservedObject private var network = AppNetwork.shared
    @ObservedObject private var features = AIFeatures.shared
    let object: UUID
    let done: (ParcelExtract) -> Void

    /// Лист, который человек выбрал: ИИ читает до четырёх отмеченных.
    private struct Page: Identifiable {
        let id = UUID()
        let image: UIImage
        var on: Bool
    }

    @State private var pages: [Page] = []
    @State private var picked: [PhotosPickerItem] = []
    @State private var importing = false
    @State private var scanning = false
    @State private var cameraOff = false
    @State private var working = false
    /// Уже переведено.
    @State private var problem: String?
    @State private var form = ParcelFactsForm(CadastralParcel())
    @State private var formFor: ParcelExtract?
    @State private var asksLeave = false
    @State private var topUp = false

    private let words = ParcelWords.app
    /// Столько листов показываем из файла: площадь и таблица углов бывают не в начале.
    private static let shownPages = 12

    private var state: ParcelReading.State? { reading.states[object] }
    private var chosen: [UIImage] { pages.filter(\.on).map(\.image) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                content
            }
            .padding(.horizontal, 16).padding(.bottom, 24)
            .readableWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .screenBackground()
        .maketPinned { bar }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf, .image]) { result in
            if case .success(let url) = result { Task { await open(url) } }
        }
        .fullScreenCover(isPresented: $scanning) {
            ContractScanner { data in
                scanning = false
                add(data.compactMap { UIImage(data: $0) })
            }
            .ignoresSafeArea()
        }
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            picked = []
            Task { await load(items) }
        }
        .onAppear { reading.watch(object, true); follow(state) }
        .onDisappear { reading.watch(object, false) }
        .onChange(of: state) { _, now in follow(now) }
        .confirmationDialog("Забыть прочитанное?", isPresented: $asksLeave, titleVisibility: .visible) {
            Button("Забыть", role: .destructive) { reading.finish(object); formFor = nil; dismiss() }
            Button("Оставить", role: .cancel) {}
        } message: {
            Text("Границы и данные из этой выписки в участок не попадут.")
        }
        .sheet(isPresented: $topUp) { PlaceWindow(.credits) }
        .task { if billing.me == nil { await billing.refreshBalance() } }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(isFound ? "Проверьте выписку" : "Из выписки").screenTitleStyle().accessibilityAddTraits(.isHeader)
                Text(isFound ? "Сверьте с бумагой: поправить можно любое поле." : "Площадь, вид использования и углы участка.").captionStyle()
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            CircleGlassButton("xmark", label: "Закрыть") { dismiss() }
        }
        .padding(.top, 18)
    }

    private var isFound: Bool { if case .ready = state { return true } else { return false } }
    private var isReading: Bool { if case .reading = state { return true } else { return false } }

    @ViewBuilder private var content: some View {
        switch state {
        case .ready(let found):
            result(found)
        case .reading(let since):
            AIWaitCard(.parcel, startedAt: since, onHide: { dismiss() })
        case .failed(let failure):
            trouble(failure.text)
            source
        case nil:
            if let problem { trouble(problem) }
            source
        }
    }

    private func trouble(_ text: String) -> some View {
        Label { Text(verbatim: text).foregroundStyle(Theme.ink) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.danger) }
            .font(.subheadline.weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
            .padding(14).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    // MARK: Откуда взять

    @ViewBuilder private var source: some View {
        if working {
            HStack(spacing: 12) {
                ProgressView()
                Text("Открываем…").captionStyle()
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
        }
        if cameraOff {
            VStack(alignment: .leading, spacing: 10) {
                Text("Камера выключена для приложения. Включите её в «Настройках» или возьмите фото из галереи.").captionStyle()
                MaketButton(title: "Открыть настройки", icon: nil, primary: false, fill: true) { MaketCamera.openSettings() }
            }
            .padding(14).softCard()
        }
        if !pages.isEmpty { chosenPages }
        if !pages.isEmpty { SectionHeader("Другие листы") }
        MaketActionGroup {
            MaketActionRow(symbol: "doc.text", title: "Файл PDF", detail: "с Госуслуг — прочитаем сразу", value: "бесплатно", separator: true, clip: "docs") { importing = true }
            if VNDocumentCameraViewController.isSupported {
                MaketActionRow(symbol: "camera", title: "Снять бумагу", detail: "лист с площадью и таблицу координат", separator: true) { scan() }
            }
            PhotosPicker(selection: $picked, maxSelectionCount: ParcelReading.maxPages, selectionBehavior: .ordered, matching: .images) {
                MaketActionRowLabel(symbol: "photo.on.rectangle", title: "Фото из галереи", detail: "до четырёх листов")
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
        }
        .disabled(working)
        if pages.isEmpty {
            Text("Выписку бесплатно заказывают на Госуслугах: «Выписка из ЕГРН об объекте недвижимости». Она приходит файлом PDF. Фамилию владельца не читаем и не храним.")
                .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var chosenPages: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: words.text("Листы для чтения: %@ из %@", String(chosen.count), String(pages.count))).font(.cardTitle).foregroundStyle(Theme.ink)
            Text("Отметьте лист с площадью и листы с таблицей координат — до четырёх.").captionStyle().fixedSize(horizontal: false, vertical: true)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(pages.indices, id: \.self) { pageButton($0) }
            }
        }
        .padding(14).softCard()
    }

    private func pageButton(_ index: Int) -> some View {
        let page = pages[index]
        return Button { toggle(index) } label: {
            Color.clear.aspectRatio(0.72, contentMode: .fit)
                .overlay { Image(uiImage: page.image).resizable().scaledToFill() }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(page.on ? Theme.fill : Theme.stroke, lineWidth: page.on ? 3 : 1) }
                .overlay(alignment: .topTrailing) { MaketCheckMark(on: page.on).padding(6) }
                .opacity(page.on ? 1 : 0.6)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .accessibilityLabel(Text("Лист \(index + 1)"))
        .accessibilityAddTraits(page.on ? .isSelected : [])
    }

    private func toggle(_ index: Int) {
        guard pages.indices.contains(index) else { return }
        if !pages[index].on, chosen.count >= ParcelReading.maxPages { Haptics.warning(); return }
        Haptics.selection()
        withAnimation(.snappy) { pages[index].on.toggle() }
    }

    // MARK: Проверка прочитанного

    @ViewBuilder private func result(_ found: ParcelExtract) -> some View {
        if let plan = found.plan {
            VStack(alignment: .leading, spacing: 10) {
                ParcelPicture(plan: plan, options: .init(line: 14, corners: plan.corners.count <= 14), margin: 40).frame(height: 240)
                line(words.text("Участок %@", words.area(plan.area)) + " · " + words.found(found), ok: true)
                if let areas = words.areas(plan, document: form.areaValue) { line(areas.text, ok: areas.ok) }
                if let trouble = ParcelShape.trouble(plan.corners) { line(words.trouble(trouble), ok: false) }
                if found.otherParts > 0 { line("У участка несколько частей — взяли самую большую.".tr, ok: false) }
                if found.outlineIsMissing { Text("Координаты местные: форма и размеры точные, а на карту участок поставите сами — следующим шагом.").captionStyle() }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(14).softCard()
        } else {
            line(words.found(found) + ". " + "Границы отметите на карте или впишете сторонами.".tr, ok: false).padding(14).softCard()
        }
        ParcelFactsFields(form: $form)
        Button { asksLeave = true } label: { SecondaryActionLabel(title: "Не то — забыть", icon: "trash") }
            .buttonStyle(PressScaleStyle(scale: 0.98))
    }

    private func line(_ text: String, ok: Bool) -> some View {
        Label { Text(verbatim: text).foregroundStyle(Theme.ink) } icon: {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(ok ? Theme.success : Theme.warning)
        }
        .font(.subheadline.weight(.semibold))
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Низ

    private var gate: AIGate { billing.gate(.parcel, online: network.online) }
    private var canRead: Bool { AIServerConfig.baseURL != nil && features.isEnabled("vision") }

    /// Обрыв по дороге: повтор тем же запуском, второй раз не списывается.
    private var canResume: Bool {
        guard case .failed(let failure) = state else { return false }
        return !failure.needsNewPhotos && pages.isEmpty
    }

    private var needsTopUp: Bool { if case .failed(let failure) = state { return failure.needsTopUp } else { return false } }

    @ViewBuilder private var bar: some View {
        if case .ready(let found) = state {
            PrimaryButton(title: "Записать в участок", icon: "checkmark") { save(found) }.disabled(form.areaIsWrong)
        } else if isReading {
            PrimaryButton(title: "Спрятать этот экран", icon: "arrow.down") { dismiss() }
        } else if canResume {
            // Не хватило кредитов: сначала «Пополнить», листы и ключ уже ждут.
            if case .topUp = gate.action, needsTopUp {
                PrimaryButton(title: "Пополнить", icon: "plus") { topUp = true }
            } else {
                PrimaryButton(title: "Повторить", icon: "arrow.clockwise") { reading.run(object) }.disabled(!network.online)
            }
            if !network.online { MaketDisabledReason("Нет интернета — повторите, когда связь вернётся") }
        } else if pages.isEmpty {
            PrimaryButton(title: "Выбрать файл PDF", icon: "doc.text") { importing = true }.disabled(working)
        } else if !canRead {
            MaketDisabledReason("Чтение фото сейчас не работает. Впишите данные сами или возьмите PDF с Госуслуг.")
        } else {
            readButton
        }
    }

    @ViewBuilder private var readButton: some View {
        let gate = gate
        if let note = gate.note { Text(verbatim: note).font(.subheadline).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, alignment: .leading) }
        PrimaryButton(title: gate.button("Прочитать"), icon: icon(gate)) { press(gate) }
            .disabled(!gate.enabled || chosen.isEmpty || reading.starting)
        if chosen.isEmpty { MaketDisabledReason("Отметьте хотя бы один лист") }
    }

    private func icon(_ gate: AIGate) -> String {
        switch gate.action {
        case .topUp: return "plus"
        case .retry: return "arrow.clockwise"
        case .run, .wait: return "text.viewfinder"
        }
    }

    // MARK: Действия

    private func press(_ gate: AIGate) {
        switch gate.action {
        case .topUp: topUp = true
        case .retry: Task { await billing.refreshBalance() }
        case .wait: break
        case .run:
            let images = chosen
            Task { await reading.start(images, object: object, price: gate.price) }
        }
    }

    /// Прочитали — поля заполнены один раз: правки человека перерисовка не стирает.
    private func follow(_ state: ParcelReading.State?) {
        guard case .ready(let found) = state, formFor != found else { return }
        formFor = found
        form = ParcelFactsForm(found)
        pages = []
    }

    private func save(_ found: ParcelExtract) {
        var checked = found
        func value(_ text: String) -> String? { let text = ParcelFactsForm.clean(text); return text.isEmpty ? nil : text }
        checked.category = value(form.category)
        checked.use = value(form.use)
        checked.area = form.areaValue
        checked.number = value(form.number)
        checked.address = value(form.address)
        // Углы перекрестились — такой контур не чертёж: данные берём, границы — нет.
        if let plan = checked.plan, ParcelShape.trouble(plan.corners) != nil { checked.points = []; checked.system = nil }
        done(checked)
        reading.finish(object)
        Haptics.success()
        dismiss()
    }

    private func scan() {
        cameraOff = MaketCamera.blocked
        if cameraOff { Haptics.warning() } else { scanning = true }
    }

    private func open(_ url: URL) async {
        working = true
        problem = nil
        let limit = Self.shownPages
        let answer = await Task.detached(priority: .userInitiated) { () -> (ParcelExtract?, [UIImage]) in
            if let found = ParcelReading.text(of: url) { return (found, []) }
            return (nil, PageImages.read(url, limit: limit))
        }.value
        working = false
        if let found = answer.0 {
            Haptics.success()
            reading.take(found, object: object)
        } else if answer.1.isEmpty {
            Haptics.warning()
            problem = "Файл не открылся. Проверьте, что он без пароля, или снимите листы камерой.".tr
        } else {
            add(answer.1)
        }
    }

    private func load(_ items: [PhotosPickerItem]) async {
        working = true
        problem = nil
        var images: [UIImage] = []
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) { images.append(image) }
        }
        working = false
        if images.count < items.count {
            problem = "Не все фото открылись. Подождите, пока они загрузятся из iCloud, и выберите ещё раз.".tr
            Haptics.warning()
        }
        add(images)
    }

    private func add(_ images: [UIImage]) {
        guard !images.isEmpty else { return }
        // Выбрали новые листы — прошлая неудача больше не к месту.
        if case .failed = state { reading.finish(object) }
        withAnimation(.snappy) {
            for image in images.prefix(Self.shownPages - pages.count) { pages.append(Page(image: image, on: chosen.count < ParcelReading.maxPages)) }
        }
    }
}
