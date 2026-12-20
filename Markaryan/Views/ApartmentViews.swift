import SwiftUI
import QuickLook

/// The whole apartment from above: every room where the scan saw it, partitions and doors once, room numbers.
struct ApartmentCanvas: View {
    let layout: ApartmentLayout
    var compact = false

    private let paper = Color(red: 0.97, green: 0.96, blue: 0.93)
    private let ink = Color(red: 0.13, green: 0.15, blue: 0.14)
    private let floorTint = Color(red: 0.93, green: 0.90, blue: 0.84)

    static func margin(compact: Bool) -> Double { compact ? 8 : 30 }

    var body: some View {
        let bodies = layout.wallBodies()
        let doorIDs = Set(layout.doors.map(\.door.id))
        return Canvas { context, size in
            let viewport = PlanViewport(bounds: layout.bounds, width: Double(size.width), height: Double(size.height), margin: Self.margin(compact: compact))
            func p(_ point: PlanPoint) -> CGPoint { let s = viewport.screen(point); return CGPoint(x: s.x, y: s.y) }
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(paper))
            for room in layout.rooms {
                var floor = Path()
                floor.addLines(room.plan.outline.map(p)); floor.closeSubpath()
                context.fill(floor, with: .color(floorTint))
            }
            var walls = Path()
            for piece in bodies.flatMap(\.pieces) { walls.addLines(piece.polygon.map(p)); walls.closeSubpath() }
            context.fill(walls, with: .color(ink))
            for gap in bodies.flatMap(\.gaps) {
                if gap.opening.kind == .window {
                    var glass = Path()
                    glass.move(to: p(gap.innerStart + gap.outward * (gap.thickness / 2)))
                    glass.addLine(to: p(gap.innerEnd + gap.outward * (gap.thickness / 2)))
                    context.stroke(glass, with: .color(Color(red: 0.25, green: 0.55, blue: 0.85)), lineWidth: compact ? 1 : 2)
                } else if gap.opening.kind == .door && !compact && doorIDs.contains(gap.opening.id) {
                    let hinge = gap.innerStart.distance(to: gap.opening.start) <= gap.innerEnd.distance(to: gap.opening.start) ? gap.innerStart : gap.innerEnd
                    let latch = hinge == gap.innerStart ? gap.innerEnd : gap.innerStart
                    var leaf = Path()
                    leaf.move(to: p(hinge)); leaf.addLine(to: p(hinge + gap.outward * -hinge.distance(to: latch)))
                    context.stroke(leaf, with: .color(Theme.paperAccent), lineWidth: 1.2)
                }
            }
            guard !compact else { return }
            for room in layout.rooms {
                let center = p(room.labelPoint)
                context.fill(Path(ellipseIn: CGRect(x: center.x - 11, y: center.y - 22, width: 22, height: 22)), with: .color(ink))
                context.draw(Text("\(room.number)").font(.system(size: 11, weight: .bold)).foregroundColor(paper), at: CGPoint(x: center.x, y: center.y - 11))
                context.draw(Text(room.name.tr).font(.system(size: 10, weight: .semibold)).foregroundColor(ink), at: CGPoint(x: center.x, y: center.y + 7))
                context.draw(Text(String(format: "%.1f м²", room.area).replacingOccurrences(of: ".", with: ",")).font(.system(size: 9).monospacedDigit()).foregroundColor(ink.opacity(0.75)), at: CGPoint(x: center.x, y: center.y + 20))
            }
        }
        .accessibilityLabel(accessibilitySummary)
    }

    /// «План квартиры: 1 комната, 12,5 квадратного метра» — русские формы по числу; на других языках — ключ каталога.
    private var accessibilitySummary: String {
        let count = layout.rooms.count
        let area = (layout.area * 10).rounded() / 10
        let areaText = CalculationEngine.format(area)
        guard AppLanguage.isRussian else {
            return String(format: "План квартиры: %lld комнат, %@ квадратных метров".tr, count, areaText)
        }
        let meters: String
        if !area.isFinite || area != area.rounded() {
            meters = "квадратного метра"
        } else {
            meters = ShoppingText.plural(Int(area), "квадратный метр", "квадратных метра", "квадратных метров")
        }
        return "План квартиры: \(count) \(ApartmentView.roomsWord(count)), \(areaText) \(meters)"
    }
}

/// An apartment in the list of plans.
struct ApartmentRow: View {
    @EnvironmentObject private var store: AppStore
    let apartment: Apartment

    var body: some View {
        HStack(spacing: 14) {
            ApartmentCanvas(layout: apartment.levels.count > 1 ? ApartmentLayout(apartment, level: apartment.levels[0]) : apartment.layout, compact: true)
                .frame(width: 96, height: 76).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
            VStack(alignment: .leading, spacing: 5) {
                Text(apartment.name.tr).font(.headline).foregroundStyle(Theme.ink)
                Text("\(apartment.rooms.count) \(ApartmentView.roomsWord(apartment.rooms.count)) · \(CalculationEngine.format((apartment.area * 10).rounded() / 10)) м²")
                    .font(.caption).foregroundStyle(Theme.muted)
                StatusTag(store.objectKind.wholeTitle, kind: .accent, icon: "square.grid.2x2")
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.faint)
        }
        .padding(12)
        .panelCard(Theme.Radius.card)
    }
}

/// The apartment: the plan of all rooms, the room schedule, drawings and DXF; a room opens its own plan screen.
struct ApartmentView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let apartmentID: UUID

    @State private var openRoom: UUID?
    @State private var modelURL: URL?
    @State private var drawingRequest: DrawingRequest?
    @State private var shareFile: SharedFile?
    @State private var error: String?
    @State private var showRename = false
    @State private var newName = ""
    @State private var confirmDelete = false
    @State private var confirmUngroup = false
    @State private var walk = false
    @State private var proStudio = false
    /// Этаж на плане (0 — первый); переключатель — когда этажей больше одного.
    @State private var level = 0

    private var apartment: Apartment? { store.apartments.first { $0.id == apartmentID } }

    /// Комнату — на другой этаж (новый этаж появляется сам).
    private func move(_ roomID: UUID, to newLevel: Int) {
        guard var plan = store.floorPlans.first(where: { $0.id == roomID }) else { return }
        plan.level = newLevel == 0 ? nil : newLevel
        store.savePlan(plan)
        level = newLevel
        Haptics.success()
        store.track("apartment_level_set")
    }

    static func roomsWord(_ count: Int) -> String {
        guard AppLanguage.isRussian else { return (count == 1 ? "комната" : "комнат").tr }
        let tens = count % 100, units = count % 10
        if (11...14).contains(tens) { return "комнат" }
        if units == 1 { return "комната" }
        if (2...4).contains(units) { return "комнаты" }
        return "комнат"
    }

    var body: some View {
        Group {
            if let apartment { content(apartment) }
            else { ContentUnavailableView("Квартира удалена", systemImage: "trash") }
        }
        .screenBackground(mesh: false)
        .navigationTitle(apartment?.name ?? store.objectKind.title.tr).helperScreen(apartment?.name ?? store.objectKind.title).featureIntro(.apartment)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { newName = apartment?.name ?? ""; showRename = true } label: { Label("Переименовать", systemImage: "pencil") }
                    Button { confirmUngroup = true } label: { Label("Разделить на отдельные комнаты", systemImage: "square.split.2x2") }
                    Divider()
                    Button(role: .destructive) { confirmDelete = true } label: { Label("Удалить квартиру", systemImage: "trash") }
                } label: { Label("Ещё", systemImage: "ellipsis.circle").labelStyle(.titleAndIcon) }
            }
        }
        .navigationDestination(item: $openRoom) { id in FloorPlanDetailView(planID: id) }
        .fullScreenCover(isPresented: $walk) {
            if let apartment {
                let levels = apartment.levels
                let current = levels.contains(level) ? level : (levels.first ?? 0)
                // Дом в несколько этажей — прогулка по всему дому с этого этажа (между этажами — по лестнице).
                WalkHouseView.any(apartment, level: levels.count > 1 ? current : nil)
            } else {
                // Квартиру убрали, пока прогулка открыта: закрываемся, а не белый экран без кнопок.
                Color.clear.onAppear { walk = false }
            }
        }
        .fullScreenCover(isPresented: $proStudio) { ProStudioScreen(apartmentID: apartmentID) }
        .sheet(item: $shareFile) { file in ActivityShareSheet(items: [file.url]) }
        .quickLookPreview($modelURL)
        .fullScreenCover(item: $drawingRequest) { request in DrawingSetView(source: request.source, objectName: request.name, address: request.address, engineering: request.engineering) }
        .alert("Название квартиры", isPresented: $showRename) {
            TextField("Например, квартира на Ленина", text: $newName)
            Button("Сохранить") { store.renameApartment(apartmentID, to: newName) }
            Button("Отмена", role: .cancel) {}
        }
        .confirmationDialog("Разделить квартиру? Комнаты останутся отдельными планами.", isPresented: $confirmUngroup, titleVisibility: .visible) {
            Button("Разделить") { store.ungroupApartment(apartmentID); dismiss() }
        }
        .confirmationDialog("Удалить квартиру со всеми комнатами и концепциями?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) { store.deleteApartment(apartmentID); dismiss() }
        } message: {
            Text("Оплаченное останется в «Профиль → История кредитов → Оплаченные».")
        }
    }

    private func content(_ apartment: Apartment) -> some View {
        let levels = apartment.levels
        let multi = levels.count > 1
        let current = levels.contains(level) ? level : (levels.first ?? 0)
        let layout = multi ? ApartmentLayout(apartment, level: current) : apartment.layout
        // Этаж ниже — бледно под планом, чтобы ставить лестницу и стены над стенами.
        let below = multi ? levels.last { $0 < current }.map { ApartmentLayout(apartment, level: $0) } : nil
        let floorTabs: [StudioTab<Int>] = levels.map { StudioTab($0, String(format: "Этаж %lld".tr, $0 + 1), "square.stack.3d.up") }
        let floor = Binding<Int>(get: { current }, set: { level = $0 })
        // Первая комната без дизайна — она и есть «что дальше».
        let next: FloorPlan? = apartment.rooms.first { $0.proposals.isEmpty }
        let stepIndex: Int = next == nil ? 2 : 1
        let stepHint: String = next == nil
            ? "пройдитесь по квартире. Смета — в каждой комнате, на шаге «Результат»."
            : "откройте комнату без дизайна и выберите стиль — ИИ расставит мебель и подберёт отделку."
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                StepsBar(steps: ["Комнаты", "Дизайн", "Прогулка", "Смета"], current: stepIndex, hint: stepHint)
                if multi {
                    StudioTabs(floorTabs, selection: floor)
                }
                GeometryReader { geo in
                    ZStack {
                        if let below { ApartmentCanvas(layout: below).opacity(0.18).allowsHitTesting(false) }
                        ApartmentCanvas(layout: layout)
                    }
                        .contentShape(Rectangle())
                        .onTapGesture { location in
                            let viewport = PlanViewport(bounds: layout.bounds, width: Double(geo.size.width), height: Double(geo.size.height), margin: ApartmentCanvas.margin(compact: false))
                            if let room = layout.room(at: viewport.plan(x: Double(location.x), y: Double(location.y))) {
                                Haptics.tap()
                                openRoom = room.id
                            }
                        }
                }
                .aspectRatio(max(0.7, min(1.8, layout.width / max(0.5, layout.depth))), contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
                .overlay(alignment: .bottomLeading) { planHint }
                .shadow(color: Theme.cardShadowTight, radius: 1, y: 1)
                .shadow(color: Theme.cardShadow, radius: 12, y: 8)
                // Одна кнопка в студию (раньше — ещё и карточка ниже с тем же действием).
                VStack(spacing: 6) {
                    PrimaryButton(title: "Открыть в студии", icon: "cube.transparent") { proStudio = true }
                    Text("Вся квартира в 3D: мебель, стены, отделка, свет и замеры — правьте сразу во всех комнатах.")
                        .font(.caption).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let next { nextRoomRow(next) }
                Button { Haptics.tap(); walk = true } label: {
                    WalkthroughHeroCard(subtitle: "Пройдитесь по всей квартире с новым дизайном — через двери, с мини‑картой. Видео прогулки — для Reels, Stories и объявления.")
                }
                .buttonStyle(PremiumCardPressStyle())
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    PlanStat(value: "\(CalculationEngine.format((layout.area * 10).rounded() / 10)) м²", title: "Площадь комнат")
                    PlanStat(value: "\(layout.rooms.count)", title: Self.roomsWord(layout.rooms.count).capitalized)
                }
                if let error { Label(error.tr, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.danger) }

                SectionHeader("Комнаты и площади").padding(.top, 4)
                ForEach(layout.rooms) { room in
                    HStack(spacing: 6) {
                        Button { Haptics.tap(); openRoom = room.id } label: {
                            HStack(spacing: 12) {
                                Text("\(room.number)").font(.subheadline.weight(.heavy)).foregroundStyle(Color.white)
                                    .frame(width: 36, height: 36)
                                    .background(IconPalette.cycle(room.number).gradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .shadow(color: IconPalette.cycle(room.number).deep.opacity(0.3), radius: 6, y: 3)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(room.name.tr).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                                    let concepts = room.plan.proposals.count
                                    Text(concepts == 0 ? "Дизайн ещё не создан" : "Концепций: \(concepts)").font(.caption)
                                        .foregroundStyle(concepts == 0 ? Theme.accent : Theme.muted)
                                }
                                Spacer(minLength: 8)
                                Text("\(CalculationEngine.format((room.area * 10).rounded() / 10)) м²").font(.subheadline).foregroundStyle(Theme.muted).monospacedDigit()
                                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.faint)
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .panelCard(18)
                        }
                        .buttonStyle(PremiumCardPressStyle())
                        .contextMenu {
                            Button { AssistantBus.shared.openStudio(planID: room.id, mode: .plan) } label: { Label("Открыть в студии", systemImage: "cube.transparent") }
                            Divider()
                            levelButtons(room.id, levels: levels, current: current)
                        }
                        // Перенос на другой этаж — видимой кнопкой «Этаж», не только долгим нажатием.
                        Menu {
                            Section("Перенести комнату") {
                                levelButtons(room.id, levels: levels, current: current)
                            }
                        } label: {
                            MaketToolLabel(symbol: "square.stack.3d.up", title: "Этаж", tone: .page)
                        }
                        .accessibilityLabel("Перенести комнату на другой этаж")
                    }
                }
                Text(multi ? "Кнопка «Этаж» у комнаты — перенести её на другой этаж. Лестница — в «Мебели» комнаты." : "Двухуровневая квартира или дом: кнопка «Этаж» у комнаты — «На новый этаж 2».")
                    .font(.caption).foregroundStyle(Theme.muted)

                HStack(spacing: 6) {
                    SectionHeader("Чертежи квартиры")
                    MaketInfoButton("DXF", text: "Файл чертежа для AutoCAD, nanoCAD и других программ проектирования: его откроет проектировщик или мастер. PDF — для печати и просмотра.")
                }
                .padding(.top, 8)
                Text("Общий план с перегородками, номерами и площадями комнат — лист А3 для печати. Листы каждой комнаты — в её разделе.")
                    .font(.caption).foregroundStyle(Theme.muted)
                HStack(spacing: 10) {
                    Button { openDrawings(layout, name: multi ? String(format: "%@, этаж %lld".tr, apartment.name, current + 1) : apartment.name) } label: { SecondaryActionLabel(title: "План PDF", icon: "doc.text.magnifyingglass") }
                    Button { shareDXF(layout, name: multi ? String(format: "%@, этаж %lld".tr, apartment.name, current + 1) : apartment.name) } label: { SecondaryActionLabel(title: "Файл DXF", icon: "square.and.arrow.up") }
                }
                .buttonStyle(PremiumPressStyle())
                InfoNote(text: "Комнаты сняты одним сканом и стоят на своих местах. Перегородки показаны по фактическому зазору между комнатами, наружные стены — условной толщины 150 мм.")
            }
            .padding(20)
        }
    }

    /// Пункты «На этаж N» и «На новый этаж N» для комнаты: в меню «Этаж» и в долгом нажатии.
    @ViewBuilder private func levelButtons(_ roomID: UUID, levels: [Int], current: Int) -> some View {
        // Этажи: двухуровневая квартира, дом, мансарда.
        ForEach(0...((levels.max() ?? 0) + 1), id: \.self) { target in
            if target != current {
                Button { move(roomID, to: target) } label: {
                    Label(target > (levels.max() ?? 0) ? String(format: "На новый этаж %lld".tr, target + 1) : String(format: "На этаж %lld".tr, target + 1),
                          systemImage: target > current ? "arrow.up.square" : "arrow.down.square")
                }
            }
        }
    }

    /// Подсказка прямо на плане: комнаты открываются касанием.
    private var planHint: some View {
        Label("Коснитесь комнаты — откроется её план и дизайн", systemImage: "hand.tap")
            .font(.caption2.weight(.semibold)).foregroundStyle(Color.white)
            .lineLimit(1).minimumScaleFactor(0.75)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .glassSurface(in: Capsule(), tone: .dark)
            .padding(10)
            .allowsHitTesting(false)
    }

    /// «Что дальше»: первая комната без дизайна — одним касанием к выбору стиля.
    private func nextRoomRow(_ room: FloorPlan) -> some View {
        let title: String = String(format: "Дальше: дизайн для «%@»".tr, room.name.tr)
        return Button { Haptics.tap(); openRoom = room.id } label: {
            AppTabRow(icon: "wand.and.stars", title: title, subtitle: "ИИ расставит мебель и подберёт отделку — около минуты")
        }
        .buttonStyle(PremiumCardPressStyle())
    }

    // Чертёж и DXF всей квартиры — вне главного потока: на многих комнатах экран замирал на время сборки.
    /// Комплект квартиры этажом, как на экране: планы, разрезы, полы, потолки, ЭОМ, ВК — в просмотре чертежей.
    private func openDrawings(_ layout: ApartmentLayout, name: String) {
        store.track("apartment_drawings")
        drawingRequest = DrawingRequest(source: .layout(layout, name), name: name, address: store.passport.address, engineering: DrawingExport.engineering(store))
    }

    private func shareDXF(_ layout: ApartmentLayout, name: String) {
        Task {
            do {
                let settings = DrawingExportSettings.load()
                let info = DrawingExport.info(object: name, address: store.passport.address, settings: settings)
                let engineering = DrawingExport.engineering(store)
                let url = try await Task.detached(priority: .userInitiated) {
                    try DrawingExport.write(project: DrawingProject(layout: layout, name: name, info: info, engineering: engineering), std: settings.resolvedStandard(),
                                            dxf: true).dxf ?? URL(fileURLWithPath: "/")
                }.value
                shareFile = SharedFile(url: url)
                store.track("apartment_dxf")
            } catch { self.error = "Не удалось сделать DXF: \(error.localizedDescription)" }
        }
    }
}
