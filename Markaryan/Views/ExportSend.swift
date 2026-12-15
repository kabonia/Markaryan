import SwiftUI
import UIKit
import SceneKit

// MARK: - «Экспорт и отправка» — один лист вместо экспорта по разделам
// Комната или вся квартира; бесплатные форматы готовы сразу (смета PDF, таблица CSV, чертежи PDF, план DXF,
// 3D‑модель USDZ и GLB, акт скрытых работ PDF); IFC (BIM) и STEP — за кредиты, собирает сервер (цена до начала).
// Кому: команда объекта, ссылка на 3D, другое.

struct ExportSendSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    /// Комната, из которой открыли; nil — объект целиком.
    let planID: UUID?

    enum Scope: Hashable { case room, all }

    enum Format: String, CaseIterable, Identifiable {
        case smeta, csv, drawings, dxf, engineering, model, act
        var id: String { rawValue }

        /// Русские ключи.
        var title: String {
            switch self {
            case .smeta: return "Смета · PDF"
            case .csv: return "Таблица · CSV"
            case .drawings: return "Чертежи · PDF"
            case .dxf: return "План · DXF"
            case .engineering: return "Инженерные сети"
            case .model: return "3D‑модель"
            case .act: return "Акт · PDF"
            }
        }

        var symbol: String {
            switch self {
            case .smeta: return "doc.text"
            case .csv: return "tablecells"
            case .drawings: return "square.split.2x2"
            case .dxf: return "square.split.2x2"
            case .engineering: return "bolt.horizontal"
            case .model: return "cube"
            case .act: return "checkmark.seal"
            }
        }
    }

    enum Recipient: Hashable { case member(UUID), link, other }

    @State private var scope: Scope = .room
    @State private var picked: Set<Format> = [.smeta, .act]
    @State private var cad: CADExport.Format?
    @State private var chosenRecipient = false
    @State private var withoutPrices = false
    @State private var recipient: Recipient = .other
    @State private var busy = false
    @State private var error: String?

    private var plan: FloorPlan? { planID.flatMap { id in store.floorPlans.first { $0.id == id } } }
    private var roomScope: Bool { plan != nil && scope == .room }
    private var scopePlans: [FloorPlan] { roomScope ? plan.map { [$0] } ?? [] : store.floorPlans }

    /// Смета по документам, привязанная к объекту (последняя с готовым результатом).
    private var docEstimate: DocEstimateResult? {
        guard let object = store.activeProjectID else { return nil }
        for link in ObjectLinks.shared.items(in: object, kind: .docEstimate).sorted(by: { $0.addedAt > $1.addedAt }) {
            if let result = DocEstimateCenter.shared.result(link.itemID) { return result }
        }
        return nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    if let plan {
                        MaketSegments(selection: $scope, items: [(.room, plan.name.tr, nil), (.all, "Вся квартира", nil)])
                            .frame(maxWidth: .infinity)
                    }
                    Text("Бесплатно · готово сразу").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(Format.allCases) { format in tile(format) }
                    }
                    if picked.contains(.smeta) && docEstimate != nil {
                        Toggle("Смета без цен — для мастера", isOn: $withoutPrices).tint(Theme.accent)
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    }
                    HStack {
                        Text("За кредиты · соберём на сервере").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                        Spacer()
                        Text("цена до начала").font(.subheadline).foregroundStyle(Theme.muted)
                    }
                    VStack(spacing: 0) {
                        server(.ifc, subtitle: "модель для проектировщика", symbol: "cube.transparent")
                        Divider().padding(.leading, 64)
                        server(.step, subtitle: "для инженера и станков ЧПУ", symbol: "hexagon")
                    }
                    Text("Кому").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                    recipients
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
                Text("Экспорт и отправка").font(.title.weight(.heavy)).foregroundStyle(Theme.ink)
                Text(([plan?.name.tr, store.projectDisplayName].compactMap { $0 }).joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                    .frame(width: 44, height: 44).background(Theme.panelRaised, in: Circle())
            }
            .accessibilityLabel(Text("Закрыть"))
        }
    }

    private func subtitle(_ format: Format) -> String {
        switch format {
        case .smeta: return docEstimate == nil ? "комплект объекта".tr : "можно без цен".tr
        case .csv: return "для Excel".tr
        case .drawings: return "с размерами".tr
        case .dxf: return "для AutoCAD".tr
        case .engineering: return "ЭОМ, ВК, ОВ · PDF и DXF".tr
        case .model: return "USDZ, GLB"
        case .act: return "скрытые работы".tr
        }
    }

    private func tile(_ format: Format) -> some View {
        let on = picked.contains(format)
        let disabled = format != .smeta && format != .csv && format != .act && scopePlans.isEmpty
        return Button {
            Haptics.selection()
            if on { picked.remove(format) } else { picked.insert(format) }
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(on ? Theme.accent : Theme.panelRaised)
                    Image(systemName: on ? "checkmark" : format.symbol).font(.subheadline.weight(.bold))
                        .foregroundStyle(on ? Theme.onAccent : Theme.ink)
                }
                .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(format.title.tr).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.8)
                    Text(subtitle(format)).font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(on ? Theme.accentTint : Theme.panel, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(on ? Theme.accent : Theme.hairline, lineWidth: on ? 2 : 0.75))
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// IFC и STEP: собирает сервер за кредиты; цена и остаток — на следующем листе, до запуска.
    private func server(_ format: CADExport.Format, subtitle: String, symbol: String) -> some View {
        let disabled = scopePlans.isEmpty
        return Button { Haptics.tap(); cad = format } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.title3).foregroundStyle(Theme.ink)
                    .frame(width: 48, height: 48).background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(format.title).font(.headline).foregroundStyle(Theme.ink)
                    Text(subtitle.tr).font(.subheadline).foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 4)
                Text("кредиты").font(.subheadline.weight(.bold)).foregroundStyle(Theme.assistant)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Theme.assistantTint, in: Capsule())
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
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 14) {
                ForEach(store.projectTeam) { member in
                    person(member)
                }
                circle(.link, symbol: "link", title: "Ссылка", subtitle: "на 3D, 30 дней")
                    .disabled(!picked.contains(.model))
                    .opacity(picked.contains(.model) ? 1 : 0.4)
                circle(.other, symbol: "square.and.arrow.up", title: "Другое", subtitle: "почта, мессенджер")
            }
            .padding(.vertical, 4)
        }
    }

    private func person(_ member: ObjectTeamMember) -> some View {
        let on = recipient == .member(member.id)
        return Button { Haptics.selection(); recipient = .member(member.id) } label: {
            VStack(spacing: 4) {
                Text(String(member.name.prefix(1)).uppercased()).font(.title2.weight(.bold)).foregroundStyle(Color.white)
                    .frame(width: 60, height: 60)
                    .background(Theme.accent, in: Circle())
                    .overlay(Circle().strokeBorder(on ? Theme.accent : Color.clear, lineWidth: 3).padding(-5))
                    .overlay(alignment: .bottomTrailing) {
                        if on {
                            Image(systemName: "checkmark").font(.caption2.weight(.heavy)).foregroundStyle(Color.white)
                                .frame(width: 20, height: 20).background(Theme.accent, in: Circle())
                                .overlay(Circle().strokeBorder(Theme.panel, lineWidth: 2))
                        }
                    }
                Text(member.name).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink).lineLimit(1)
                Text(ContactRole(rawValue: member.role)?.title.tr ?? member.role).font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
            }
            .frame(width: 84)
        }
        .buttonStyle(PressScaleStyle(scale: 0.95))
        .padding(.top, 5)
    }

    private func circle(_ value: Recipient, symbol: String, title: String, subtitle: String) -> some View {
        let on = recipient == value
        return Button { Haptics.selection(); recipient = value } label: {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
                    .frame(width: 60, height: 60)
                    .background(Theme.panelRaised, in: Circle())
                    .overlay(Circle().strokeBorder(on ? Theme.accent : Color.clear, lineWidth: 3).padding(-5))
                Text(title.tr).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink).lineLimit(1)
                Text(subtitle.tr).font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
            }
            .frame(width: 96)
        }
        .buttonStyle(PressScaleStyle(scale: 0.95))
        .padding(.top, 5)
    }

    private var bottomBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(String(format: "Файлов: %lld".tr, picked.count)).font(.headline).foregroundStyle(Theme.ink)
                Text("бесплатно").font(.subheadline).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 6)
            Button { Task { await send() } } label: {
                HStack(spacing: 8) {
                    if busy { ProgressView().tint(Theme.onAccent) } else { Image(systemName: "paperplane") }
                    Text(sendTitle).lineLimit(1).minimumScaleFactor(0.8)
                }
                .font(.headline).foregroundStyle(Theme.onAccent)
                .padding(.horizontal, 22).frame(minHeight: 54)
                .background(Theme.accentGradient, in: Capsule())
                .shadow(color: Theme.accent.opacity(0.3), radius: 10, x: 0, y: 6)
            }
            .buttonStyle(PressScaleStyle(scale: 0.96))
            .disabled(busy || picked.isEmpty)
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
        .background(Theme.background.opacity(0.96))
    }

    private var sendTitle: String {
        switch recipient {
        case .member(let id):
            let name = store.projectTeam.first { $0.id == id }?.name ?? ""
            return String(format: "Отправить: %@".tr, name)
        case .link: return "Ссылка на 3D".tr
        case .other: return "Отправить".tr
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

    @MainActor private func make(_ format: Format, name: String) async throws -> [URL] {
        let plans = scopePlans
        switch format {
        case .smeta:
            if let result = docEstimate, let url = DocEstimateExport.pdf(result, showPrices: !withoutPrices) { return [url] }
            if let url = await ObjectKit.pdf(store: store) { return [url] }
            return []
        case .csv:
            if let result = docEstimate, let url = DocEstimateExport.csv(result) { return [url] }
            let rows = store.budgetItems.filter(\.included).map { [$0.title.tr, CSVTable.number($0.planned), CSVTable.number($0.actual)] }
            return [CSVTable.write(name: "Бюджет".tr + " — " + store.projectDisplayName,
                                   header: ["Статья".tr, "План, ₽".tr, "Факт, ₽".tr], rows: rows)].compactMap { $0 }
        case .drawings:
            if !roomScope, let apartment = apartment(plans) {
                return [try DrawingsPDF.render(apartment: ApartmentLayout(apartment), name: apartment.name, projectName: store.projectDisplayName)]
            }
            return try plans.map { try DrawingsPDF.render(plan: $0, proposal: $0.proposals.last, projectName: store.projectDisplayName) }
        case .dxf:
            if !roomScope, let apartment = apartment(plans) {
                return [try PlanDXF.file(apartment: ApartmentLayout(apartment), name: apartment.name)]
            }
            return try plans.map { try PlanDXF.file(plan: $0, proposal: $0.proposals.last, room: RoomKind.detect(plan: $0, proposal: $0.proposals.last)) }
        case .engineering:
            // Сети считаются на весь объект (щит, стояки и трассы общие), даже если лист открыли из комнаты.
            let saved = EngineeringSettings.load(store.activeProjectID)
            let input = EngineeringInput(plans: store.floorPlans, kind: store.objectKind, options: saved.options, edits: saved.edits)
            let result = await Task.detached(priority: .userInitiated) { Engineering.plan(input) }.value
            guard !result.isEmpty else { return [] }
            let title = store.projectDisplayName
            return [try EngineeringDrawings.pdf(result, title: title), try EngineeringDrawings.dxf(result, title: title)]
        case .model:
            var out: [URL] = []
            for plan in plans {
                let scene = Room3DBuilder.scene(plan: plan, proposal: plan.proposals.last)
                let safe = plan.name.tr.replacingOccurrences(of: "/", with: "-")
                let usdz = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe.isEmpty ? "model" : safe).usdz")
                try? FileManager.default.removeItem(at: usdz)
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
