import PDFKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

// MARK: - «Проверить чужой договор»
// Сняли бумагу мастера — опасные пункты красные, рядом готовая замена. Читает сам iPhone, договор никуда не уходит: в нём паспорта.
// Что искать — Core/ContractCheck.swift.

@MainActor final class ContractCheckCenter: ObservableObject {
    static let shared = ContractCheckCenter()
    enum State: Equatable { case empty, reading, done(ContractCheck), failed(String) }
    /// Помним до закрытия приложения: вернулись с другого экрана — разбор на месте. На диск не пишем.
    @Published var state = State.empty

    func read(images: [Data]) {
        guard !images.isEmpty else { return }
        run { images.flatMap { data in autoreleasepool { UIImage(data: data).map(NikaReading.lines) ?? [] } } }
    }

    func read(pdf url: URL) {
        let secured = url.startAccessingSecurityScopedResource()
        let data = try? Data(contentsOf: url)
        if secured { url.stopAccessingSecurityScopedResource() }
        guard let data else { state = .failed("Файл не открылся. Выберите другой."); return }
        run {
            guard let file = PDFDocument(data: data) else { return [] }
            var lines: [String] = []
            for index in 0..<min(file.pageCount, 30) {
                autoreleasepool {
                    guard let page = file.page(at: index) else { return }
                    let text = (page.string ?? "").components(separatedBy: .newlines)
                    // Скан без текста внутри — читаем как фото.
                    if text.joined().count > 40 { lines += text } else { lines += NikaReading.lines(page.thumbnail(of: CGSize(width: 1700, height: 2400), for: .mediaBox)) }
                }
            }
            return lines
        }
    }

    private func run(_ work: @escaping @Sendable () -> [String]) {
        state = .reading
        Task {
            let check = await Task.detached(priority: .userInitiated) { ContractCheck(work()) }.value
            if check.isContract {
                state = .done(check)
                Haptics.success()
            } else {
                state = .failed(check.clauses.count < 5 ? "Текст не прочитался. Снимите лист целиком, при хорошем свете и без теней." : "Это не похоже на договор с мастером. Проверяем договоры на русском языке.")
                Haptics.warning()
            }
        }
    }
}

struct ContractCheckView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var center = ContractCheckCenter.shared
    @State private var camera = false
    @State private var library = false
    @State private var files = false
    @State private var picked: [PhotosPickerItem] = []
    @State private var whole = false
    /// «Составить свой договор»; nil — кнопки нет.
    var compose: (() -> Void)? = nil

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                switch center.state {
                case .empty: start
                case .reading:
                    MaketEmptyState(clip: "docs", title: "Читаем договор", text: "Прямо на iPhone: договор никуда не отправляем.")
                    ProgressView().frame(maxWidth: .infinity)
                case .failed(let reason):
                    MaketEmptyState(symbol: "doc.questionmark", title: "Не получилось", text: reason)
                    sources
                case .done(let check): result(check)
                }
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 28)
            .readableWidth()
        }
        .maketHeader {
            MaketTopBar(title: "Проверить договор".tr, subtitle: "", back: { dismiss() }) {
                switch center.state {
                case .done, .failed: Button { center.state = .empty } label: { Label("Проверить другой", systemImage: "arrow.clockwise") }
                default: EmptyView()
                }
            }
        }
        .screenBackground()
        .maketPinned { footer }
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Проверить договор")
        .fullScreenCover(isPresented: $camera) { ContractScanner { pages in camera = false; center.read(images: pages) }.ignoresSafeArea() }
        .photosPicker(isPresented: $library, selection: $picked, maxSelectionCount: 12, matching: .images)
        .fileImporter(isPresented: $files, allowedContentTypes: [.pdf]) { answer in if case .success(let url) = answer { center.read(pdf: url) } }
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            picked = []
            center.state = .reading
            Task {
                var pages: [Data] = []
                for item in items { if let data = try? await item.loadTransferable(type: Data.self), let page = await ContractScan.page(data) { pages.append(page) } }
                if pages.isEmpty { center.state = .failed("Фото не открылись. Выберите другие.") } else { center.read(images: pages) }
            }
        }
    }

    private var start: some View {
        VStack(alignment: .leading, spacing: 14) {
            MaketEmptyState(clip: "docs", title: "Снимите договор мастера", text: "Опасные пункты станут красными, а рядом появится безопасная замена. Бесплатно, прямо на iPhone.")
            sources
        }
    }

    private var sources: some View {
        MaketActionGroup {
            MaketActionRow(symbol: "photo", title: "Из галереи", detail: "фото всех страниц", separator: true) { library = true }
            MaketActionRow(symbol: "doc", title: "Файл PDF", detail: "если договор прислали файлом") { files = true }
        }
    }

    @ViewBuilder private var footer: some View {
        switch center.state {
        case .done(let check):
            if !check.findings.isEmpty {
                // Договор русский — и правки к нему по‑русски, на каком бы языке ни было приложение.
                PrimaryButton(title: "Отправить правки мастеру", icon: "paperplane") { ContactActions.share([check.letter { $0 }]) }
            } else if let compose { PrimaryButton(title: "Составить свой договор", icon: "signature", action: compose) }
        case .reading: EmptyView()
        default:
            PrimaryButton(title: "Снять договор", icon: "doc.viewfinder") { if ContractCheckView.canScan { camera = true } else { library = true } }
        }
    }

    private static var canScan: Bool { CameraAccess.ready }

    // MARK: Итог

    @ViewBuilder private func result(_ check: ContractCheck) -> some View {
        let danger = check.dangers.count, rest = check.findings.filter { !$0.risk.isDanger }
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: head(danger)).maketFont(34, .semibold, relativeTo: .largeTitle).tracking(-1).foregroundStyle(danger > 0 ? Theme.danger : Theme.ink).accessibilityAddTraits(.isHeader)
            Text("Это подсказка по словам договора, а не ответ юриста. Большой договор покажите ещё и ему.").captionStyle()
        }
        .fixedSize(horizontal: false, vertical: true)
        ForEach(check.dangers) { card($0, check) }
        if !rest.isEmpty {
            SectionHeader("Лучше добавить")
            ForEach(rest) { card($0, check) }
        }
        if let compose, !check.findings.isEmpty { MaketActionGroup { MaketActionRow(symbol: "signature", title: "Составить свой договор", detail: "все эти пункты уже безопасные", action: compose) } }
        DisclosureGroup(isExpanded: $whole) {
            VStack(alignment: .leading, spacing: 12) { ForEach(check.clauses.indices, id: \.self) { clause(check, $0) } }.padding(.top, 10)
        } label: { Text("Весь договор").font(.cardTitle).foregroundStyle(Theme.ink).frame(minHeight: 44) }
            .tint(Theme.accent).padding(.horizontal, 16).padding(.vertical, 6).softCard()
    }

    private func head(_ count: Int) -> String {
        guard count > 0 else { return "Опасных мест не нашли".tr }
        return AppLanguage.isRussian ? String(format: AmountWords.plural(count, "%lld опасное место", "%lld опасных места", "%lld опасных мест"), count) : String(format: "%lld опасных мест".tr, count)
    }

    private func card(_ finding: ContractCheck.Finding, _ check: ContractCheck) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(finding.risk.title.tr).font(.title3.weight(.semibold)).foregroundStyle(finding.risk.isDanger ? Theme.danger : Theme.ink)
                Spacer(minLength: 0)
                if finding.risk == .advance { Text(verbatim: finding.value).font(.title3.weight(.bold)).monospacedDigit().foregroundStyle(Theme.danger) }
            }
            Text(finding.risk.why.tr).font(.subheadline).foregroundStyle(Theme.inkSecondary)
            if let index = finding.clause, check.clauses.indices.contains(index) {
                Text(verbatim: check.clauses[index].crewShort(260)).font(.footnote).foregroundStyle(Theme.danger).strikethrough(finding.risk.isDanger, color: Theme.danger)
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Theme.dangerTint, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Напишите так").font(.footnote.weight(.semibold)).foregroundStyle(Theme.success)
                Text(finding.risk.fix.tr).font(.subheadline.weight(.medium)).foregroundStyle(Theme.ink).textSelection(.enabled)
                if !AppLanguage.isRussian { Text(verbatim: finding.risk.fix).font(.footnote).foregroundStyle(Theme.inkSecondary).textSelection(.enabled) }
                MaketLink("Скопировать", chevron: false) { ContactActions.copy(finding.risk.fix); UndoCenter.shared.saved("Текст скопирован") }
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Theme.successTint, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(16).softCard()
    }

    private func clause(_ check: ContractCheck, _ index: Int) -> some View {
        let bad = check.risks(of: index).contains { $0.risk.isDanger }
        return Text(verbatim: check.clauses[index]).font(.subheadline).foregroundStyle(bad ? Theme.danger : Theme.inkSecondary).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Срок по договору подошёл

/// На странице подписанного договора: сколько готово, сколько набежало и два решения — продлить или удержать.
struct ContractTermCard: View {
    let contract: WorkContract
    @EnvironmentObject private var store: AppStore
    /// Новый срок, о котором осталось сказать мастеру.
    @State private var moved: Date?

    var body: some View {
        if let held = contract.held, held > 0 {
            VStack(alignment: .leading, spacing: 10) {
                Text(verbatim: String(format: "Удержано за опоздание: %@".tr, CalculationEngine.money(held))).font(.headline).foregroundStyle(Theme.ink)
                Text(verbatim: store.penaltyNote(contract)).captionStyle()
                tell(String(format: "Здравствуйте! Срок по договору № %1$lld вышел, работа не готова. По договору удерживаем за опоздание %2$@ из ближайшего платежа. Напишите, когда закончите.".tr, contract.number, CalculationEngine.money(held)))
                MaketLink("Не удерживать", chevron: false) { forgive() }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(16).softCard()
        } else if let moved, moved == contract.deadline {
            VStack(alignment: .leading, spacing: 10) {
                Text("Скажите мастеру новый срок").font(.headline).foregroundStyle(Theme.ink)
                tell(String(format: "Здравствуйте! Срок по договору № %1$lld продлеваем до %2$@. Подтвердите, пожалуйста, что успеете.".tr, contract.number, WorksWaiting.day(moved)))
                MaketLink("Готово", chevron: false) { self.moved = nil }
            }
            .padding(16).softCard()
        } else if contract.held == nil, let watch = contract.watch(store.objectWorks) {
            open(watch)
        }
    }

    private func open(_ watch: WorkContract.Watch) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: head(watch)).font(.title3.weight(.semibold)).foregroundStyle(watch.isOver ? Theme.danger : Theme.ink)
                if watch.penalty > 0 {
                    Text(verbatim: String(format: "Неустойка на сегодня: %@".tr, CalculationEngine.money(watch.penalty)) + (watch.capped ? ". " + "Это предел по договору.".tr : "")).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.inkSecondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            if let share = watch.progress {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: String(format: "Готово %lld %%".tr, Int((share * 100).rounded()))).font(.subheadline).foregroundStyle(Theme.muted)
                    MaketRuler(progress: share)
                }
            }
            MaketButtonRow {
                MaketButton(title: "Продлить на 3 дня", icon: "calendar.badge.plus", primary: watch.penalty == 0) { extend() }
                if watch.penalty > 0 { MaketButton(title: String(format: "Удержать %@".tr, CalculationEngine.money(watch.penalty)), icon: "minus.circle") { hold(watch.penalty) } }
            }
            MaketLink("Работа уже готова", chevron: false) { done() }
        }
        .padding(16).softCard()
    }

    private func head(_ watch: WorkContract.Watch) -> String {
        if watch.left > 0 { return String(format: "До срока по договору: %@".tr, ScheduleWords.days(watch.left)) }
        return watch.left == 0 ? "Сегодня срок по договору".tr : String(format: "Срок вышел: %@".tr, ScheduleWords.days(-watch.left))
    }

    private func extend() {
        guard let undo = store.extendContract(contract.id, by: 3), let day = store.objectWorks.contract(contract.id)?.deadline else { return }
        Haptics.success()
        moved = day
        UndoCenter.shared.offer(String(format: "Новый срок: %@".tr, WorksWaiting.day(day)), undo: undo)
    }

    private func hold(_ sum: Double) {
        guard let undo = store.holdPenalty(contract.id, amount: sum) else { return }
        Haptics.success()
        UndoCenter.shared.offer(String(format: "Удержано за опоздание: %@".tr, CalculationEngine.money(sum)), undo: undo)
    }

    private func forgive() {
        guard let undo = store.forgivePenalty(contract.id) else { return }
        Haptics.success()
        UndoCenter.shared.offer("Неустойку не удерживаем", undo: undo)
    }

    /// Готово, хотя в графике не отмечено: работы этого мастера закрываем, а нет их — просто больше не напоминаем.
    private func done() {
        let before = store.objectWorks, own = Set(contract.scheduled(in: before).map(\.id))
        store.updateWorks { book in
            for index in book.schedule.indices where own.contains(book.schedule[index].id) { (book.schedule[index].status, book.schedule[index].progress) = (.done, 1) }
            if own.isEmpty, let index = book.contracts.firstIndex(where: { $0.id == contract.id }) { book.contracts[index].held = 0 }
        }
        Haptics.success()
        UndoCenter.shared.offer("Работа готова".tr) { store.updateWorks { $0.schedule = before.schedule; $0.contracts = before.contracts } }
    }

    private func tell(_ text: String) -> some View {
        let member = contract.masterID.flatMap { id in store.projectTeam.first { $0.id == id } }
        return Group {
            if member?.phone?.isEmpty == false || member?.telegram?.isEmpty == false {
                WriteMenu(name: contract.master.name, phone: member?.phone, telegram: member?.telegram, text: text) { MaketButtonFace(title: "Написать мастеру", icon: "paperplane", kind: .second) }
            } else { MaketButton(title: "Написать мастеру", icon: "paperplane", primary: false, fill: true) { ContactActions.share([text]) } }
        }
    }
}
