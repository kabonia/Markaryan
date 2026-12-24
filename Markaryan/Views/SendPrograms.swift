import SwiftUI

// MARK: - «Для программ (CAD)» — нижняя часть «Отправить»
// Бесплатные DXF и IFC отмечаются галочкой и уходят вместе с остальным. Полную IFC и STEP собирает сервер: цена — на строке,
// после оплаты вместо неё «готовится» и «готов · открыть» — файл не теряется, что бы ни стало с планом (CADJobBook).

struct SendProgramsSection: View {
    @Binding var open: Bool
    @Binding var picked: Set<SendFormat>
    let plans: [FloorPlan]
    let name: String
    let context: SendContext
    let scope: CADScope
    let object: UUID?
    /// Галочку поставили руками.
    let touched: () -> Void

    @StateObject private var desk = SendProgramsDesk()
    @ObservedObject private var features = AIFeatures.shared
    @State private var modelsOpen = false
    @State private var page: ProgramPage?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            MaketActionGroup {
                Button { Haptics.tap(); withAnimation(.snappy) { open.toggle() } } label: { header }
                    .buttonStyle(PressScaleStyle(scale: 0.98))
                    .accessibilityValue(Text(open ? "развёрнуто" : "свёрнуто"))
                if open { rows }
            }
            if open {
                Text("Не знаете, какой нужен? Отправьте DXF: его открывают почти все программы. Делаете ремонт сами — хватит «Чертежей PDF».").captionStyle().fixedSize(horizontal: false, vertical: true)
            }
        }
        .task(id: Loading(open: open, scope: scope, rooms: plans.map(\.id))) {
            guard open, !plans.isEmpty else { return }
            await desk.load(plans: plans, name: name, ask: context.online && features.isEnabled("cadExport"))
        }
        .navigationDestination(item: $page) { page in
            CADExportSheet(file: page.file, plans: plans, title: name, scope: scope, object: object, record: page.record)
        }
    }

    private struct Loading: Equatable {
        var open: Bool
        var scope: CADScope
        var rooms: [UUID]
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "cube.transparent").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                .frame(width: 44, height: 44)
                .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Для программ (CAD)").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text("DXF, IFC, STEP и 3D‑модель").font(.subheadline).foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.down").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                .rotationEffect(.degrees(open ? 180 : 0)).accessibilityHidden(true)
        }
        .padding(.vertical, 10)
        .frame(minHeight: 64)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var rows: some View {
        MWDivider()
        ForEach(ProgramFile.allCases) { file in
            if file.server != nil {
                server(file)
            } else if file == .model {
                models(file)
            } else {
                check(file == .dxf ? .dxf : .ifc, separator: true)
            }
        }
    }

    private func check(_ format: SendFormat, separator: Bool) -> some View {
        SendCheckRow(symbol: format.symbol, title: format.title, note: format.note(context), reason: SendKit.problem(format, for: .me, in: context),
                     on: picked.contains(format), separator: separator) {
            touched()
            picked.formSymmetricDifference([format])
        }
    }

    // MARK: 3D‑модель: четыре формата внутри одной строки

    @ViewBuilder private func models(_ file: ProgramFile) -> some View {
        let reason = file.problem(in: context)
        MaketActionRow(symbol: file.symbol, title: file.title, detail: file.note, value: modelsOpen ? "свернуть" : nil, disabledReason: reason,
                       separator: modelsOpen) { withAnimation(.snappy) { modelsOpen.toggle() } }
        if modelsOpen && reason == nil {
            ForEach(ProgramFile.models) { format in check(format, separator: format != ProgramFile.models.last) }
        }
    }

    // MARK: Сервер собирает: цена, готовится, готов

    @ViewBuilder private func server(_ file: ProgramFile) -> some View {
        let format = file.server ?? ""
        let row = desk.book.row(scope, format: format, key: desk.keys[format])
        let record = row.record
        // Готовый файл лежит в телефоне: открывается без сети и когда сервер занят.
        let reason = row.isReady ? nil : file.problem(in: context, on: features.isEnabled("cadExport"))
        VStack(alignment: .leading, spacing: 0) {
            Button { page = ProgramPage(file: file, record: record) } label: {
                serverFace(file, row: row, reason: reason, price: file.price(desk.credits[format], count: CreditsText.count))
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            .disabled(reason != nil)
            if let record {
                older(file, desk.book.older(scope, format: format, than: record))
            }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }

    private func serverFace(_ file: ProgramFile, row: CADJobBook.Row, reason: String?, price: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: file.symbol).font(.headline.weight(.semibold)).foregroundStyle(reason == nil ? Theme.ink : Theme.muted)
                .frame(width: 44, height: 44)
                .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(file.title.tr).font(.headline.weight(.semibold)).foregroundStyle(reason == nil ? Theme.ink : Theme.muted)
                Text((reason ?? row.note ?? file.note).tr).font(.subheadline).foregroundStyle(Theme.muted)
                if reason == nil {
                    if let badge = row.badge {
                        StatusTag(badge, kind: row.isReady ? .success : .warning)
                    } else {
                        Text(price).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    }
                }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            if reason == nil {
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint).accessibilityHidden(true)
            }
        }
        .padding(.vertical, 10)
        .frame(minHeight: 64)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// Собранные до правок плана: оплачены и открываются.
    @ViewBuilder private func older(_ file: ProgramFile, _ records: [CADJobRecord]) -> some View {
        if !records.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Прежние варианты").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                ForEach(records) { record in
                    Button(record.createdAt.formatted(date: .abbreviated, time: .shortened)) { page = ProgramPage(file: file, record: record) }
                        .font(.subheadline.weight(.semibold)).buttonStyle(.quiet)
                }
            }
            .padding(.leading, 56).padding(.bottom, 12)
        }
    }
}

/// Какой файл и какая оплаченная сборка открыты.
private struct ProgramPage: Identifiable, Hashable {
    let file: ProgramFile
    let record: CADJobRecord?
    var id: String { file.rawValue + (record?.id ?? "") }

    static func == (a: ProgramPage, b: ProgramPage) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

private extension CADJobBook.Row {
    var record: CADJobRecord? {
        switch self {
        case .building(let record), .ready(let record, _, _): return record
        case .offer, .failed: return nil
        }
    }
    var isReady: Bool { if case .ready = self { return true } else { return false } }
}

/// Цены и ключи строк: спрашиваем один раз на план, пока окно открыто.
@MainActor private final class SendProgramsDesk: ObservableObject {
    @Published private(set) var credits: [String: Int] = [:]
    /// Состав плана сейчас: по нему видно, что план меняли после сборки.
    @Published private(set) var keys: [String: String] = [:]
    let book = CADJobBook.shared
    private var prices: [String: Int] = [:]
    private var watcher: NSObjectProtocol?

    init() {
        watcher = NotificationCenter.default.addObserver(forName: CADJobBook.changed, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.objectWillChange.send() }
        }
    }

    deinit { if let watcher { NotificationCenter.default.removeObserver(watcher) } }

    func load(plans: [FloorPlan], name: String, ask: Bool) async {
        let formats = ProgramFile.allCases.compactMap(\.server)
        let payload = CADExport.planJSON(plans: plans, name: name)
        var fresh: [String: String] = [:]
        for format in formats { fresh[format] = CADExport.payloadKey(payload, formats: [format]) }
        keys = fresh
        credits = fresh.compactMapValues { prices[$0] }
        Task { await CADJobCollector.refresh() }
        guard ask else { return }
        for format in formats where credits[format] == nil {
            guard let quote = try? await CADExport.quote(plan: payload, formats: [format]), !Task.isCancelled, let key = fresh[format] else { continue }
            prices[key] = quote.credits
            credits[format] = quote.credits
        }
    }
}
