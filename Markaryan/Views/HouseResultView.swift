import SwiftUI
import SceneKit
import ModelIO
import SceneKit.ModelIO

/// «Мои сканы дома»: статус обработки каждого скана на сервере; готовый — открывается макетом.
struct HouseScansView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var scans: [HouseScanUploader.Remote] = []
    @State private var error: String?
    @State private var loaded = false
    /// Сканы, которые были в обработке при прошлом опросе: стали готовы — сообщаем.
    @State private var waiting: Set<String> = []
    @State private var editing = false
    @State private var toDelete: HouseScanUploader.Remote?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if !loaded { ProgressView().frame(maxWidth: .infinity).padding(.top, 40) }
                    if loaded && scans.isEmpty && error == nil {
                        // Пустой список: что здесь будет и как это получить.
                        VStack(spacing: 10) {
                            GradientIconTile("house.lodge.fill", palette: .green, size: 60)
                            Text("Макетов дома пока нет").font(.title3.weight(.bold)).foregroundStyle(Theme.ink)
                                .multilineTextAlignment(.center)
                            Text("Обойдите дом с iPhone в разделе «Макет дома снаружи» — через пару минут здесь появится макет с размерами стен и крыши.")
                                .font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(22)
                        .frame(maxWidth: .infinity)
                        .softCard()
                    }
                    ForEach(scans) { scan in
                        HStack(spacing: 10) {
                            if editing {
                                Button { toDelete = scan } label: {
                                    Image(systemName: "minus.circle.fill").font(.title2).foregroundStyle(Theme.danger)
                                }
                                .accessibilityLabel("Удалить")
                            }
                            if scan.status == "ready", scan.result != nil, !editing {
                                NavigationLink { HouseResultView(scan: scan) } label: { HouseScanRow(scan: scan) }
                                    .buttonStyle(PremiumCardPressStyle())
                            } else {
                                HouseScanRow(scan: scan)
                            }
                        }
                        .contextMenu {
                            Button(role: .destructive) { toDelete = scan } label: { Label("Удалить макет", systemImage: "trash") }
                        }
                    }
                    if let error {
                        // Ошибка простыми словами и что делать.
                        VStack(alignment: .leading, spacing: 4) {
                            Label("Не получилось загрузить макеты", systemImage: "exclamationmark.triangle")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger)
                            Text(error.tr).font(.footnote).foregroundStyle(Theme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("Проверьте интернет и потяните список вниз, чтобы попробовать ещё раз.")
                                .font(.footnote).foregroundStyle(Theme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .softCard(radius: 18)
                    }
                }
                .padding(20)
                .readableWidth()
            }
            .screenBackground(mesh: false)
            .navigationTitle("Мои макеты дома")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !scans.isEmpty { Button(editing ? "Готово" : "Изменить") { withAnimation { editing.toggle() } } }
                }
                ToolbarItem(placement: .topBarTrailing) { Button("Закрыть") { dismiss() } }
            }
            .confirmationDialog("Удалить макет дома? Размеры и 3D‑модель удалятся с сервера.", isPresented: Binding(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } }), titleVisibility: .visible) {
                Button("Удалить", role: .destructive) { if let scan = toDelete { Task { await delete(scan) } } }
                Button("Отмена", role: .cancel) { toDelete = nil }
            } message: {
                Text("Оплаченный макет останется в «Профиль → История кредитов → Оплаченные».")
            }
            .refreshable { await refresh() }
            .task {
                BackgroundAI.askForNotificationsOnce()
                // Пока экран открыт — обновляем каждые 10 с, если что-то в обработке.
                while !Task.isCancelled {
                    await refresh()
                    let busy = scans.contains { $0.status == "queued" || $0.status == "processing" }
                    try? await Task.sleep(for: .seconds(busy ? 10 : 60))
                }
            }
        }
    }

    private func delete(_ scan: HouseScanUploader.Remote) async {
        toDelete = nil
        guard let uploader = HouseScanUploader() else { return }
        withAnimation { scans.removeAll { $0.id == scan.id } }
        // Оплаченный макет — в «Оплаченные»: 3D‑модель (скачается, если её ещё нет на iPhone) и размеры.
        if scan.hasModel { _ = try? await uploader.model(scan.id) }
        DataDeletionCenter.archiveHouseScan(id: scan.id, result: scan.result)
        do {
            try await uploader.delete(scan.id)
            DataLedger.hide(.houseScan, key: scan.id)
            ObjectLinks.shared.unlink(.houseScan, id: scan.id)
            DataDeletionCenter.announce()
            Haptics.success()
        } catch {
            self.error = error.localizedDescription
            await refresh()
        }
    }

    private func refresh() async {
        guard let uploader = HouseScanUploader() else { error = "Сервис макетов сейчас недоступен."; loaded = true; return }
        do {
            let fresh = try await uploader.list()
            for scan in fresh where waiting.contains(scan.id) && scan.status == "ready" {
                Haptics.success()
                BackgroundAI.notify(title: "Макет дома готов", body: "Откройте «Мои макеты дома», чтобы посмотреть размеры и 3D‑модель.")
            }
            waiting = Set(fresh.filter { $0.status == "queued" || $0.status == "processing" }.map(\.id))
            let hidden = DataLedger.hiddenKeys(.houseScan)
            scans = fresh.filter { !hidden.contains($0.id) }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        loaded = true
    }
}

struct HouseScanRow: View {
    let scan: HouseScanUploader.Remote

    private var date: String {
        guard let raw = scan.createdAt, let date = ISO8601DateFormatter.withFraction.date(from: raw) ?? ISO8601DateFormatter().date(from: raw) else { return "Скан".tr }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    private var statusText: String {
        switch scan.status {
        case "uploading": return "Загрузка не закончена — откройте «Макет дома снаружи» и нажмите «Отправить»"
        case "queued": return scan.queuePosition.map { $0 > 1 ? String(format: "В очереди: %lld".tr, $0) : "Скоро начнём" } ?? "В очереди"
        case "processing": return scan.message ?? "Обрабатываем…"
        case "ready":
            if let w = scan.result?.footprint?.gableWidth?.value, let l = scan.result?.footprint?.length?.value {
                return String(localized: "Готово · \(Units.length(w)) × \(Units.length(l))")
            }
            return "Готово"
        case "failed": return scan.message ?? "Не получилось"
        default: return scan.message ?? scan.status
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            GradientIconTile(scan.status == "ready" ? "house.lodge.fill" : scan.status == "failed" ? "exclamationmark.triangle.fill" : "hourglass",
                             palette: scan.status == "ready" ? .green : scan.status == "failed" ? .pink : .amber, size: 44)
            VStack(alignment: .leading, spacing: 4) {
                Text(date).font(.cardTitleSmall).foregroundStyle(Theme.ink)
                Text(statusText.tr).font(.caption).foregroundStyle(Theme.muted).multilineTextAlignment(.leading)
                if scan.status == "processing", let p = scan.progress { ProgressView(value: p).tint(Theme.accent) }
            }
            Spacer(minLength: 0)
            if scan.status == "ready" { Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(Theme.faint) }
        }
        .padding(14).softCard(radius: Theme.Radius.card)
    }
}

extension ISO8601DateFormatter {
    static let withFraction: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
}

/// Макет дома: 3D‑модель, размеры с метками достоверности, крыша, площади для сметы, проверка по участку.
struct HouseResultView: View {
    @EnvironmentObject private var store: AppStore
    let scan: HouseScanUploader.Remote
    @State private var modelURL: URL?
    @State private var modelError: String?
    /// Единицы: м или футы (по стране iPhone, можно переключить).
    @State private var imperial = Units.imperial
    @State private var snapshotter = SceneSnapshotter()
    @State private var proStudio = false
    /// Какая карточка цифр открыта: 0 — размеры, 1 — крыша, 2 — проёмы, 3 — площади.
    @State private var section = 0
    /// Плитка «Двойник» в сетке действий открывает двойник дома.
    @State private var openTwin = false

    private var result: HouseResult { scan.result ?? HouseResult() }
    private var unitTitle: String { imperial ? "Футы" : "Метры" }

    /// Вкладки цифр обмера; «Проёмы» — только когда окна и двери найдены.
    private var sectionTabs: [StudioTab<Int>] {
        var tabs: [StudioTab<Int>] = [StudioTab(0, "Размеры", "ruler"), StudioTab(1, "Крыша", "triangle")]
        if !(result.openings ?? []).isEmpty { tabs.append(StudioTab(2, "Проёмы", "window.vertical.closed")) }
        tabs.append(StudioTab(3, "Площади", "square.dashed"))
        return tabs
    }

    @ViewBuilder private var sectionContent: some View {
        switch section {
        case 0: dimensions
        case 1: roof
        case 2: openings
        default: areas
        }
    }

    /// Что делать с макетом дальше: двойник, студия, смета и картинка, сохранение в проект.
    @ViewBuilder private var nextBlock: some View {
        SectionTitle(eyebrow: "Что дальше", title: "Двойник, студия и смета").padding(.top, 6).id("next")
        NavigationLink { HouseTwinEntry(result: result) } label: { HouseTwinCard() }
            .buttonStyle(PremiumCardPressStyle())
        Button { Haptics.tap(); proStudio = true } label: { ProStudioCard(subtitle: "Дом снаружи: фасад, кровля, окна, забор, участок и солнце по часам — и фотореализм этого вида.") }
            .buttonStyle(PremiumCardPressStyle())
            .fullScreenCover(isPresented: $proStudio) { ProStudioScreen(house: result, startOutside: true) }
        HouseNextSteps(result: result, snapshotter: snapshotter, hasModel: scan.hasModel, imperial: imperial)
        SaveToObjectButton(kind: .houseScan, id: scan.id, title: "Макет дома снаружи",
                           subtitle: result.footprintArea.map { "Пятно застройки \(Units.area($0))" })
    }

    /// Цифры обмера — по вкладкам, а не четырьмя карточками подряд.
    @ViewBuilder private var measuresBlock: some View {
        SectionTitle(eyebrow: "Из скана", title: "Размеры дома").padding(.top, 6).id("measures")
        PillSegmented(selection: $section.animation(.spring(response: 0.4, dampingFraction: 0.86)),
                      segments: sectionTabs.map { PillSegment($0.title, value: $0.value, icon: $0.icon) }, style: .neutral)
        sectionContent
            .transition(.opacity.combined(with: .move(edge: .bottom)))
            .id(section)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(Array((result.warnings ?? []).enumerated()), id: \.offset) { _, warning in
                        if let text = warning.text {
                            Label(text.tr, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(Theme.Day.ink)
                                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color(red: 1, green: 0.96, blue: 0.86), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                    }
                    header.appearStagger(index: 0)
                    model.appearStagger(index: 1)
                    statsRow.appearStagger(index: 2)
                    actionsGrid(proxy).appearStagger(index: 3)
                    StepsBar(steps: ["Обход", "Макет", "3D и рендер", "Смета"], current: 1,
                             hint: "Проверьте размеры, затем откройте двойник дома или посчитайте смету.")
                    FeatureGuideCard(.houseResult)
                    nextBlock
                    // Перерисовать цифры в новых единицах; смета и картинка выше остаются.
                    VStack(alignment: .leading, spacing: 18) { measuresBlock }.id(imperial)
                    parcel
                    quality
                }
                .padding(20)
                .readableWidth()
            }
        }
        .screenBackground()
        .navigationDestination(isPresented: $openTwin) { HouseTwinEntry(result: result) }
        .navigationTitle("Макет дома")
        .featureIntro(.houseResult)
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadModel() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { imperial.toggle(); Units.imperial = imperial } label: {
                    Label(unitTitle.tr, systemImage: "arrow.left.arrow.right").labelStyle(.titleAndIcon)
                }
                .font(.subheadline.weight(.semibold))
                .accessibilityHint(Text("Переключить метры и футы"))
            }
        }
    }

    // MARK: 3D

    private var model: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous)
        return ZStack {
            shape.fill(LinearGradient(colors: [Color(red: 0.93, green: 0.96, blue: 1), Theme.panel], startPoint: .top, endPoint: .bottom))
            if let modelURL {
                HouseModelView(url: modelURL, snapshotter: snapshotter).clipShape(shape)
                    .transition(.opacity)
            } else if let modelError {
                VStack(spacing: 10) {
                    GradientIconTile("cube.transparent", palette: .slate, size: 52)
                    Text(modelError.tr).font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                }
                .padding()
            } else {
                VStack(spacing: 10) {
                    GradientIconTile("cube.fill", palette: .teal, size: 52).shimmer()
                    ProgressView().tint(Theme.accent)
                }
            }
        }
        .frame(height: 320)
        .animation(.easeInOut(duration: 0.35), value: modelURL)
        .softCard(radius: Theme.Radius.hero, raised: true)
        .overlay(alignment: .bottomLeading) {
            // Подсказка жестов — только когда модель на экране.
            if modelURL != nil {
                Label("Крутите пальцем, щипок — масштаб", systemImage: "hand.draw")
                    .font(.caption2.weight(.semibold)).foregroundStyle(Theme.ink)
                    .padding(.horizontal, 12).padding(.vertical, 7).glassSurface(in: Capsule()).padding(12)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .topLeading) {
            if modelURL != nil { StatusTag("3D‑модель", kind: .accent, icon: "cube.fill").padding(12).allowsHitTesting(false) }
        }
    }

    // MARK: Шапка, цифры, действия

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            KickerLabel("Макет дома снаружи", icon: "house.lodge.fill")
            Text(result.shapeTitle.map { "\($0.tr) дом" } ?? "Макет дома".tr).screenTitleStyle()
            Text(result.roofTitle.tr).captionStyle()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Три главные цифры обмера крупно.
    private var statsRow: some View {
        LazyVGrid(columns: AdaptiveGrid.stats, spacing: 10) {
            HouseStatTile(symbol: "square.dashed", palette: .green, value: result.footprintArea.map { Units.area($0) } ?? "—", title: "Пятно застройки")
            HouseStatTile(symbol: "triangle.fill", palette: .orange, value: result.roofArea.map { Units.area($0) } ?? "—", title: "Кровля")
            HouseStatTile(symbol: "arrow.up.and.down", palette: .blue, value: result.eaveHeight?.value.map { Units.length($0) } ?? "—", title: "Высота до карниза")
        }
    }

    /// Быстрые действия с объёмными плитками.
    private func actionsGrid(_ proxy: ScrollViewProxy) -> some View {
        LazyVGrid(columns: AdaptiveGrid.quad, spacing: 10) {
            IconTileButton("Двойник", symbol: "house.fill", palette: .teal, caption: "3D‑копия дома", featured: true) { openTwin = true }
            IconTileButton("Студия", symbol: "cube.transparent.fill", palette: .violet, caption: "фасад и кровля") { proStudio = true }
            IconTileButton("Размеры", symbol: "ruler.fill", palette: .blue, caption: "все цифры") {
                section = 0
                withAnimation(.spring(response: 0.45, dampingFraction: 0.9)) { proxy.scrollTo("measures", anchor: .top) }
            }
            IconTileButton("Смета", symbol: "rublesign.circle.fill", palette: .amber, caption: "материалы и цена") {
                withAnimation(.spring(response: 0.45, dampingFraction: 0.9)) { proxy.scrollTo("next", anchor: .top) }
            }
        }
    }

    private func loadModel() async {
        guard scan.hasModel, let uploader = HouseScanUploader() else { modelError = "3D‑модели нет — только размеры."; return }
        do { modelURL = try await uploader.model(scan.id) } catch { modelError = error.localizedDescription }
    }

    // MARK: Размеры

    private var dimensions: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("РАЗМЕРЫ").font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(Theme.muted)
            if let shape = result.shapeTitle, let sides = result.footprint?.polygon?.sides {
                Text("\(shape.tr) дом: стороны \(sides.map { Units.length($0) }.joined(separator: " · "))")
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
            MeasureRow(title: result.roof?.type == "gable" ? "Ширина торца" : "Ширина дома", measure: result.footprint?.gableWidth, unit: "м")
            MeasureRow(title: "Длина дома", measure: result.footprint?.length, unit: "м")
            MeasureRow(title: "Высота до карниза", measure: result.eaveHeight, unit: "м")
            if let control = result.control, let tape = control.tape, let delta = control.deltaCm {
                HStack {
                    Image(systemName: abs(delta) <= 3 ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(abs(delta) <= 3 ? Theme.success : Theme.gold)
                    Text("Рулетка \(Units.length(tape)) — макет \(Units.delta(cm: delta))")
                        .font(.footnote)
                }
            }
            if let side = result.blockedSide, let tape = side.tape, let delta = side.deltaCm {
                HStack {
                    Image(systemName: abs(delta) <= 5 ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(abs(delta) <= 5 ? Theme.success : Theme.gold)
                    Text("Недоступная сторона: введено \(Units.length(tape)) — достроено \(Units.delta(cm: delta))")
                        .font(.footnote)
                }
            }
            HStack(spacing: 14) {
                Legend(color: Theme.success, text: "измерено")
                Legend(color: Theme.gold, text: "по фото")
                Legend(color: Theme.muted, text: "предположение")
            }
            .padding(.top, 2)
        }
        .padding(18).softCard()
    }

    // MARK: Крыша

    private var roof: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("КРЫША").font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(Theme.muted)
            Text(result.roofTitle.tr).font(.title3.weight(.heavy)).foregroundStyle(Theme.ink)
            Text("Входит в этот макет: высота и уклон — по стенам и фото обхода, кровля и детали — по снимкам крыши.")
                .font(.footnote).foregroundStyle(Theme.muted)
            MeasureRow(title: "Высота конька", measure: result.roof?.ridgeHeight, unit: "м")
            MeasureRow(title: "Уклон", measure: result.roof?.pitchDeg, unit: "°", digits: 1)
            if let left = result.roof?.pitchLeftDeg, let right = result.roof?.pitchRightDeg, result.roof?.symmetric == false {
                Text("Скаты разные: \(ParcelRules.format(left, digits: 1))° и \(ParcelRules.format(right, digits: 1))°").font(.footnote).foregroundStyle(Theme.muted)
            }
            if result.hasOverhangs {
                MeasureRow(title: "Свес по карнизу", measure: result.roof?.overhangEave, unit: "м")
                MeasureRow(title: "Свес по фронтону", measure: result.roof?.overhangGable, unit: "м")
            }
            if let a = result.roofArea { infoLine(result.hasOverhangs ? "Площадь кровли (со свесами)" : "Площадь кровли", Units.area(a)) }
            if let photo = result.roof?.byPhoto {
                if let covering = photo.covering, !covering.isEmpty { infoLine("Кровля", covering) }
                if let color = photo.color, !color.isEmpty { infoLine("Цвет", color) }
                let details = (photo.details ?? []).compactMap { d -> String? in
                    guard let ru = d.ru, !ru.isEmpty else { return nil }
                    let count = (d.count ?? 0) > 1 ? " ×\(Int(d.count ?? 0))" : ""
                    return d.seen == false ? "\(ru)\(count) (" + "предположение".tr + ")" : "\(ru)\(count)"
                }
                if !details.isEmpty { infoLine("На крыше", details.joined(separator: ", ")) }
                if let hidden = photo.hidden, !hidden.isEmpty { infoLine("Не попало в кадр", hidden.joined(separator: "; ")) }
            }
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    // MARK: Окна и двери

    @ViewBuilder private var openings: some View {
        let list = result.openings ?? []
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("ОКНА И ДВЕРИ").font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(Theme.muted)
                if let s = result.openingsSummary {
                    Text("Окон: \(s.windows ?? 0) · дверей: \(s.doors ?? 0) · площадь проёмов \(Units.area(s.area ?? 0))")
                        .font(.subheadline.weight(.semibold))
                }
                ForEach(list) { o in
                    HStack {
                        Circle().fill(o.source == "photo" ? Theme.gold : Theme.muted).frame(width: 8, height: 8)
                        Text(o.title.tr).font(.footnote)
                        Spacer()
                        Text("\(Units.length(o.width ?? 0)) × \(Units.length(o.height ?? 0))")
                            .font(.footnote.weight(.semibold).monospacedDigit())
                        if let sill = o.sill, sill > 0.15 {
                            Text("низ \(Units.length(sill))").font(.caption2).foregroundStyle(Theme.muted)
                        }
                    }
                }
                Text("Размеры — по фото и стенам, снятым iPhone Pro (±2–3 см). Окно, отмеченное на одном фото, — с серой меткой: проверьте рулеткой.")
                    .font(.caption).foregroundStyle(Theme.muted)
            }
            .padding(18).frame(maxWidth: .infinity, alignment: .leading).softCard()
        }
    }

    // MARK: Площади для сметы

    private var areas: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("ПЛОЩАДИ ДЛЯ СМЕТЫ").font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(Theme.muted)
            if let a = result.footprintArea { infoLine("Пятно застройки", Units.area(a)) }
            if let p = result.perimeter { infoLine("Периметр (отмостка, цоколь)", Units.run(p)) }
            if let a = result.roofArea { infoLine(result.hasOverhangs ? "Кровля (со свесами)" : "Кровля (без свесов)", Units.area(a)) }
            if let a = result.facadeArea { infoLine("Фасады всего", Units.area(a)) }
            if !(result.openings ?? []).isEmpty, let a = result.facadeNetArea { infoLine("Фасады без окон и дверей", Units.area(a)) }
            if let g = result.gutterLength { infoLine("Водосточный жёлоб", Units.run(g)) }
            if let facade = result.roof?.byPhoto?.facade, !facade.isEmpty { infoLine("Стены сейчас", facade) }
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    // MARK: Участок

    @ViewBuilder private var parcel: some View {
        if let stored = ParcelStore.load(store.activeProjectID), let building = result.siteBuilding(parcel: stored) {
            VStack(alignment: .leading, spacing: 10) {
                Text("УЧАСТОК \(stored.cadNumber)").font(.caption.weight(.bold)).tracking(1.2).foregroundStyle(Theme.muted)
                ForEach(ParcelRules.check(parcel: stored, buildings: [building])) { FindingRow(finding: $0) }
                Text("Предварительно: дом поставлен на карту по GPS и компасу (±5–15 м). Точная привязка — по двум углам участка, на этапе «Участок».")
                    .font(.caption).foregroundStyle(Theme.muted)
            }
        }
    }

    private var quality: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let q = result.quality {
                Text("Кадров с лидаром: \(q.framesWithDepth ?? 0) из \(q.frames ?? 0); смазанных отброшено: \(q.rejectedBlurry ?? 0); обработка \(Int(q.seconds ?? 0)) с.")
                    .font(.caption2).foregroundStyle(Theme.muted)
            }
        }
    }

    private func infoLine(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(title.tr).font(.footnote).foregroundStyle(Theme.muted)
            Spacer(minLength: 12)
            Text(value).font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink).multilineTextAlignment(.trailing)
        }
    }
}

struct MeasureRow: View {
    let title: String
    let measure: HouseMeasure?
    let unit: String
    var digits = 2

    private var color: Color {
        switch measure?.trust ?? 2 {
        case 0: return Theme.success
        case 1: return Theme.gold
        default: return Theme.muted
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(title.tr).font(.subheadline).foregroundStyle(Theme.ink)
                Spacer()
                if let value = measure?.value {
                    Text(unit == "м" ? Units.length(value, digits: digits) : "\(ParcelRules.format(value, digits: digits))\(unit)").font(.subheadline.weight(.semibold).monospacedDigit())
                    if let sigma = measure?.sigma, unit == "м" {
                        Text(Units.tolerance(sigma)).font(.caption2).foregroundStyle(Theme.muted)
                    }
                } else {
                    Text("—").foregroundStyle(Theme.muted)
                }
            }
            if let measure, measure.value != nil {
                Text(measure.note.map { "\(measure.sourceTitle): \($0)" } ?? measure.sourceTitle).font(.caption2).foregroundStyle(Theme.muted).padding(.leading, 16)
            }
        }
    }
}

/// Плитка цифры обмера: объёмная иконка, крупное значение, подпись.
private struct HouseStatTile: View {
    let symbol: String
    let palette: IconPalette
    let value: String
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GradientIconTile(symbol, palette: palette, size: 34)
            Text(value).font(.system(.headline, weight: .heavy)).monospacedDigit().foregroundStyle(Theme.ink)
                .lineLimit(1).minimumScaleFactor(0.7)
                .contentTransition(.numericText())
            Text(title.tr).font(.captionSmall).foregroundStyle(Theme.muted).lineLimit(2)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .softCard(radius: 20)
    }
}

struct Legend: View {
    let color: Color
    let text: String
    var body: some View {
        HStack(spacing: 5) { Circle().fill(color).frame(width: 7, height: 7); Text(text.tr).font(.caption2).foregroundStyle(Theme.muted) }
    }
}

/// 3D‑модель дома (OBJ из обработчика) в SceneKit: вращение и масштаб пальцами.
struct HouseModelView: UIViewRepresentable {
    let url: URL
    var snapshotter: SceneSnapshotter? = nil

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = .clear
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = true
        view.antialiasingMode = .multisampling4X
        snapshotter?.view = view
        // Модель 5–10 МБ разбирается не на главном потоке: экран не замирает, пока она открывается.
        let url = url
        DispatchQueue.global(qos: .userInitiated).async {
            let (scene, camera) = Self.scene(from: url)
            // Изменения SceneKit — применить здесь, до показа: иначе он дописывает их в своём потоке, когда модель уже рисуется.
            SCNTransaction.flush()
            DispatchQueue.main.async {
                view.scene = scene
                view.pointOfView = camera
            }
        }
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {}

    nonisolated static func scene(from url: URL) -> (SCNScene, SCNNode) {
        let asset = MDLAsset(url: url)
        let scene = SCNScene(mdlAsset: asset)
        let material = SCNMaterial()
        material.diffuse.contents = UIColor(red: 0.90, green: 0.87, blue: 0.80, alpha: 1)
        material.lightingModel = .physicallyBased
        material.roughness.contents = 0.85
        material.isDoubleSided = true
        scene.rootNode.enumerateChildNodes { node, _ in node.geometry?.materials = [material] }
        // Камера — по габаритам модели, сбоку и сверху (ARKit: y — вверх).
        let (low, high) = scene.rootNode.boundingBox
        let center = SCNVector3((low.x + high.x) / 2, (low.y + high.y) / 2, (low.z + high.z) / 2)
        let size = max(high.x - low.x, high.z - low.z, high.y - low.y, 1)
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.zFar = Double(size * 20)
        camera.position = SCNVector3(center.x + size * 0.9, center.y + size * 0.7, center.z + size * 0.9)
        camera.look(at: center)
        scene.rootNode.addChildNode(camera)
        return (scene, camera)
    }
}
