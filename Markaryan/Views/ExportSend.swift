import SwiftUI
import UIKit
import SceneKit

// MARK: - «Выгрузка» — один лист вместо экспорта по разделам
// Комната или весь объект; бесплатные файлы готовы сразу (смета PDF, таблица для Excel, чертежи PDF, чертёж DXF,
// 3D‑модель USDZ и GLB, акт скрытых работ PDF); полная модель IFC и STEP — платно, собирает сервер (цена до оплаты).
// Кому: участник команды, ссылка на 3D, «Себе и другим».

struct ExportSendSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    /// Комната, из которой открыли; nil — объект целиком.
    let planID: UUID?
    /// Окном каркаса (AppWindow) — стек уже есть; листом по‑старому — свой.
    private let embedded: Bool

    enum Scope: Hashable { case room, all }

    enum Format: String, CaseIterable, Identifiable {
        case smeta, csv, drawings, dxf, model, act
        var id: String { rawValue }

        /// Русские ключи: название по смыслу, формат — в конце.
        var title: String {
            switch self {
            case .smeta: return "Смета PDF"
            case .csv: return "Таблица для Excel"
            case .drawings: return "Чертежи PDF"
            case .dxf: return "Чертёж для AutoCAD (DXF)"
            case .model: return "3D‑модель"
            case .act: return "Акт скрытых работ PDF"
            }
        }

        var symbol: String {
            switch self {
            case .smeta: return "rublesign.circle"
            case .csv: return "tablecells"
            case .drawings: return "doc.text"
            case .dxf: return "pencil.and.ruler"
            case .model: return "cube"
            case .act: return "checkmark.seal"
            }
        }
    }

    enum Recipient: Hashable { case member(UUID), link, other }

    @State private var scope: Scope = .room
    @State private var picked: Set<Format>

    /// `formats` — что отмечено сразу (из «Документов» объекта — выбранный документ); nil — смета и акт.
    /// `member` — получатель уже выбран («Отправить» у человека в «Команде»).
    init(planID: UUID?, formats: Set<Format>? = nil, member: UUID? = nil, embedded: Bool = false) {
        self.planID = planID
        self.embedded = embedded
        _picked = State(initialValue: formats ?? [.smeta, .act])
        if let member {
            _recipient = State(initialValue: .member(member))
            _chosenRecipient = State(initialValue: true)
        }
    }
    @State private var cad: CADExport.Format?
    @State private var chosenRecipient = false
    @State private var withoutPrices = false
    @State private var recipient: Recipient = .other
    @State private var busy = false
    @State private var error: String?
    /// Просмотр листов перед выгрузкой («Открыть чертежи»).
    @State private var drawings: DrawingRequest? = nil

    private var plan: FloorPlan? { planID.flatMap { id in store.floorPlans.first { $0.id == id } } }
    /// Мастеру из команды и «без цен» — без цен, бюджета и итогов: подрядчик их не видит.
    private var hidesMoney: Bool {
        if case .member = recipient { return true }
        return withoutPrices
    }
    private var roomScope: Bool { plan != nil && scope == .room }
    private var scopePlans: [FloorPlan] { roomScope ? plan.map { [$0] } ?? [] : store.floorPlans }

    /// Смета по документам, привязанная к объекту (последняя с готовым результатом).
    private var docEstimate: DocEstimateResult? {
        guard let object = store.activeProjectID else { return nil }
        for link in ObjectLinks.shared.items(in: object, kind: .docEstimate).sorted(by: { $0.addedAt > $1.addedAt }) {
            if let result = DocEstimateCenter.shared.chosenResult(link.itemID) { return result }
        }
        return nil
    }

    var body: some View {
        SheetStack(on: !embedded) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    scopeSection
                    freeSection
                    paidSection
                    VStack(alignment: .leading, spacing: 8) {
                        sectionTitle("Кому")
                        recipients
                    }
                    if let error { Label(error, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(Theme.danger) }
                }
                .padding(20)
            }
            .safeAreaInset(edge: .bottom) { bottomBar }
            .sheet(item: $cad) { format in
                CADExportSheet(format: format, plans: scopePlans,
                               title: roomScope ? (plan?.name.tr ?? store.projectDisplayName) : store.projectDisplayName)
                    .presentationDetents([.medium, .large])
            }
            .fullScreenCover(item: $drawings) { request in
                DrawingSetView(source: request.source, objectName: request.name, address: request.address, engineering: request.engineering)
            }
            .onAppear {
                // Как в макете: по умолчанию — первый из команды объекта (прораб).
                if !chosenRecipient, let first = store.projectTeam.first { recipient = .member(first.id) }
                chosenRecipient = true
            }
            .background { MeshBackground() }
            .toolbar(.hidden, for: .navigationBar)
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Выгрузка").font(.title.weight(.heavy)).foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                Text("Сохранить себе или отправить мастеру").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(([plan?.name.tr, store.projectDisplayName].compactMap { $0 }).joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                    .frame(width: 44, height: 44).background(Theme.panelRaised, in: MaketPlate())
            }
            .accessibilityLabel(Text("Закрыть"))
        }
    }

    // MARK: Разделы листа

    private func sectionTitle(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.title3.weight(.black)).tracking(-0.4).foregroundStyle(Theme.ink)
            .accessibilityAddTraits(.isHeader)
    }

    /// Комната или весь объект — только когда лист открыли из комнаты.
    @ViewBuilder private var scopeSection: some View {
        if let plan {
            VStack(alignment: .leading, spacing: 8) {
                sectionTitle("Что выгрузить")
                MaketSegments(selection: $scope, items: [(.room, plan.name.tr, nil), (.all, "Весь объект", nil)])
                    .frame(maxWidth: .infinity)
            }
        }
    }

    /// Бесплатные файлы: плитки‑галочки, причина серых плиток, «смета без цен» и просмотр листов.
    private var freeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Отметьте, что нужно · бесплатно")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(Format.allCases) { format in tile(format) }
            }
            if scopePlans.isEmpty {
                MaketDisabledReason("Чертежи, план, 3D‑модель и файлы для специалистов появятся, когда в объекте будет хотя бы одна комната.")
            }
            if case .member = recipient, picked.contains(.smeta) || picked.contains(.csv) {
                Label("Мастеру файлы уйдут без цен и бюджета. Нужны с ценами — выберите ниже «Себе и другим».", systemImage: "lock")
                    .font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            } else if picked.contains(.smeta) && docEstimate != nil {
                Toggle("Смета без цен — для мастера", isOn: $withoutPrices)
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
            }
            MaketActionGroup {
                MaketActionRow(symbol: "doc.on.doc", title: "Открыть чертежи",
                               detail: "посмотреть листы перед выгрузкой, распечатать",
                               disabledReason: scopePlans.isEmpty ? "Нужна хотя бы одна комната" : nil,
                               palette: .teal) { openDrawings() }
            }
        }
    }

    /// Файлы для специалистов: собирает сервер, цена — на следующем листе до оплаты.
    private var paidSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                sectionTitle("Для специалистов · платно")
                Spacer(minLength: 6)
                Text("цену покажем до оплаты").font(.footnote).foregroundStyle(Theme.muted)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            VStack(spacing: 0) {
                server(.ifc, title: "Полная модель (IFC)", subtitle: "для ArchiCAD и Revit: ещё мебель и сантехника", symbol: "building.2")
                Divider().padding(.leading, 64)
                server(.step, title: "Для цеха и станков (STEP)", subtitle: "точная 3D‑форма помещения, например для заказа мебели",
                       symbol: "gearshape")
            }
            MWNote(text: paidNote)
        }
    }

    /// Кому это нужно и где взять бесплатную модель IFC. Уже переведено.
    private var paidNote: String {
        "Обычно это просит проектировщик или производство. Если не просили — вам хватит бесплатных файлов выше.".tr + " "
            + "Модель для архитектора (IFC) без мебели — бесплатно: «Открыть чертежи» → «Другие форматы».".tr
    }

    /// Просмотр листов: комната, из которой открыли, или весь объект.
    private func openDrawings() {
        if roomScope, let plan {
            let name = [store.projectDisplayName, plan.name].filter { !$0.isEmpty }.joined(separator: ". ")
            drawings = DrawingRequest(source: .room(plan, plan.proposals.last), name: name, address: store.passport.address,
                                      engineering: DrawingExport.engineering(store))
        } else {
            drawings = DrawingRequest.forObject(store)
        }
    }

    // MARK: Плитки и получатели

    /// Что внутри файла — строка под названием плитки. Уже переведено.
    private func subtitle(_ format: Format) -> String {
        switch format {
        case .smeta: return docEstimate == nil ? "работы и материалы по комнатам".tr : "по документам; можно без цен".tr
        case .csv: return "для Excel и Numbers".tr
        case .drawings: return "листы с размерами — распечатать или отдать мастеру".tr
        case .dxf: return "файл для проектировщика; не просили — берите PDF".tr
        case .model: return "для iPhone (USDZ) и 3D‑программ (GLB)".tr
        case .act: return "фото труб и проводов до закрытия стен".tr
        }
    }

    /// Плитка‑галочка: значок формата слева, кружок выбора справа — видно, что плитку можно отметить.
    private func tile(_ format: Format) -> some View {
        let on = picked.contains(format)
        let disabled = format != .smeta && format != .csv && format != .act && scopePlans.isEmpty
        return Button {
            Haptics.selection()
            if on { picked.remove(format) } else { picked.insert(format) }
            // Без «3D‑модели» ссылку не собрать — получатель возвращается на «Себе и другим».
            if on && format == .model && recipient == .link { recipient = .other }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top) {
                    Image(systemName: format.symbol).font(.subheadline.weight(.bold))
                        .foregroundStyle(on ? Theme.accentDeep : Theme.ink)
                        .frame(width: 36, height: 36)
                        .background(on ? Theme.panel : Theme.panelRaised, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    Spacer(minLength: 4)
                    Image(systemName: on ? "checkmark.circle.fill" : "circle")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(on ? Theme.accent : Theme.faint)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(format.title.tr).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                        .lineLimit(2).minimumScaleFactor(0.85).fixedSize(horizontal: false, vertical: true)
                    Text(subtitle(format)).font(.footnote).foregroundStyle(Theme.muted)
                        .lineLimit(3).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(on ? Theme.accentTint : Theme.panel, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(on ? Theme.accent : Theme.hairline, lineWidth: on ? 2 : 0.75))
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// IFC и STEP: собирает сервер за кредиты; цена и остаток — на следующем листе, до запуска.
    /// `title`, `subtitle` — русские ключи.
    private func server(_ format: CADExport.Format, title: String, subtitle: String, symbol: String) -> some View {
        let disabled = scopePlans.isEmpty
        return Button { Haptics.tap(); cad = format } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.title3).foregroundStyle(Theme.ink)
                    .frame(width: 48, height: 48).background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title.tr).font(.headline).foregroundStyle(Theme.ink).lineLimit(2).minimumScaleFactor(0.85)
                    Text(subtitle.tr).font(.subheadline).foregroundStyle(Theme.muted)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Text("платно").font(.subheadline.weight(.bold)).foregroundStyle(Theme.assistant)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Theme.assistantTint, in: MaketPlate())
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.faint)
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
    }

    private var recipients: some View {
        let hasModel = picked.contains(.model)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 14) {
                ForEach(store.projectTeam) { member in
                    person(member)
                }
                // Ссылка отдаёт только 3D‑модель: без отмеченной «3D‑модели» под кружком — что сделать.
                circle(.link, symbol: "link", title: "Ссылка на 3D",
                       subtitle: hasModel ? "откроется в браузере, 30 дней" : "сначала отметьте «3D‑модель»")
                    .disabled(!hasModel)
                    .opacity(hasModel ? 1 : 0.6)
                circle(.other, symbol: "square.and.arrow.up", title: "Себе и другим", subtitle: "в Файлы, почту, на печать")
            }
            .padding(.vertical, 4)
        }
    }

    private func person(_ member: ObjectTeamMember) -> some View {
        let on = recipient == .member(member.id)
        return Button { Haptics.selection(); recipient = .member(member.id) } label: {
            VStack(spacing: 4) {
                Text(String(member.name.prefix(1)).uppercased()).font(.title2.weight(.bold)).foregroundStyle(Theme.onAccent)
                    .frame(width: 60, height: 60)
                    .background(Theme.fill, in: MaketPlate())
                    .overlay(MaketPlate().strokeBorder(on ? Theme.accent : Color.clear, lineWidth: 3).padding(-5))
                    .overlay(alignment: .bottomTrailing) {
                        if on {
                            Image(systemName: "checkmark").font(.caption2.weight(.heavy)).foregroundStyle(Theme.onAccent)
                                .frame(width: 20, height: 20).background(Theme.fill, in: MaketPlate())
                                .overlay(MaketPlate().strokeBorder(Theme.panel, lineWidth: 2))
                        }
                    }
                Text(member.name).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink).lineLimit(1)
                Text(ContactRole(rawValue: member.role)?.title.tr ?? member.role).font(.footnote).foregroundStyle(Theme.muted).lineLimit(1)
            }
            .frame(width: 84)
        }
        .buttonStyle(PressScaleStyle(scale: 0.95))
        .padding(.top, 5)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func circle(_ value: Recipient, symbol: String, title: String, subtitle: String) -> some View {
        let on = recipient == value
        return Button { Haptics.selection(); recipient = value } label: {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
                    .frame(width: 60, height: 60)
                    .background(Theme.panelRaised, in: MaketPlate())
                    .overlay(MaketPlate().strokeBorder(on ? Theme.accent : Color.clear, lineWidth: 3).padding(-5))
                Text(title.tr).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.8)
                Text(subtitle.tr).font(.footnote).foregroundStyle(Theme.muted)
                    .lineLimit(2).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            .frame(width: 104)
        }
        .buttonStyle(PressScaleStyle(scale: 0.95))
        .padding(.top, 5)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// Низ листа: что уйдёт, кнопка с действием по получателю и строка «что дальше».
    private var bottomBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(countTitle).font(.headline).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.8)
                    Text("бесплатно").font(.subheadline).foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 6)
                Button { Haptics.tap(); Task { await send() } } label: {
                    HStack(spacing: 8) {
                        if busy { ProgressView().tint(Theme.onAccent) } else { Image(systemName: sendSymbol) }
                        Text(sendTitle).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .font(.headline).foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 22).frame(minHeight: 54)
                    .background(Theme.accentGradient, in: MaketPlate())
                    .shadow(color: Theme.cardShadow, radius: 10, x: 0, y: 6)
                }
                .buttonStyle(PressScaleStyle(scale: 0.96))
                .disabled(busy || picked.isEmpty)
            }
            Text(nextLine).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
        .background(Theme.background.opacity(0.96))
    }

    private var memberName: String {
        guard case .member(let id) = recipient else { return "" }
        return store.projectTeam.first { $0.id == id }?.name ?? ""
    }

    /// Уже переведено.
    private var countTitle: String {
        recipient == .link ? "Ссылка на 3D · 30 дней".tr : String(format: "Файлов: %lld".tr, picked.count)
    }

    private var sendSymbol: String {
        switch recipient {
        case .member: return "paperplane"
        case .link: return "link"
        case .other: return "arrow.down.doc"
        }
    }

    /// Уже переведено.
    private var sendTitle: String {
        switch recipient {
        case .member: return String(format: "Отправить: %@…".tr, memberName)
        case .link: return "Получить ссылку".tr
        case .other: return "Выгрузить".tr
        }
    }

    /// Что откроется после нажатия. Уже переведено.
    private var nextLine: String {
        switch recipient {
        case .member: return String(format: "Дальше выберите мессенджер — текст для %@ уже добавлен".tr, memberName)
        case .link: return "По ссылке откроется только 3D‑модель. Остальные файлы — через «Себе и другим»".tr
        case .other: return "Дальше выберите: сохранить в «Файлы», распечатать или отправить".tr
        }
    }

    // MARK: Файлы

    @MainActor private func send() async {
        busy = true
        error = nil
        defer { busy = false }
        var files: [URL] = []
        let name = roomScope ? (plan?.name.tr ?? store.projectDisplayName) : store.projectDisplayName
        for format in Format.allCases where picked.contains(format) {
            do {
                files += try await make(format, name: name)
            } catch {
                self.error = String(format: "%@: не получилось — %@".tr, format.title.tr, error.localizedDescription)
            }
        }
        guard !files.isEmpty else {
            if error == nil { error = "Нечего отправить: добавьте комнаты или выберите другой формат.".tr }
            return
        }
        if recipient == .link, let model = files.first(where: { $0.pathExtension.lowercased() == "usdz" }) {
            do {
                let link = try await ModelShare.upload(model: model, title: name, poster: nil)
                ContactActions.share([link])
            } catch {
                self.error = error.localizedDescription
            }
            return
        }
        var items: [Any] = files
        if case .member(let id) = recipient, let member = store.projectTeam.first(where: { $0.id == id }) {
            items.insert(String(format: "%@, файлы по объекту «%@».".tr, member.name, store.projectDisplayName), at: 0)
        }
        Haptics.success()
        ContactActions.share(items)
    }

    private var toMember: Bool { if case .member = recipient { return true } else { return false } }

    /// Комнаты объекта вне самой большой квартиры: их чертежи — отдельными файлами, а не молча пропущены.
    private func separate(_ plans: [FloorPlan], from apartment: Apartment) -> [FloorPlan] {
        let inside = Set(apartment.rooms.map(\.id))
        return plans.filter { !inside.contains($0.id) }
    }

    @MainActor private func make(_ format: Format, name: String) async throws -> [URL] {
        let plans = scopePlans
        switch format {
        case .smeta:
            if let result = docEstimate, let url = DocEstimateExport.pdf(result, showPrices: !hidesMoney) { return [url] }
            if let url = await ObjectKit.pdf(store: store, audience: hidesMoney ? .contractor : .owner, payments: !hidesMoney) { return [url] }
            return []
        case .csv:
            // Таблица — вся из цен: мастеру и «без цен» её не отдаём.
            if hidesMoney { throw ClaudeError.api("в таблице только цены и бюджет, а мастеру и «без цен» их не отправляем. Выберите «Смета PDF»".tr) }
            if let result = docEstimate, let url = DocEstimateExport.csv(result) { return [url] }
            let rows = store.budgetItems.filter(\.included).map { [$0.title.tr, CSVTable.number($0.planned), CSVTable.number($0.actual)] }
            return [CSVTable.write(name: "Бюджет".tr + " — " + store.projectDisplayName,
                                   header: ["Статья".tr, "План, ₽".tr, "Факт, ₽".tr], rows: rows)].compactMap { $0 }
        case .drawings:
            var urls: [URL] = []
            var single = plans
            let engineering = DrawingExport.engineering(store)
            if !roomScope, let apartment = apartment(plans) {
                if apartment.levels.count > 1 {
                    // Этажи — своими листами, а не друг на друге.
                    urls.append(try await DrawingsPDF.renderAsync(levels: apartment, house: store.objectKind == .house, projectName: store.projectDisplayName,
                                                                  engineering: engineering))
                } else {
                    urls.append(try await DrawingsPDF.renderAsync(apartment: ApartmentLayout(apartment), name: apartment.name,
                                                                  projectName: store.projectDisplayName, engineering: engineering))
                }
                single = separate(plans, from: apartment)
            }
            // Чертежи — вне главного потока, по комнате: экран не замирает, индикатор крутится.
            for plan in single {
                urls.append(try await DrawingsPDF.renderAsync(plan: plan, proposal: plan.proposals.last, projectName: store.projectDisplayName, engineering: engineering))
            }
            return urls
        case .dxf:
            var urls: [URL] = []
            var single = plans
            if !roomScope, let apartment = apartment(plans) {
                let levels = apartment.levels
                if levels.count > 1 {
                    for (index, level) in levels.enumerated() {
                        let title = apartment.name.tr + " · " + String(format: "Этаж %lld".tr, index + 1)
                        urls.append(try await PlanDXF.fileAsync(apartment: ApartmentLayout(apartment, level: level), name: title))
                    }
                } else {
                    urls.append(try await PlanDXF.fileAsync(apartment: ApartmentLayout(apartment), name: apartment.name))
                }
                single = separate(plans, from: apartment)
            }
            for plan in single {
                urls.append(try await PlanDXF.fileAsync(plan: plan, proposal: plan.proposals.last, room: RoomKind.detect(plan: plan, proposal: plan.proposals.last)))
            }
            return urls
        case .model:
            var out: [URL] = []
            for plan in plans {
                let scene = Room3DBuilder.scene(plan: plan, proposal: plan.proposals.last)
                let safe = plan.name.tr.replacingOccurrences(of: "/", with: "-")
                // Своя папка у файла: комнаты с одинаковым названием не затирают друг друга.
                let usdz = ExportFiles.url("\(safe.isEmpty ? "model" : safe).usdz")
                if scene.write(to: usdz, options: nil, delegate: nil, progressHandler: nil) { out.append(usdz) }
                out.append(try GLBExport.export(scene: scene, name: safe))
            }
            return out
        case .act:
            let photos = store.projectPhotos.filter { $0.hidden == true && (!roomScope || $0.roomID == planID) }
            guard let url = HiddenWorksAct.pdf(photos: photos, store: store, title: name) else { return [] }
            return [url]
        }
    }

    private func apartment(_ plans: [FloorPlan]) -> Apartment? {
        Apartment.group(plans).max { $0.rooms.count < $1.rooms.count }.flatMap { $0.rooms.count > 1 ? $0 : nil }
    }
}

// MARK: - Акт скрытых работ (PDF)

/// Акт освидетельствования скрытых работ: фото до закрытия с комнатой, стеной, датой и подписью; внизу — подписи сторон.
/// Всегда светлый — как на печати (цвета «бумаги» из Theme).
@MainActor enum HiddenWorksAct {
    static func pdf(photos: [ProjectPhoto], store: AppStore, title: String) -> URL? {
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let margin: CGFloat = 40
        let safe = title.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\("Акт скрытых работ".tr)-\(safe.isEmpty ? "объект" : safe).pdf")
        let ink = UIColor(Theme.paperInk), muted = UIColor(Theme.paperMuted), accent = UIColor(Theme.paperAccent)
        func attrs(_ size: CGFloat, _ weight: UIFont.Weight, _ color: UIColor) -> [NSAttributedString.Key: Any] {
            [.font: UIFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color]
        }
        let sorted = photos.sorted { $0.createdAt < $1.createdAt }
        let renderer = UIGraphicsPDFRenderer(bounds: page)
        do {
            try renderer.writePDF(to: url) { context in
                context.beginPage()
                var y = margin
                ("Акт освидетельствования скрытых работ".tr as NSString)
                    .draw(in: CGRect(x: margin, y: y, width: page.width - margin * 2, height: 50), withAttributes: attrs(20, .heavy, ink))
                y += 52
                let lines = [store.projectDisplayName, store.passport.address, Date().formatted(date: .long, time: .omitted)].filter { !$0.isEmpty }
                (lines.joined(separator: " · ") as NSString)
                    .draw(in: CGRect(x: margin, y: y, width: page.width - margin * 2, height: 20), withAttributes: attrs(11, .regular, muted))
                y += 30
                if sorted.isEmpty {
                    ("Фото скрытых работ пока нет. Снимайте трассы, гидроизоляцию и армирование до закрытия — они попадут в акт.".tr as NSString)
                        .draw(in: CGRect(x: margin, y: y, width: page.width - margin * 2, height: 60), withAttributes: attrs(12, .regular, ink))
                    y += 70
                }
                let cell = (page.width - margin * 2 - 16) / 2
                var column = 0
                for (index, photo) in sorted.enumerated() {
                    if y + cell * 0.75 + 46 > page.height - 120 && column == 0 {
                        context.beginPage()
                        y = margin
                    }
                    let x = margin + CGFloat(column) * (cell + 16)
                    let frame = CGRect(x: x, y: y, width: cell, height: cell * 0.75)
                    if let file = store.projectPhotoURL(photo), let image = UIImage(contentsOfFile: file.path) {
                        context.cgContext.saveGState()
                        UIBezierPath(roundedRect: frame, cornerRadius: 8).addClip()
                        let scale = max(frame.width / image.size.width, frame.height / image.size.height)
                        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                        image.draw(in: CGRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2, width: size.width, height: size.height))
                        context.cgContext.restoreGState()
                    }
                    let room = photo.roomID.flatMap { id in store.floorPlans.first { $0.id == id }?.name.tr }
                    let place = [room, photo.wall.map(MaketWalls.title)].compactMap { $0 }.joined(separator: " · ")
                    ("\(index + 1). " + (place.isEmpty ? "Объект".tr : place) as NSString)
                        .draw(in: CGRect(x: x, y: frame.maxY + 4, width: cell, height: 16), withAttributes: attrs(11, .bold, accent))
                    let caption = [photo.caption, photo.createdAt.formatted(date: .abbreviated, time: .shortened)].filter { !$0.isEmpty }.joined(separator: " · ")
                    (caption as NSString).draw(in: CGRect(x: x, y: frame.maxY + 20, width: cell, height: 24), withAttributes: attrs(9, .regular, muted))
                    column += 1
                    if column == 2 { column = 0; y = frame.maxY + 52 }
                }
                if column == 1 { y += cell * 0.75 + 52 }
                if y > page.height - 120 { context.beginPage(); y = margin }
                let sign = "Работы выполнены и приняты к закрытию.".tr + "\n\n" + "Прораб ____________________      Заказчик ____________________".tr
                (sign as NSString).draw(in: CGRect(x: margin, y: page.height - 110, width: page.width - margin * 2, height: 60), withAttributes: attrs(11, .regular, ink))
                (String(format: "Подготовлено в приложении «%@»".tr, Brand.name) as NSString)
                    .draw(in: CGRect(x: margin, y: page.height - 34, width: page.width - margin * 2, height: 14), withAttributes: attrs(8, .regular, muted))
            }
            return url
        } catch {
            return nil
        }
    }
}
