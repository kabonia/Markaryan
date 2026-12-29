import PDFKit
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import VisionKit

// MARK: - Готовый договор: прочитать, поправить, отправить, напечатать, приложить подписанный
//
// Текст на экране и на бумаге — один ContractDocument. Подписанный договор не правят: под ним уже стоят подписи.

struct ContractPage: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject var editor: ContractEditor
    /// Раздел «Платежи»; nil — открыть его отсюда нечем.
    let openPayments: (() -> Void)?
    let edit: (WorkContract.Step, ContractAnchor?) -> Void
    let close: () -> Void

    private enum Busy { case sending, printing, opening }
    @State private var busy: Busy?
    @State private var problem: String?
    @State private var viewer: ContractFile?
    @State private var signing = false
    @State private var asksRemove = false
    @State private var asksUnsign = false
    @State private var success = false
    @State private var showPapers = false
    @State private var copied: Copied?

    private struct Copied: Identifiable, Hashable { let id: UUID }

    private var contract: WorkContract { editor.contract }
    private var signedURL: URL? { store.contractFiles.signedURL(contract) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ContractHero(contract: contract)
                ContractTermCard(contract: contract)
                notices
                plain
                actions
                payments
                ContractPaper(document: editor.document, edit: contract.isSigned ? nil : edit)
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 28)
            .readableWidth()
        }
        .maketHeader {
            MaketTopBar(title: contract.title, subtitle: contract.master.name, back: close) { menu }
        }
        .contractBar { primary }
        .overlay { MaketSuccess(isPresented: $success) }
        .navigationDestination(item: $viewer) { file in
            ContractPDFPage(file: file) {
                editor.commit { $0.markSent() }
                Haptics.success()
            }
        }
        .navigationDestination(item: $copied) { item in WorkContractView(.contract(item.id), openPayments: openPayments) }
        .sheet(isPresented: $signing) { ContractSigningSheet(editor: editor) { success = true } }
        .sheet(isPresented: $showPapers) { ContractPapersSheet(editor: editor) }
        .confirmationDialog("Удалить подписанный договор?", isPresented: $asksRemove, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) { remove() }
            Button("Оставить", role: .cancel) {}
        } message: { Text("С ним уйдёт и приложенная бумага с подписями. Платежи останутся.") }
        .confirmationDialog("Снять отметку «Подписан»?", isPresented: $asksUnsign, titleVisibility: .visible) {
            Button("Снять отметку", role: .destructive) { unsign() }
            Button("Оставить", role: .cancel) {}
        } message: { Text("Договор снова можно будет править. Приложенная бумага с подписями удалится.") }
    }

    /// Суть договора пятью ответами — до самого документа.
    @ViewBuilder private var plain: some View {
        let lines = contract.plain(.app)
        if lines.count > 1 {
            PaperCard {
                Text("Договор простыми словами").maketFont(20, .bold, relativeTo: .title3).tracking(-0.4).padding(.bottom, 10).accessibilityAddTraits(.isHeader)
                ForEach(lines) { line in
                    PaperLine()
                    VStack(alignment: .leading, spacing: 2) {
                        Text(line.question.tr).font(.subheadline.weight(.bold))
                        Text(verbatim: line.answer).font(.subheadline).foregroundStyle(PaperTone.muted)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 10)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    // MARK: Меню

    @ViewBuilder private var menu: some View {
        if contract.isSigned {
            Button { asksUnsign = true } label: { Label("Снять отметку «Подписан»", systemImage: "arrow.uturn.backward") }
        } else {
            Button { edit(.master, nil) } label: { Label("Изменить", systemImage: "pencil") }
            if contract.state == .draft {
                Button { editor.commit { $0.markSent() } } label: { Label("Уже отдал мастеру", systemImage: "paperplane") }
            }
        }
        Button { copy() } label: { Label("Сделать копию", systemImage: "plus.square.on.square") }
        Button(role: .destructive) { if contract.isSigned { asksRemove = true } else { remove() } } label: { Label("Удалить договор", systemImage: "trash") }
    }

    // MARK: Что важно сейчас

    @ViewBuilder private var notices: some View {
        if let problem {
            ContractNotice(symbol: "exclamationmark.triangle", text: problem, kind: .danger, button: "Понятно") { self.problem = nil }
        }
        if !contract.isSigned {
            let missing = contract.missing(money: CalculationEngine.money), gaps = gapWords
            if let missing {
                ContractNotice(symbol: "exclamationmark.triangle", text: missing.text, kind: .danger, button: "Заполнить") { edit(missing.step, nil) }
            } else if contract.needsResending {
                ContractNotice(symbol: "paperplane", text: "Вы поправили договор. У мастера прежний — отправьте ему новый.".tr, kind: .attention)
            } else if !gaps.isEmpty {
                ContractNotice(symbol: "pencil.line", text: String(format: "Останутся пустые строки: %@. Их можно вписать и от руки.".tr, gaps), kind: .quiet, button: "Вписать") {
                    edit(.master, .owner)
                }
            }
            ContractNotice(symbol: "exclamationmark.bubble", text: WorkContract.warning.tr, kind: .attention)
        } else if contract.signedCopy != nil, signedURL == nil {
            ContractNotice(symbol: "iphone", text: "Подписанная бумага — на том iPhone, где её приложили.".tr, kind: .quiet)
        }
    }

    /// Чего нет в шапке и подписях документа.
    private var gapWords: String {
        contract.gaps(masterPhone: editor.masterPhone).map { gap in
            switch gap {
            case .ownerName: return "ваше имя"
            case .ownerPhone: return "ваш телефон"
            case .masterPhone: return "телефон мастера"
            case .address: return "адрес"
            }
        }.map(\.tr).joined(separator: ", ")
    }

    // MARK: Действия

    private var actions: some View {
        let ready = contract.missing(money: CalculationEngine.money) == nil
        let reason = ready ? nil : "Сначала заполните договор до конца"
        return MaketActionGroup {
            if contract.isSigned {
                if signedURL != nil {
                    MaketActionRow(symbol: "checkmark.seal", title: "Подписанный договор", detail: copyWords, separator: true) { openSigned() }
                } else if contract.signedCopy == nil {
                    MaketActionRow(symbol: "doc.viewfinder", title: "Приложить подписанный", detail: "снять камерой, взять фото или PDF", separator: true) { signing = true }
                }
            }
            MaketActionRow(symbol: "doc.text", title: "Посмотреть на бумаге", detail: "PDF, как увидит мастер", value: busy == .opening ? "готовим…".tr : nil, separator: true) { openPaper() }
            MaketActionRow(symbol: "printer", title: "Напечатать", detail: "два экземпляра — вам и мастеру", value: busy == .printing ? "готовим…".tr : nil,
                           disabledReason: reason, separator: contract.state != .draft || ready) { printPaper() }
            if contract.isSigned {
                MaketActionRow(symbol: "paperplane", title: "Отправить мастеру", detail: signedURL == nil ? "PDF договора" : "PDF с подписями") { send() }
            } else {
                if contract.state == .sent {
                    MaketActionRow(symbol: "paperplane", title: "Отправить ещё раз", detail: contract.sentAt.map { String(format: "отправлен %@".tr, WorksWaiting.day($0)) }, separator: true) { send() }
                } else if ready {
                    MaketActionRow(symbol: "signature", title: "Подписали на бумаге", detail: "приложите фото или PDF", separator: true) { signing = true }
                }
                MaketActionRow(symbol: "person.text.rectangle", title: "Паспортные данные",
                               detail: editor.papers.owner.isEmpty && editor.papers.master.isEmpty ? "по желанию: хранятся только на этом iPhone" : "вписаны, хранятся только на этом iPhone") { showPapers = true }
            }
        }
        .disabled(busy != nil)
    }

    private var copyWords: String {
        guard let copy = contract.signedCopy else { return "" }
        let day = WorksWaiting.day(contract.signedAt ?? copy.addedAt), signed = String(format: "подписан %@".tr, day)
        return [ContractWords.pages(copy.pages), signed].joined(separator: " · ")
    }

    /// Одна главная кнопка — следующий шаг договора.
    @ViewBuilder private var primary: some View {
        let missing = contract.missing(money: CalculationEngine.money)
        switch contract.state {
        case .draft:
            PrimaryButton(title: busy == .sending ? "Готовим файл…" : "Отправить мастеру", icon: "paperplane") { send() }.disabled(missing != nil || busy != nil)
            if let missing { MaketDisabledReason(missing.text).frame(maxWidth: .infinity, alignment: .leading) }
        case .sent:
            PrimaryButton(title: "Подписали — приложить копию", icon: "signature") { signing = true }
        case .signed:
            if ContractPayments.match(contract, current: store.contractPayRows) == .none {
                PrimaryButton(title: "Поставить платежи из договора", icon: "banknote") { post() }
            } else if let openPayments {
                PrimaryButton(title: "Открыть платежи", icon: "banknote", action: openPayments)
            } else {
                Button { send() } label: { SecondaryActionLabel(title: "Отправить мастеру", icon: "paperplane") }.buttonStyle(PressScaleStyle(scale: 0.98))
            }
        }
    }

    // MARK: Платежи

    @ViewBuilder private var payments: some View {
        if contract.missing(money: CalculationEngine.money) == nil {
            switch ContractPayments.match(contract, current: store.contractPayRows) {
            case .none:
                if !contract.isSigned {
                    MaketActionGroup {
                        MaketActionRow(symbol: "banknote", title: "Поставить платежи из договора", detail: postWords) { post() }
                    }
                }
            case .same:
                if let openPayments, !contract.isSigned {
                    MaketActionGroup { MaketActionRow(symbol: "banknote", title: "Платежи по договору", detail: "уже стоят в разделе «Платежи»", action: openPayments) }
                } else {
                    ContractNotice(symbol: "checkmark.circle", text: "Платежи договора стоят в разделе «Платежи».".tr)
                }
            case .differs:
                VStack(alignment: .leading, spacing: 12) {
                    Text("В «Платежах» другие суммы или даты").font(.cardTitle).foregroundStyle(Theme.ink)
                    Text("Договор и раздел «Платежи» разошлись. Что верно?").captionStyle()
                    Button { post() } label: { SecondaryActionLabel(title: "Как в договоре", icon: "signature") }.buttonStyle(PressScaleStyle(scale: 0.98))
                    if !contract.isSigned {
                        Button { takePayments() } label: { SecondaryActionLabel(title: "Как в «Платежах»", icon: "banknote") }.buttonStyle(PressScaleStyle(scale: 0.98))
                    }
                }
                .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
            }
        }
    }

    private var postWords: String {
        [ContractWords.payments(contract.payments.count), "встанут в раздел «Платежи»".tr].joined(separator: " · ")
    }

    private func post() {
        editor.keep()
        guard let undo = store.postPayments(of: contract.id) else { return }
        editor.follow()
        success = true
        UndoCenter.shared.offer("Платежи поставлены".tr) { [weak editor] in
            undo()
            editor?.follow()
        }
    }

    private func takePayments() {
        guard let taken = ContractPayments.taken(by: contract, from: store.contractPayRows) else { return }
        let before = contract
        editor.commit { next in
            next.price = taken.price
            next.priceFrom = .payments
            next.payments = taken.payments
            next.plan = .existing
        }
        UndoCenter.shared.offer("Договор поправлен по «Платежам»".tr) { [weak editor] in editor?.contract = before }
    }

    // MARK: Файл

    /// Файл договора; для подписанного — бумага с подписями, если она на этом iPhone.
    private func file(_ kind: Busy) async -> URL? {
        busy = kind
        problem = nil
        editor.commit { $0.freshenDate() }
        defer { busy = nil }
        if contract.isSigned, kind == .sending, let signed = signedURL, let named = ContractShare.named(signed, contract.documentTitle) { return named }
        guard let url = await editor.file() else {
            Haptics.warning()
            problem = "Файл не собрался. Проверьте свободное место и попробуйте ещё раз.".tr
            return nil
        }
        return url
    }

    private func send() {
        Task {
            guard let url = await file(.sending) else { return }
            ContractShare.present(url) { sent in
                guard sent else { return }
                editor.commit { $0.markSent() }
                Haptics.success()
            }
        }
    }

    private func printPaper() {
        Task {
            guard let url = await file(.printing) else { return }
            if !ContractShare.print(url, name: contract.title) { problem = "Принтер не нашёлся. Отправьте договор себе и напечатайте с компьютера.".tr }
        }
    }

    private func openPaper() {
        Task {
            guard let url = await file(.opening) else { return }
            viewer = ContractFile(title: contract.title, url: url)
        }
    }

    private func openSigned() {
        guard let url = signedURL else { return }
        viewer = ContractFile(title: "Подписанный договор".tr, url: ContractShare.named(url, contract.documentTitle) ?? url)
    }

    // MARK: Копия и удаление

    private func copy() {
        editor.keep()
        guard let id = store.copyContract(contract.id) else { return }
        Haptics.success()
        copied = Copied(id: id)
    }

    private func unsign() {
        let files = store.contractFiles, id = contract.id
        editor.commit { next in
            next.unmarkSigned()
            next.signedCopy = nil
        }
        files.dropSigned(of: id, except: nil)
    }

    private func remove() {
        if let undo = editor.remove() { UndoCenter.shared.deleted("Договор удалён".tr, undo: undo) }
        close()
    }
}

// MARK: - Верх договора

/// Главная карточка: где договор на пути «черновик → отправлен → подписан», цена, мастер и сроки.
struct ContractHero: View {
    let contract: WorkContract

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            track
            VStack(alignment: .leading, spacing: 2) {
                Text(CalculationEngine.money(contract.price)).maketFont(36, .semibold, relativeTo: .largeTitle, digits: true).tracking(-0.8)
                    .foregroundStyle(Theme.onHero).lineLimit(1).minimumScaleFactor(0.6)
                Text(terms).font(.subheadline.weight(.medium)).foregroundStyle(Theme.onHeroMuted)
            }
            if !dates.isEmpty { Label(dates, systemImage: "calendar").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onHero) }
        }
        .maketHero()
        .accessibilityElement(children: .combine)
    }

    private var terms: String {
        let materials: String
        switch contract.materials {
        case .owner: materials = "работа, материалы покупаете вы".tr
        case .included: materials = "работа с материалами".tr
        case .receipts: materials = "работа, материалы — по чекам".tr
        }
        guard !contract.payments.isEmpty else { return materials }
        return [materials, ContractWords.payments(contract.payments.count).replacingOccurrences(of: " ", with: "\u{00A0}")].joined(separator: ", ")
    }

    private var dates: String {
        guard let start = contract.start, let finish = contract.finish else { return "" }
        return "\(WorksWaiting.day(start)) — \(WorksWaiting.day(finish))"
    }

    private var track: some View {
        let states = WorkContract.State.allCases, now = states.firstIndex(of: contract.state) ?? 0
        return HStack(spacing: 6) {
            ForEach(states.indices, id: \.self) { index in
                VStack(alignment: .leading, spacing: 6) {
                    MaketPlate().fill(index <= now ? Theme.fill : Theme.track).frame(height: 6)
                    Text(states[index].title.tr).font(.footnote.weight(index == now ? .heavy : .medium))
                        .foregroundStyle(index == now ? Theme.onHero : Theme.onHeroMuted).lineLimit(1).minimumScaleFactor(0.7)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(contract.state.title.tr)
    }
}

/// Полоска с одной мыслью и, если нужно, кнопкой.
struct ContractNotice: View {
    enum Kind { case quiet, attention, danger }
    let symbol: String
    /// Уже на языке приложения.
    let text: String
    var kind: Kind = .quiet
    /// Русский ключ.
    var button: String?
    var action: (() -> Void)?

    init(symbol: String, text: String, kind: Kind = .quiet, button: String? = nil, action: (() -> Void)? = nil) {
        self.symbol = symbol
        self.text = text
        self.kind = kind
        self.button = button
        self.action = action
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label { Text(text).font(.subheadline.weight(.semibold)) } icon: { Image(systemName: symbol).font(.subheadline.weight(.semibold)) }
                .foregroundStyle(ink).fixedSize(horizontal: false, vertical: true)
            if let button, let action {
                Button(button.tr) { Haptics.tap(); action() }.font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
    }

    private var ink: Color {
        switch kind {
        case .quiet: return Theme.inkSecondary
        case .attention: return Theme.accentDeep
        case .danger: return Theme.danger
        }
    }

    private var tint: Color {
        switch kind {
        case .quiet: return Theme.panelRaised
        case .attention: return Theme.accentTint
        case .danger: return Theme.dangerTint
        }
    }
}

// MARK: - Текст договора на экране

/// Договор читают с телефона: тот же текст, что на бумаге, но крупно и в один столбец. Лист светлый и вечером.
struct ContractPaper: View {
    let document: ContractDocument
    /// «Изменить» у раздела; nil — только читать.
    var edit: ((WorkContract.Step, ContractAnchor?) -> Void)?
    /// Показать обычными словами или как в документе; отдельные пункты — наоборот, по касанию.
    @State private var plain = true
    @State private var flipped = Set<String>()

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            header
            VStack(alignment: .leading, spacing: 8) {
                PillSegmented(selection: Binding(get: { plain }, set: { plain = $0; flipped = [] }), segments: [PillSegment("Простыми словами", value: true), PillSegment("Как в документе", value: false)], style: .neutral)
                Text(plain ? "Нажмите пункт — покажем, как он написан в документе" : "Нажмите пункт — объясним простыми словами").font(.footnote).foregroundStyle(Theme.paperMuted)
            }
            ForEach(document.sections) { section in part(section) }
            Rectangle().fill(Theme.paperStroke).frame(height: 1)
            ForEach(document.parties.indices, id: \.self) { index in party(document.parties[index], isOwner: index == 0) }
            Text(document.warning).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.paperInk).fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.paper, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.paperStroke, lineWidth: 1) }
        .environment(\.colorScheme, .light)
        .textSelection(.enabled)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Rectangle().fill(Theme.fill).frame(width: 44, height: 5).accessibilityHidden(true)
            Text(document.title).maketFont(25, .semibold, relativeTo: .title).tracking(-0.6).foregroundStyle(Theme.paperInk).accessibilityAddTraits(.isHeader)
            Text(document.subtitle).font(.subheadline.weight(.medium)).foregroundStyle(Theme.paperMuted)
            Text([document.place, document.date].filter { !$0.isEmpty }.joined(separator: " · ")).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.paperInk)
            Text(document.preamble).font(.body).foregroundStyle(Theme.paperInk).padding(.top, 4)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func part(_ section: ContractDocument.Section) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("\(section.number). " + section.title).font(.title3.weight(.semibold)).foregroundStyle(Theme.paperInk)
                    .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                if let edit, let step = section.step {
                    Button("Изменить") { Haptics.tap(); edit(step, anchor(section)) }
                        .font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
                        .accessibilityLabel(String(format: "Изменить: %@".tr, section.title))
                }
            }
            ForEach(section.blocks.indices, id: \.self) { index in block(section.blocks[index], section) }
        }
    }

    /// Все условия — на одном шаге: ведём сразу к нужной карточке.
    private func anchor(_ section: ContractDocument.Section) -> ContractAnchor? {
        switch section.number {
        case 4: return .materials
        case 5: return .fixing
        case 6: return .warranty
        case 7: return .penalty
        case 9: return .extra
        default: return nil
        }
    }

    @ViewBuilder private func block(_ block: ContractDocument.Block, _ section: ContractDocument.Section) -> some View {
        switch block {
        case .clause(let number, let text):
            let words = section.plain[number], simple = words != nil && plain != flipped.contains(number)
            Button {
                guard words != nil else { return }
                Haptics.selection()
                withAnimation(.snappy) { if flipped.remove(number) == nil { flipped.insert(number) } }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(number).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.paperMuted).frame(minWidth: 30, alignment: .leading)
                    Text(simple ? words ?? text : text).font(simple ? .body.weight(.medium) : .body).foregroundStyle(Theme.paperInk)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint(Text(words == nil ? "" : simple ? "Показать, как в документе" : "Объяснить простыми словами"))
        case .table(let table):
            VStack(spacing: 0) {
                ForEach(table.rows.indices, id: \.self) { index in
                    if index > 0 { Rectangle().fill(Theme.paperStroke).frame(height: 1) }
                    row(table, table.rows[index])
                }
                if let total = table.total { totalRow(total) }
            }
            .padding(.horizontal, 12)
            .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.paperStroke, lineWidth: 1) }
        }
    }

    /// На узком экране таблица — строками: название, под ним подробности, сумма справа.
    private func row(_ table: ContractDocument.Table, _ cells: [String]) -> some View {
        let hasSum = table.kind == .payments || table.columns.last?.isRight == true && table.total != nil
        let details = cells.dropFirst(2).dropLast(hasSum ? 1 : 0).filter { !$0.isEmpty && $0 != "—" }.joined(separator: " · ")
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(cells[0]).font(.footnote.weight(.semibold)).foregroundStyle(Theme.paperMuted).frame(minWidth: 18, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(cells[1]).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.paperInk)
                if !details.isEmpty { Text(details).font(.footnote).foregroundStyle(Theme.paperMuted) }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            if hasSum, let sum = cells.last { Text(sum).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.paperInk).lineLimit(1).fixedSize() }
        }
        .padding(.vertical, 9)
        .accessibilityElement(children: .combine)
    }

    private func totalRow(_ cells: [String]) -> some View {
        HStack {
            Text(cells.dropFirst().first ?? "")
            Spacer(minLength: 8)
            Text(cells.last ?? "")
        }
        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.paperInk)
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(Theme.accentTint)
        .padding(.horizontal, -12)
        .accessibilityElement(children: .combine)
    }

    private func party(_ party: ContractDocument.Party, isOwner: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(party.role).font(.footnote.weight(.semibold)).foregroundStyle(Theme.paperMuted)
                Spacer(minLength: 4)
                if let edit {
                    Button("Изменить") { Haptics.tap(); edit(.master, isOwner ? .owner : nil) }
                        .font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
                        .accessibilityLabel(String(format: "Изменить: %@".tr, party.role))
                }
            }
            Text(party.name).font(.headline.weight(.semibold)).foregroundStyle(Theme.paperInk)
            ForEach(party.lines.indices, id: \.self) { index in Text(party.lines[index]).font(.subheadline).foregroundStyle(Theme.paperInk) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Просмотр PDF

struct ContractFile: Identifiable, Hashable {
    let title: String
    let url: URL
    var id: URL { url }
}

/// Договор листами, как на бумаге: увеличить двумя пальцами, отправить.
struct ContractPDFPage: View {
    let file: ContractFile
    /// Лист ушёл мастеру — договор отмечает это так же, как кнопка на его странице. У образца пусто.
    var onSent: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 8) {
            MaketTopBar(title: file.title, subtitle: "", trailingCaption: "Отправить", trailingAction: { ContractShare.present(file.url) { sent in if sent { onSent?() } } }, back: { dismiss() }) { EmptyView() }
                .padding(.horizontal, 16)
                .readableWidth()
            ContractPDFView(url: file.url).ignoresSafeArea(edges: .bottom)
        }
        .screenBackground()
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Договор")
    }
}

/// «Образец»: заполненный договор с вымышленными людьми — видно, что получится, пока своего ещё нет.
struct ContractSampleView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var viewer: ContractFile?
    @State private var busy = false

    private var document: ContractDocument { ContractDocument.make(.sample(dayOff: store.contractDayOff), masterPhone: "+7 900 000-00-02", format: .app) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ContractNotice(symbol: "exclamationmark.bubble", text: WorkContract.warning.tr, kind: .attention)
                ContractPaper(document: document)
            }
            .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 28)
            .readableWidth()
        }
        .maketHeader {
            MaketTopBar(title: "Образец".tr, subtitle: "люди и адрес вымышлены".tr, trailingCaption: "Листы", trailingAction: open, back: { dismiss() }) { EmptyView() }
        }
        .screenBackground()
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Образец договора")
        .navigationDestination(item: $viewer) { ContractPDFPage(file: $0) }
    }

    private func open() {
        guard !busy else { return }
        busy = true
        Task {
            if let url = await WorkContractPDF.file(document, name: "Образец договора".tr) { viewer = ContractFile(title: "Образец".tr, url: url) }
            busy = false
        }
    }
}

// MARK: - Отправить и напечатать

@MainActor enum ContractShare {
    /// Системный лист «Отправить». `done(true)` — файл ушёл человеку; печать, «Скопировать» и «Сохранить в Файлы» — не отправка.
    static func present(_ url: URL, done: @escaping (Bool) -> Void) {
        guard let top = ContactActions.topController() else { return done(false) }
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.completionWithItemsHandler = { type, completed, _, _ in
            let toSelf = ["com.apple.UIKit.activity.Print", "com.apple.UIKit.activity.CopyToPasteboard", "com.apple.UIKit.activity.SaveToCameraRoll",
                          "com.apple.UIKit.activity.AddToReadingList", "com.apple.UIKit.activity.MarkupAsPDF", "com.apple.DocumentManagerUICore.SaveToFiles",
                          "com.apple.CloudDocsUI.AddToiCloudDrive"]
            done(completed && !toSelf.contains(type?.rawValue ?? ""))
        }
        // На iPad листу нужно место, откуда он вырастает.
        sheet.popoverPresentationController?.sourceView = top.view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.maxY - 90, width: 1, height: 1)
        top.present(sheet, animated: true)
    }

    /// Окно печати. false — печатать с этого iPhone нельзя.
    static func print(_ url: URL, name: String) -> Bool {
        guard UIPrintInteractionController.isPrintingAvailable, UIPrintInteractionController.canPrint(url), let view = ContactActions.topController()?.view else {
            Haptics.warning()
            return false
        }
        let info = UIPrintInfo(dictionary: nil)
        info.outputType = .general
        info.jobName = name
        info.orientation = .portrait
        // Лист на лист: на обороте следующая страница потеряется у того, кто подписывает.
        info.duplex = .none
        let controller = UIPrintInteractionController.shared
        controller.printInfo = info
        controller.printingItem = url
        if UIDevice.current.userInterfaceIdiom == .pad {
            return controller.present(from: CGRect(x: view.bounds.midX, y: view.bounds.maxY - 90, width: 1, height: 1), in: view, animated: true)
        }
        return controller.present(animated: true)
    }

    /// Копия файла с человеческим именем: мастер увидит «Договор № 1 — Олег Петров.pdf», а не набор букв.
    static func named(_ url: URL, _ name: String) -> URL? {
        let copy = ExportFiles.url(WorkContractPDF.clean(name) + ".pdf")
        return (try? FileManager.default.copyItem(at: url, to: copy)) == nil ? nil : copy
    }
}

// MARK: - Подписанная бумага

/// «Подписали на бумаге»: снять камерой, взять фото или готовый PDF; копии пока нет — отметить без неё.
struct ContractSigningSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var editor: ContractEditor
    let done: () -> Void
    @State private var day = Date()
    @State private var scanning = false
    @State private var picked: [PhotosPickerItem] = []
    @State private var importing = false
    @State private var working = false
    @State private var problem: String?
    /// Камеру запретили в Настройках: из приложения её не включить, только показать где.
    @State private var cameraOff = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                WindowHeader(title: editor.contract.isSigned ? "Приложить подписанный" : "Договор подписан", note: "Копия с подписями будет в этом договоре. Хранится только на этом iPhone.")
                DatePicker(selection: $day, in: ...Date(), displayedComponents: .date) { Text("День подписания").font(.cardTitle).foregroundStyle(Theme.ink) }
                    .padding(.horizontal, 16).frame(minHeight: 60).softCard()
                if working {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Собираем копию в один PDF…").captionStyle()
                    }
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
                }
                if cameraOff {
                    ContractNotice(symbol: "camera", text: "Камера выключена для приложения. Включите её в Настройках или возьмите фото.".tr, kind: .danger, button: "Открыть настройки") {
                        MaketCamera.openSettings(from: .contract(editor.contract.id))
                    }
                }
                if let problem { ContractNotice(symbol: "exclamationmark.triangle", text: problem, kind: .danger) }
                ways
                if !editor.contract.isSigned {
                    Button { finish(nil) } label: { SecondaryActionLabel(title: "Отметить без копии", icon: "checkmark") }
                        .buttonStyle(PressScaleStyle(scale: 0.98))
                    Text("Копию можно приложить потом.").captionStyle().frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 28)
            .readableWidth()
        }
        .screenBackground()
        .disabled(working)
        .interactiveDismissDisabled(working)
        .holdsScreen(working)
        .onAppear { day = editor.contract.signedAt ?? Date() }
        .fullScreenCover(isPresented: $scanning) {
            ContractScanner { pages in
                scanning = false
                if !pages.isEmpty { attach(pages) }
            }
            .ignoresSafeArea()
        }
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            picked = []
            Task { await load(items) }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf]) { result in
            guard case .success(let url) = result else { return }
            NikaEyes.shared.saw(url)
            attach(file: url)
        }
    }

    @ViewBuilder private var ways: some View {
        // Камера умеет сама найти лист и выпрямить его; на старых iPhone и в симуляторе — фото.
        if VNDocumentCameraViewController.isSupported {
            MaketChoiceCard(symbol: "doc.viewfinder", title: "Снять камерой", detail: "Наведите на лист — края найдутся сами. Страницы снимайте по очереди.", badge: "Советуем") { scan() }
        }
        PhotosPicker(selection: $picked, maxSelectionCount: 20, selectionBehavior: .ordered, matching: .images) {
            MaketChoiceCardLabel(symbol: "photo.on.rectangle", title: "Фото из галереи", detail: "Отметьте страницы по порядку.")
        }
        .buttonStyle(PressScaleStyle())
        MaketChoiceCard(symbol: "doc", title: "Готовый PDF", detail: "Скан из «Файлов» или присланный мастером.") { importing = true }
    }

    /// Первый раз iPhone сам спросит разрешение на камеру.
    private func scan() {
        problem = nil
        cameraOff = MaketCamera.blocked
        if cameraOff { Haptics.warning() } else { scanning = true }
    }

    private func load(_ items: [PhotosPickerItem]) async {
        working = true
        problem = nil
        var pages: [Data] = []
        for item in items {
            if let data = await item.seenByNika(), let page = await ContractScan.page(data) { pages.append(page) }
        }
        working = false
        if pages.count == items.count {
            attach(pages)
        } else {
            Haptics.warning()
            problem = "Не все фото открылись. Подождите, пока они загрузятся из iCloud, и выберите ещё раз.".tr
        }
    }

    private func attach(_ pages: [Data]) {
        working = true
        problem = nil
        Task {
            let data = await ContractScan.pdf(pages)
            working = false
            keep(data, pages: pages.count)
        }
    }

    private func attach(file url: URL) {
        problem = nil
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let document = PDFDocument(data: data), document.pageCount > 0, !document.isLocked else {
            Haptics.warning()
            problem = "Этот PDF не открывается. Проверьте, что он без пароля, или снимите договор камерой.".tr
            return
        }
        keep(data, pages: document.pageCount)
    }

    private func keep(_ data: Data, pages: Int) {
        let copy = WorkContract.SignedCopy(pages: pages)
        editor.keep()
        guard store.contractFiles.keepSigned(data, copy: copy, for: editor.contract.id) else {
            Haptics.warning()
            problem = "Копия не записалась: на iPhone почти нет места. Освободите немного и повторите.".tr
            return
        }
        finish(copy)
    }

    private func finish(_ copy: WorkContract.SignedCopy?) {
        editor.commit { $0.markSigned(on: day, copy: copy) }
        if let copy { store.contractFiles.dropSigned(of: editor.contract.id, except: copy) }
        Haptics.success()
        dismiss()
        done()
    }
}

/// Съёмка документа камерой: iPhone сам находит лист, выпрямляет и убирает тень.
struct ContractScanner: UIViewControllerRepresentable {
    /// Страницы картинками; пусто — передумали или камера не сработала.
    let done: ([Data]) -> Void

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let done: ([Data]) -> Void
        init(done: @escaping ([Data]) -> Void) { self.done = done }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            // По одной: десять страниц разом — это сотни мегабайт памяти.
            done((0..<scan.pageCount).compactMap { index in
                autoreleasepool { ContractScan.shrink(scan.imageOfPage(at: index)) }
            })
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { done([]) }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) { done([]) }
    }
}

/// Страницы бумаги → один PDF формата A4.
enum ContractScan {
    /// Длинная сторона страницы: мелкий шрифт читается, а файл остаётся небольшим.
    private static let side: CGFloat = 2200

    static func shrink(_ image: UIImage) -> Data? {
        let scale = min(1, side / max(image.size.width, image.size.height, 1))
        let size = CGSize(width: max(1, image.size.width * scale), height: max(1, image.size.height * scale))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }.jpegData(compressionQuality: 0.72)
    }

    /// Фото из галереи — той же величины и не лёжа на боку.
    static func page(_ data: Data) async -> Data? {
        await Task.detached(priority: .userInitiated) {
            autoreleasepool { PhotoQuality.downsample(data, maxPixel: Int(side)).flatMap(shrink) }
        }.value
    }

    static func pdf(_ pages: [Data]) async -> Data {
        await Task.detached(priority: .userInitiated) {
            let sheet = ContractSheet.page
            return UIGraphicsPDFRenderer(bounds: sheet).pdfData { context in
                for data in pages {
                    autoreleasepool {
                        guard let image = UIImage(data: data) else { return }
                        // Лист, снятый лёжа, ложится на альбомную страницу.
                        let isWide = image.size.width > image.size.height
                        let page = isWide ? CGRect(x: 0, y: 0, width: sheet.height, height: sheet.width) : sheet
                        context.beginPage(withBounds: page, pageInfo: [:])
                        let scale = min(page.width / image.size.width, page.height / image.size.height)
                        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                        image.draw(in: CGRect(x: (page.width - size.width) / 2, y: (page.height - size.height) / 2, width: size.width, height: size.height))
                    }
                }
            }
        }.value
    }
}
