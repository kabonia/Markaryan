#if DEBUG
import PDFKit
import SwiftUI

// MARK: - Снимки «Договора с мастером» для проверки вида
//
// Маршруты «contract-…» (ScreenshotRoutes.swift): empty, list, sample, master, typed, works, own, money, dates, terms, doc, gaps, sent,
// signed, paper, papers, signing. Люди и адрес вымышлены. В TestFlight этого файла нет.

struct ContractRoute: View {
    let route: String
    @EnvironmentObject private var store: AppStore
    @State private var ready = false
    @State private var id: UUID?
    @State private var file: ContractFile?
    /// Лист не открылся — на снимке видно, что именно не так с файлом.
    @State private var trouble = ""

    var body: some View {
        NavigationStack {
            if ready { screen } else { Theme.background.ignoresSafeArea() }
        }
        .onAppear(perform: seed)
    }

    @ViewBuilder private var screen: some View {
        switch route {
        case "empty", "list": WorkContractsView(openPayments: {})
        case "sample": ContractSampleView()
        case "typed", "own": WorkContractView(.new, openEstimate: {})
        case "paper": paper
        case "papers", "signing": if let id { ContractSheetDemo(store: store, id: id, isSigning: route == "signing") }
        default: if let id { WorkContractView(.contract(id), openPayments: {}, openEstimate: {}) }
        }
    }

    @ViewBuilder private var paper: some View {
        if let file {
            ContractPDFPage(file: file).overlay(alignment: .bottom) { if !trouble.isEmpty { Text(verbatim: trouble).font(.footnote).padding(20) } }
        } else {
            ProgressView().task {
                guard let id, let contract = store.objectWorks.contract(id) else { return }
                let document = ContractDocument.make(contract, masterPhone: "+7 999 000-00-00", format: .app)
                let url = await WorkContractPDF.file(document, name: contract.documentTitle)
                let data = url.flatMap { try? Data(contentsOf: $0) } ?? Data()
                if PDFDocument(data: data) == nil {
                    trouble = "файл: \(url?.lastPathComponent ?? "нет"), байт: \(data.count), конец: \(String(decoding: data.suffix(24), as: UTF8.self))"
                }
                file = url.map { ContractFile(title: contract.title, url: $0) } ?? ContractFile(title: contract.title, url: ExportFiles.root)
            }
        }
    }

    // MARK: Пример объекта

    private func seed() {
        guard !ready else { return }
        let object = store.inObject ? (store.activeProjectID ?? store.createProject(name: "Квартира на Лесной", address: ""))
                                    : store.createProject(name: "Квартира на Лесной", address: "")
        if var workspace = store.workspaceSnapshot(object) {
            let oleg = ObjectTeamMember(name: "Олег Петров", phone: "+79990000000", note: "плиточник")
            let igor = ObjectTeamMember(name: "Игорь Смирнов", phone: "+79990000001", note: "электрик")
            workspace.passport.name = "Квартира на Лесной"
            workspace.passport.address = route == "gaps" ? "" : "Москва, ул. Лесная, д. 5, кв. 12"
            // «typed» и «own» — ни мастеров, ни сметы: всё вписывают сами.
            let isBare = ["typed", "own", "empty"].contains(route)
            workspace.floorPlans = isBare ? [] : ScreenshotRoute.sampleApartment().rooms
            workspace.team = isBare ? [] : [oleg, igor]
            workspace.works = isBare ? nil : schedule(oleg)
            workspace.paymentStages = nil
            var prices = ObjectPriceSettings()
            prices.includeRough = true
            prices.includeElectrics = true
            workspace.priceSettings = prices
            store.replaceWorkspace(workspace)
        }
        UserDefaults.standard.set("Иванова Елена Сергеевна", forKey: MaketUserName.key)
        if !["typed", "own", "empty", "sample"].contains(route) { id = contract() }
        ready = true
    }

    private func schedule(_ master: ObjectTeamMember) -> ObjectWorks {
        let calendar = Calendar.current, today = calendar.startOfDay(for: Date())
        func day(_ n: Int) -> Date { calendar.date(byAdding: .day, value: n, to: today) ?? today }
        var works = ObjectWorks()
        works.schedule = [WorkItem(title: "Черновые работы", start: day(5), end: day(18), source: WorkStage.rough.rawValue),
                          WorkItem(title: "Электрика", start: day(8), end: day(14), source: WorkStage.electrical.rawValue),
                          WorkItem(title: "Плитка в санузле", place: "Санузел", start: day(19), end: day(27), assigneeID: master.id, assignee: master.name)]
        return works
    }

    /// Черновик собирает тот же редактор, что и у человека.
    private func contract() -> UUID? {
        let editor = ContractEditor(store: store, start: .new)
        editor.load()
        if let first = editor.people.first { editor.pick(first) }
        editor.confirmMaster()
        let sources = editor.sources
        editor.commit { contract in
            contract.take(.rooms, from: sources, master: ContractMaster(name: contract.master.name))
            contract.worksTouched = true
            contract.ownerPhone = route == "gaps" ? "" : "+7 999 000-00-02"
            contract.step = WorkContract.Step(rawValue: route)
            if route == "money" { contract.apply(.stages) }
            if route == "terms" { contract.extra = "Шумные работы — с 10 до 18 часов." }
            if route == "sent" || route == "signing" { contract.markSent() }
            if route == "signed" { contract.markSigned(on: Date(), copy: nil) }
        }
        if route == "list" {
            var second = WorkContract.sample()
            second.number = 2
            second.markSigned(on: Date(), copy: nil)
            store.keepContract(second)
            editor.commit { $0.markSent() }
        }
        return editor.contract.id
    }
}

/// Лист поверх экрана — сразу, без нажатий.
private struct ContractSheetDemo: View {
    @StateObject private var editor: ContractEditor
    let isSigning: Bool

    init(store: AppStore, id: UUID, isSigning: Bool) {
        _editor = StateObject(wrappedValue: ContractEditor(store: store, start: .contract(id)))
        self.isSigning = isSigning
    }

    var body: some View {
        if isSigning { ContractSigningSheet(editor: editor) {} } else { ContractPapersSheet(editor: editor) }
    }
}
#endif
