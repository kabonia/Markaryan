import SwiftUI
import AVFoundation
import UIKit

// «Посчитать штуки»: ИИ ставит метки на снимок, человек поправляет касанием, приложение переводит штуки в тонны, метры и кубы.
// Что считаем и формат — Core/PhotoCount.swift; съёмка, платный счёт и сохранение — Core/PhotoCount+App.swift: счёт живёт дольше
// экрана и лежит в «Прошлых счетах» и в «Фото и файлах».

// MARK: - Экран

struct PhotoCountView: View {
    /// Счёт на экране: новый или открытый из списка.
    @MainActor private final class Holder: ObservableObject {
        @Published var session: CountSession
        init(_ open: UUID?) { session = open.flatMap(CountSession.open) ?? CountSession() }
    }
    @StateObject private var holder: Holder

    init(open: UUID? = nil) { _holder = StateObject(wrappedValue: Holder(open)) }

    var body: some View {
        CountScreen(session: holder.session) { id in holder.session = CountSession.open(id) ?? CountSession() }
            .id(ObjectIdentifier(holder.session))
            .pageTitle("Посчитать штуки")
            .helperScreen("Посчитать штуки")
            .hidesFloatingTabBar()
    }
}

private struct CountScreen: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject var session: CountSession
    /// Открыть счёт из списка.
    let show: (UUID) -> Void
    @ObservedObject private var billing = BillingCenter.shared
    @Environment(\.openPlace) private var open

    @State private var camera = false
    @State private var source: PhotoSource?
    /// Фото из галереи ждут кнопки с ценой.
    @State private var pending: [UIImage] = []
    @State private var report: PhotoQuality.Report?
    @State private var checking = false
    @State private var share: ShareBundle?
    @State private var sending = false
    @State private var again: UUID?
    @State private var past: [PhotoCountRecord] = []
    /// Снятая накладная: выбрали другой размер — тонны и метры из неё переводятся в штуки заново.
    @State private var paper: Waybill?
    @FocusState private var typing: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !pending.isEmpty || checking { queue }
                if session.parts.isEmpty { if pending.isEmpty { start } } else { result }
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            .readableWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .screenBackground()
        .modifier(PinnedBar(shown: !pending.isEmpty || !session.parts.isEmpty) { bar })
        .toolbar {
            if !session.parts.isEmpty { ToolbarItem(placement: .topBarTrailing) { Button("Новый счёт") { fresh() } } }
            ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Готово") { typing = false } }
        }
        .fullScreenCover(isPresented: $camera) { LiveCountCameraView(session: session) }
        .photoSource($source, limit: 12) { picked in Task { await admit(picked.map(\.image)) } }
        .sheet(item: $share) { ActivityShareSheet(items: $0.urls) }
        .confirmationDialog("Посчитать этот снимок заново?", isPresented: Binding(get: { again != nil }, set: { if !$0 { again = nil } }), titleVisibility: .visible) {
            Button(billing.gate(.photoCount).button("Посчитать заново")) { recount(again) }
            Button("Отмена", role: .cancel) {}
        } message: { Text("Прежние метки вернёт «Отменить».") }
        .showsResult(session.recordID.map { ResultAddress(.saved, id: FileEntry.id(.savedResult, SavedResultKind.count.key($0))) })
        .onChange(of: session.recordID) { _, _ in paper = nil }
        .onChange(of: [session.material.rawValue, session.sizes.diameter, session.sizes.shell, session.sizes.thickness, session.sizes.width, session.sizes.length]) { _, _ in
            if paper != nil, !translate() { session.sizes.ordered = "" }
        }
        .task { reload() }
        .onReceive(NotificationCenter.default.publisher(for: SavedResults.changed)) { _ in reload() }
    }

    private func reload() { past = PhotoCountRecord.all().filter { $0.id != session.recordID } }

    /// Прежний счёт сохранён и остаётся в списке.
    private func fresh() {
        Haptics.tap()
        withAnimation(.snappy) { pending = []; report = nil; session.reset() }
        reload()
    }

    /// На кнопке «Пополнить» — значит, пополнить: без кредитов сервер всё равно не посчитает.
    private func recount(_ part: UUID?) {
        switch billing.gate(.photoCount).action {
        case .topUp: open(.credits)
        case .retry: Task { await billing.refreshBalance() }
        case .run, .wait: if let part { paid { session.retry(part, store: store) } }
        }
    }

    /// Платный запуск: дороже цены с кнопки не спишется. `several` — снимков несколько: пакета может хватить не на все, остальные — по
    /// цене снимка, она на кнопке уже сложена.
    private func paid(several: Bool = false, _ run: @escaping () -> Void) {
        guard !ExampleHouse.shared.stops(.photoCount) else { return }
        let one = several ? billing.credits(for: "vision").map { AIPrice.credits($0) } : nil
        let launch = AILaunch(.photoCount, price: one ?? billing.price(.photoCount))
        Task { await launch.run { run() } }
    }

    // MARK: Низ

    @ViewBuilder private var bar: some View {
        if !pending.isEmpty {
            AIGateBox(.photoCount, items: pending.count, verb: String(format: "Посчитать фото: %lld".tr, pending.count),
                      blocked: checking ? "Проверяем фото…" : nil) { _ in countPending() }
        } else {
            PrimaryButton(title: sending ? "Готовим файлы…" : "Отправить", icon: "paperplane") { send() }
                .disabled(sending || session.total == 0)
            if session.total == 0, session.countingCount == 0 { MaketDisabledReason("Отправить можно, когда есть хотя бы одна метка") }
        }
    }

    private func countPending() {
        let images = pending
        withAnimation(.snappy) { pending = []; report = nil }
        for image in images { paid(several: images.count > 1) { session.add(image, store: store) } }
    }

    // MARK: Начало

    @ViewBuilder private var start: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                MaketShelfClipIcon(name: "count", size: 84, playing: true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Снимите пачку с торца").font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(verbatim: "ИИ отметит каждую штуку. Большую пачку снимайте частями — итог сложится сам.".tr).wholeWords("ИИ отметит каждую штуку. Большую пачку снимайте частями — итог сложится сам.".tr).font(.body).foregroundStyle(Theme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            shootButtons(first: true)
            if let price = shotPrice { Text(verbatim: price).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted) }
        }
        .padding(16).softCard()
        .featureIntro(.photoCount)
        what
        tips
        if !past.isEmpty {
            SectionHeader("Прошлые счета")
            SavedList(items: past.map { record in
                SavedList.Item(id: record.id, title: record.title(.app), note: record.headline(.app), date: record.editedAt,
                               picture: record.parts.first.map { SavedResults.file($0.photo, .count, record.id) },
                               busy: (CountSession.live(record.id)?.countingCount ?? 0) > 0)
            }, open: show, remove: remove)
        }
    }

    private func remove(_ id: UUID) {
        guard let record = past.first(where: { $0.id == id }) else { return }
        SavedRemoval.remove(.count, id, title: record.title(.app) + " · " + record.headline(.app)) { CountSession.delete(id) }
        reload()
    }

    /// «1 снимок — 3 кредита».
    private var shotPrice: String? {
        guard billing.me?.enabled == true else { return nil }
        return String(format: "1 снимок — %@".tr, billing.price(.photoCount).text)
    }

    @ViewBuilder private func shootButtons(first: Bool) -> some View {
        if PhotoSource.hasCamera {
            if first {
                PrimaryButton(title: "Считать камерой", icon: "camera.viewfinder") { camera = true }
                MaketButton(title: "Из галереи", icon: "photo", primary: false, fill: true) { source = .gallery }
            } else {
                MaketButtonRow {
                    MaketButton(title: "Камерой", icon: "camera.viewfinder", primary: false) { camera = true }
                    MaketButton(title: "Из галереи", icon: "photo", primary: false) { source = .gallery }
                }
            }
        } else {
            MaketButton(title: "Из галереи", icon: "photo", primary: first, fill: true) { source = .gallery }
        }
    }

    /// Что считать — одной строкой: чаще всего ИИ поймёт сам. Ошибся — материал меняют и после счёта: метки остаются, платить не надо.
    private var what: some View {
        let known = !session.detectedName.isEmpty
        return VStack(alignment: .leading, spacing: 10) {
            Menu {
                if !known { Button { session.autoDetect = true } label: { choice("ИИ определит сам", session.autoDetect) } }
                ForEach(CountMaterial.allCases) { material in
                    Button { take(material) } label: { choice(material.title, (known || !session.autoDetect) && session.material == material) }
                }
            } label: {
                MaketActionRowLabel(symbol: "square.stack.3d.up", title: known ? "Что посчитали" : "Что считать",
                                    detail: known ? session.record.title(.app) : session.autoDetect ? "ИИ определит сам" : session.material.title)
            }
            .buttonStyle(PressScaleStyle(scale: 0.98))
            if !session.autoDetect, session.material == .other {
                TextField("Гайки М12, кирпич, мешки цемента…", text: $session.customObject).focused($typing).submitLabel(.done)
                    .padding(14).fieldSurface(14)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 6).softCard()
    }

    private func take(_ material: CountMaterial) {
        // Размер был для другого материала.
        if material != session.material { session.sizes.chosen = false }
        session.autoDetect = false
        session.material = material
    }

    @ViewBuilder private func choice(_ title: String, _ on: Bool) -> some View {
        if on { Label(title.tr, systemImage: "checkmark") } else { Text(title.tr) }
    }

    private var tips: some View {
        VStack(alignment: .leading, spacing: 12) {
            tip("camera.metering.center.weighted", "Снимайте прямо: пачку — с торца, кучу — сверху")
            tip("square.split.2x2", "Каждый предмет — только на одном снимке")
            tip("circle.grid.3x3", "Гайки и болты рассыпьте в один слой")
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    private func tip(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol).font(.headline).foregroundStyle(Theme.accent).frame(width: 28).accessibilityHidden(true)
            Text(text.tr).font(.body).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Фото из галереи: проверка до платного счёта

    private var queue: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !pending.isEmpty { PageStrip(images: pending) { index in withAnimation(.snappy) { _ = pending.remove(at: index); if pending.isEmpty { report = nil } } } }
            PhotoQualityBanner(report: report, checking: checking, onRetake: retake, onBrighten: brighten) { withAnimation(.snappy) { report = nil } }
        }
        .padding(16).softCard()
    }

    private func retake() {
        withAnimation(.snappy) { pending = []; report = nil }
        if PhotoSource.hasCamera { camera = true } else { source = .gallery }
    }

    /// Тёмное, смазанное или мелкое фото ИИ посчитает плохо — говорим до оплаты.
    private func admit(_ images: [UIImage]) async {
        guard !images.isEmpty else { return }
        withAnimation(.snappy) { pending += images }
        checking = true
        var found: PhotoQuality.Report?
        for image in images {
            let one = await PhotoQuality.assess(image)
            guard one.hasIssues else { continue }
            found = found.map { $0.merged(with: one) } ?? one
        }
        checking = false
        if let found, !pending.isEmpty { withAnimation(.snappy) { report = report.map { $0.merged(with: found) } ?? found } }
    }

    private func brighten() {
        guard !checking else { return }
        let images = pending
        withAnimation(.snappy) { pending = []; report = nil }
        checking = true
        Task {
            var lighter: [UIImage] = []
            for image in images { lighter.append(await PhotoQuality.brightened(image)) }
            await admit(lighter)
        }
    }

    // MARK: Итог

    @ViewBuilder private var result: some View {
        total
        what
        if session.saveFailed { FailureNote(.noSpace) }
        if !session.waiting.isEmpty { left }
        if let index = session.selectedIndex { CountPartCard(session: session, part: session.parts[index], number: index + 1) { again = $0 } }
        sizes
        bill
        VStack(alignment: .leading, spacing: 10) {
            Text("Добавить ещё часть").font(.cardTitle).foregroundStyle(Theme.ink)
            shootButtons(first: false)
            if let price = shotPrice { Text(verbatim: price).font(.subheadline).foregroundStyle(Theme.muted) }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
        Text("Счёт по фото — быстрая проверка поставки. В плотной пачке ИИ может пропустить или задвоить: проверьте метки.")
            .font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
    }

    private var total: some View {
        let record = session.record
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: "\(session.total)").maketFont(56, .semibold, relativeTo: .largeTitle, digits: true).tracking(-1.6).foregroundStyle(Theme.ink)
                    .contentTransition(.numericText(value: Double(session.total)))
                Text("шт.").font(.title2.weight(.semibold)).foregroundStyle(Theme.ink)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            Text(verbatim: record.title(.app)).font(.title3.weight(.semibold)).foregroundStyle(Theme.inkSecondary)
            if record.doubtful > 0 {
                Text(verbatim: String(format: "под вопросом: %lld".tr, record.doubtful)).font(.headline.weight(.semibold)).foregroundStyle(Theme.danger)
            }
            if session.countingCount > 0 {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(String(format: "Считаем снимков: %lld. Можно уйти — счёт сохранится.".tr, session.countingCount)).font(.subheadline).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if session.parts.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Array(session.parts.enumerated()), id: \.element.id) { index, part in
                            Button { Haptics.selection(); session.selectedID = part.id } label: {
                                PartThumbnail(part: part, number: index + 1, selected: session.selectedIndex == index)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    /// Снимки без ответа: приложение закрыли, пропала связь, не хватило кредитов.
    private var left: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(String(format: "Не посчитано снимков: %lld".tr, session.waiting.count)).font(.cardTitle).foregroundStyle(Theme.ink)
            AIGateBox(.photoCount, items: session.waiting.count, verb: "Посчитать оставшиеся", secondary: true) { _ in
                let parts = session.waiting
                for part in parts { paid(several: parts.count > 1) { session.retry(part.id, store: store) } }
            }
        }
        .padding(16).softCard()
    }

    // MARK: Размеры и цена

    private var sizes: some View {
        let record = session.record, material = record.countMaterial
        return VStack(alignment: .leading, spacing: 12) {
            if material != .other {
                Text("Размеры").font(.cardTitle).foregroundStyle(Theme.ink)
                common(material)
                HStack(alignment: .top, spacing: 10) {
                    if material.usesSection {
                        size("Толщина, мм", \.thickness)
                        size("Ширина, мм", \.width)
                    } else {
                        size("Диаметр, мм", \.diameter)
                        if material == .pipe { size("Стенка, мм", \.shell) }
                    }
                    size("Длина, м", \.length)
                }
            }
            field(String(format: "Ваша цена, %@".tr, priceUnit(material)), $session.sizes.price)
            VStack(spacing: 0) {
                if record.totalLength > 0, material != .other { PriceRow("Общая длина", text: number(record.totalLength, 1) + " " + "м".tr, separator: material != .pipe || record.massKg > 0 || record.cost != nil) }
                if record.massKg > 0, material == .rebar || material == .pipe { PriceRow(material == .pipe ? "Масса, сталь" : "Масса", text: number(record.massKg, 0) + " " + "кг".tr, separator: record.cost != nil) }
                if record.volume > 0, material.usesSection { PriceRow("Объём", text: number(record.volume, 3) + " " + "м³".tr, separator: record.cost != nil) }
                if let cost = record.cost { PriceRow("Стоимость", text: CalculationEngine.money(cost), mark: .own, separator: false) }
            }
        }
        .padding(16).softCard()
    }

    /// Ходовые размеры: нажал — и метры с весом посчитаны.
    private func common(_ material: CountMaterial) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(CountSize.common(material)) { size in
                    GlassChip(size.title, selected: session.sizes.has(size, for: material)) { withAnimation(.snappy) { session.sizes.take(size, for: material) } }
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.horizontal, -16)
    }

    // MARK: Сверка с накладной

    private var bill: some View {
        let record = session.record
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Сверить с накладной").font(.cardTitle).foregroundStyle(Theme.ink)
                Text("привезли столько, сколько оплатили?").font(.subheadline).foregroundStyle(Theme.muted)
            }
            WaybillButton(wants: [.piece, .metre, .ton, .cubic]) { found in read(found) }
            field("В накладной, шт.", Binding(get: { session.sizes.ordered }, set: { value in
                guard value != session.sizes.ordered else { return }
                paper = nil
                session.sizes.ordered = value
            }))
            if let missing = record.missing { verdict(missing, record) }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).softCard()
    }

    private func read(_ found: Waybill) {
        paper = found
        guard !translate() else { return }
        HelperCenter.shared.tell(AppNotice(kind: .failure, scope: "count-bill", title: "В накладной не штуки".tr,
                                           text: String(format: (session.material == .other ? "Прочитали: %@. Впишите, сколько это штук." : "Прочитали: %@. Впишите размер и длину — переведём в штуки.").tr, found.line),
                                           buttons: [], at: Date()))
    }

    /// Накладная → штуки; false — перевести нечем.
    private func translate() -> Bool {
        let record = session.record
        guard let paper, let pieces = record.pieces(paper) else { return false }
        HelperCenter.shared.worked("count-bill")
        withAnimation(.snappy) {
            session.sizes.ordered = String(pieces)
            if session.sizes.price.isEmpty, let price = record.price(paper) { session.sizes.price = CalculationEngine.inputText(price) }
        }
        return true
    }

    private func verdict(_ missing: Int, _ record: PhotoCountRecord) -> some View {
        let good = missing <= 0
        let title: String
        if missing == 0 { title = "Сходится".tr }
        else if missing < 0 { title = String(format: "Больше на %lld шт.".tr, -missing) }
        else { title = String(format: "Не хватает %lld шт.".tr, missing) + (record.missingCost.map { " · " + CalculationEngine.money($0) } ?? "") }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: good ? "checkmark" : "exclamationmark").font(.subheadline.weight(.semibold)).foregroundStyle(good ? Theme.onAccent : Theme.danger)
                    .frame(width: 32, height: 32).background(good ? Theme.fill : Theme.dangerTint, in: Circle()).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title).font(.headline.weight(.semibold)).foregroundStyle(good ? Theme.ink : Theme.danger)
                    if record.doubtful > 0 { Text("Сначала ответьте про красные метки").font(.subheadline).foregroundStyle(Theme.muted) }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            if let claim = record.claim(.app) {
                ShareLink(item: claim) { MaketButtonFace(title: "Написать продавцу", icon: "paperplane", kind: .second) }.buttonStyle(PressScaleStyle(scale: 0.98))
            }
        }
    }

    private func number(_ value: Double, _ digits: Int) -> String {
        let scale = pow(10, Double(digits))
        return CalculationEngine.format((value * scale).rounded() / scale)
    }

    private func priceUnit(_ material: CountMaterial) -> String {
        let unit: String
        switch material {
        case .rebar: unit = "т"
        case .pipe: unit = "м"
        case .board, .timber: unit = "м³"
        case .other: unit = "шт."
        }
        return CalculationEngine.currencySymbol + "/" + unit.tr
    }

    /// Размер: пока его не назвали, в поле серым стоит пример.
    private func size(_ title: String, _ path: WritableKeyPath<PhotoCountRecord.Sizes, String>) -> some View {
        let sizes = session.sizes
        return field(title, Binding(get: { sizes.chosen ? sizes[keyPath: path] : "" }, set: { value in
            guard value != (session.sizes.chosen ? session.sizes[keyPath: path] : "") else { return }
            session.sizes[keyPath: path] = value
            session.sizes.chosen = true
        }), empty: sizes[keyPath: path].isEmpty ? "0" : sizes[keyPath: path])
    }

    private func field(_ title: String, _ text: Binding<String>, empty: String = "0") -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.tr).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.8)
            TextField(empty, text: text).keyboardType(.decimalPad).focused($typing).font(.headline.monospacedDigit())
                .padding(.horizontal, 12).frame(minHeight: 48).fieldSurface(12)
                .accessibilityLabel(Text(title.tr))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Отправить

    /// Счёт словами и снимки с метками.
    private func send() {
        guard !sending else { return }
        sending = true
        let record = session.record, parts = session.parts
        Task { @MainActor in
            defer { sending = false }
            // Кнопка успевает показать «Готовим файлы…»: десяток снимков рисуется не мгновенно.
            try? await Task.sleep(for: .milliseconds(60))
            var urls: [URL] = []
            let folder = FileManager.default.temporaryDirectory
            let text = folder.appendingPathComponent(String(format: "Счёт — %lld шт.".tr, record.total) + ".txt")
            if (try? (record.report(.app) + "\n\n" + Brand.shareFooter).write(to: text, atomically: true, encoding: .utf8)) != nil { urls.append(text) }
            for (index, part) in parts.enumerated() where !part.lost {
                let height = 1200 * part.image.size.height / max(1, part.image.size.width)
                let face = MarkedPhoto(image: part.image, points: part.points, doubts: part.doubts).frame(width: 1200, height: height).environment(\.colorScheme, .light)
                let renderer = ImageRenderer(content: face)
                renderer.scale = 1
                guard let image = renderer.uiImage, let data = BrandGraphics.watermarked(image).jpegData(compressionQuality: 0.85) else { continue }
                let url = folder.appendingPathComponent(String(format: "Счёт — часть %lld, %lld шт.".tr, index + 1, part.points.count) + ".jpg")
                if (try? data.write(to: url, options: .atomic)) != nil { urls.append(url) }
                await Task.yield()
            }
            if urls.isEmpty {
                HelperCenter.shared.tell(AppNotice(kind: .failure, scope: "count-share", title: "Файлы не подготовились".tr,
                                                   text: "Проверьте свободное место на iPhone и попробуйте ещё раз.".tr, buttons: [], at: Date()))
            } else { share = ShareBundle(urls: urls) }
        }
    }
}

// MARK: - Один снимок с метками

private struct CountPartCard: View {
    @ObservedObject var session: CountSession
    let part: CountPart
    let number: Int
    /// «Заново» — платно: сначала вопрос с ценой.
    let again: (UUID) -> Void

    private var ratio: CGFloat { max(0.5, min(2.2, part.image.size.width / max(1, part.image.size.height))) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(String(format: "Часть %lld · %lld шт.".tr, number, part.points.count)).font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
                Spacer(minLength: 4)
                Text("Коснитесь, чтобы добавить метку").font(.subheadline).foregroundStyle(Theme.muted)
            }
            CountMarksView(image: part.image, points: part.points, doubts: part.doubts, enabled: part.status == .done) { place, zoom in
                session.selectedID = part.id
                session.tap(at: place, radius: 0.025 / zoom)
            }
            .aspectRatio(ratio, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
            .overlay { if part.status == .counting { counting } }
            if part.status == .done, let doubt = part.doubts.first { DoubtCard(image: part.image, place: doubt, left: part.doubts.count) { isThere in
                session.selectedID = part.id
                withAnimation(.snappy) { session.answer(doubt, isThere: isThere, in: part.id) }
            } }
            words
            HStack(spacing: 8) {
                tool("arrow.uturn.backward", "Отменить", on: !part.history.isEmpty) { session.selectedID = part.id; session.undo() }
                if !part.lost { tool("arrow.clockwise", "Заново", on: part.status != .counting) { again(part.id) } }
                tool("trash", "Удалить", on: true) { withAnimation(.snappy) { UndoCenter.shared.deleteCount(part.id, in: session) } }
            }
        }
        .padding(16).softCard()
    }

    private func tool(_ symbol: String, _ title: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.headline)
                Text(title.tr).font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(on ? Theme.ink : Theme.faint)
            .frame(maxWidth: .infinity, minHeight: 56).quietPlate()
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .disabled(!on)
    }

    private var counting: some View {
        VStack(spacing: 8) {
            ProgressView().tint(Theme.onScene)
            Text("ИИ считает…").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onScene)
        }
        .padding(16).background(Theme.darkGlass, in: RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
    }

    @ViewBuilder private var words: some View {
        if part.lost { hint("Снимка больше нет на iPhone — метки остались.") }
        switch part.status {
        case .failed(let message): FailureNote(SavedFailure(message))
        case .done: hint("Пустое место — добавить метку, сама метка — убрать. Мелкое приблизьте двумя пальцами: номер виден на каждой.")
        case .counting: EmptyView()
        }
        if !part.note.isEmpty { hint(part.note) }
    }

    private func hint(_ text: String) -> some View {
        Text(text.tr).font(.subheadline).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
    }
}

/// Снимок с метками: приблизить двумя пальцами, подвинуть, касание — метка. Метки рисуются поверх, а не внутри снимка: номер
/// всегда читается, а при увеличении соседние метки расходятся.
struct CountMarksView: UIViewRepresentable {
    let image: UIImage
    let points: [CGPoint]
    /// ИИ не уверен: красные, мигают, в счёт не идут.
    var doubts: [CGPoint] = []
    var enabled = true
    /// Место в долях снимка и увеличение.
    let onTap: (CGPoint, CGFloat) -> Void

    final class Marks: UIView {
        var points: [CGPoint] = []
        /// Обычное расстояние между метками, доли снимка: от него — размер кружка.
        var gap: CGFloat = 0.2
        var area = CGRect.zero

        /// Кружок — почти до соседа: номер виден на каждой штуке, а сама штука — вокруг него.
        static func side(_ gap: CGFloat, _ area: CGRect) -> CGFloat { min(30, max(10, gap * min(area.width, area.height) * 0.82)) }

        override func draw(_ rect: CGRect) {
            guard area.width > 0 else { return }
            let side = Self.side(gap, area), numbers = side >= 14
            let font = UIFont.systemFont(ofSize: min(14, side * (points.count > 99 ? 0.44 : 0.56)), weight: .heavy)
            let words: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor(Theme.onAccent)]
            for (index, point) in points.enumerated() {
                let place = CGPoint(x: area.minX + point.x * area.width, y: area.minY + point.y * area.height)
                let box = CGRect(x: place.x - side / 2, y: place.y - side / 2, width: side, height: side)
                guard box.intersects(rect) else { continue }
                let dot = UIBezierPath(ovalIn: box)
                UIColor(Theme.fill).setFill()
                dot.fill()
                UIColor(Theme.onAccent).setStroke()
                dot.lineWidth = 1.5
                dot.stroke()
                guard numbers else { continue }
                let text = NSString(string: "\(index + 1)"), size = text.size(withAttributes: words)
                text.draw(at: CGPoint(x: place.x - size.width / 2, y: place.y - size.height / 2), withAttributes: words)
            }
        }
    }

    /// Сомнительные места: мигают сами, без перерисовки остальных меток.
    final class Doubts: UIView {
        var points: [CGPoint] = [] { didSet { if points != oldValue { setNeedsDisplay(); flash() } } }
        var gap: CGFloat = 0.2
        var area = CGRect.zero

        override func draw(_ rect: CGRect) {
            guard area.width > 0 else { return }
            let side = max(20, Marks.side(gap, area) * 1.15)
            let words: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: side * 0.6, weight: .heavy), .foregroundColor: UIColor.white]
            for point in points {
                let place = CGPoint(x: area.minX + point.x * area.width, y: area.minY + point.y * area.height)
                let box = CGRect(x: place.x - side / 2, y: place.y - side / 2, width: side, height: side), dot = UIBezierPath(ovalIn: box)
                UIColor(Theme.Day.danger).setFill()
                dot.fill()
                UIColor.white.setStroke()
                dot.lineWidth = 2
                dot.stroke()
                let text = NSString(string: "?"), size = text.size(withAttributes: words)
                text.draw(at: CGPoint(x: place.x - size.width / 2, y: place.y - size.height / 2), withAttributes: words)
            }
        }

        private func flash() {
            layer.removeAllAnimations()
            alpha = 1
            guard !points.isEmpty, !UIAccessibility.isReduceMotionEnabled else { return }
            UIView.animate(withDuration: 0.6, delay: 0, options: [.autoreverse, .repeat, .allowUserInteraction, .curveEaseInOut]) { self.alpha = 0.25 }
        }

        /// Экран закрывали — система снимает повторяющееся движение сама.
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { flash() }
        }
    }

    final class Host: UIView, UIScrollViewDelegate {
        let scroll = UIScrollView()
        let picture = UIImageView()
        let marks = Marks()
        let doubts = Doubts()
        var onTap: ((CGPoint, CGFloat) -> Void)?
        private var laidOut = CGSize.zero

        override init(frame: CGRect) {
            super.init(frame: frame)
            clipsToBounds = true
            scroll.delegate = self
            scroll.minimumZoomScale = 1
            scroll.maximumZoomScale = 8
            scroll.showsHorizontalScrollIndicator = false
            scroll.showsVerticalScrollIndicator = false
            scroll.contentInsetAdjustmentBehavior = .never
            // Не приближено — страница прокручивается, даже если палец на снимке.
            scroll.isScrollEnabled = false
            picture.contentMode = .scaleAspectFit
            scroll.addSubview(picture)
            addSubview(scroll)
            marks.isUserInteractionEnabled = false
            marks.backgroundColor = .clear
            addSubview(marks)
            doubts.isUserInteractionEnabled = false
            doubts.backgroundColor = .clear
            addSubview(doubts)
            scroll.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap(_:))))
        }
        required init?(coder: NSCoder) { nil }

        func show(_ image: UIImage) {
            guard picture.image !== image else { return }
            picture.image = image
            laidOut = .zero
            setNeedsLayout()
        }

        func mark(_ points: [CGPoint], doubts places: [CGPoint]) {
            guard marks.points != points || doubts.points != places else { return }
            let gap = CountMarks.spacing(points + places)
            (marks.gap, doubts.gap) = (gap, gap)
            marks.points = points
            doubts.points = places
            marks.setNeedsDisplay()
        }

        private func placed() {
            let area = scroll.convert(picture.frame, to: marks)
            (marks.area, doubts.area) = (area, area)
            marks.setNeedsDisplay()
            if !doubts.points.isEmpty { doubts.setNeedsDisplay() }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            scroll.frame = bounds
            marks.frame = bounds
            doubts.frame = bounds
            guard bounds.size != laidOut, let size = picture.image?.size, size.width > 0, size.height > 0, bounds.width > 0 else { return }
            laidOut = bounds.size
            scroll.zoomScale = 1
            let scale = min(bounds.width / size.width, bounds.height / size.height)
            picture.frame = CGRect(origin: .zero, size: CGSize(width: size.width * scale, height: size.height * scale))
            scroll.contentSize = picture.frame.size
            moved()
        }

        private func moved() {
            let top = max(0, (bounds.height - picture.frame.height) / 2), left = max(0, (bounds.width - picture.frame.width) / 2)
            scroll.contentInset = UIEdgeInsets(top: top, left: left, bottom: 0, right: 0)
            placed()
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }
        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            scroll.isScrollEnabled = scroll.zoomScale > 1.01
            moved()
        }
        func scrollViewDidScroll(_ scrollView: UIScrollView) { placed() }

        @objc private func tap(_ gesture: UITapGestureRecognizer) {
            let at = gesture.location(in: picture), box = picture.bounds
            guard box.width > 0, box.contains(at) else { return }
            onTap?(CGPoint(x: at.x / box.width, y: at.y / box.height), max(1, scroll.zoomScale))
        }
    }

    func makeUIView(context: Context) -> Host { Host() }

    func updateUIView(_ host: Host, context: Context) {
        host.show(image)
        host.mark(points, doubts: doubts)
        host.onTap = enabled ? onTap : nil
        host.isAccessibilityElement = true
        host.accessibilityTraits = .image
        host.accessibilityLabel = String(format: "Фото с отметками: %lld".tr, points.count)
    }
}

/// «Это труба?» — крупно место, в котором ИИ не уверен, и два ответа.
private struct DoubtCard: View {
    let image: UIImage
    let place: CGPoint
    let left: Int
    let answer: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                if let piece = Self.crop(image, at: place) {
                    Image(uiImage: piece).resizable().scaledToFill().frame(width: 92, height: 92)
                        .overlay { Circle().strokeBorder(Theme.sceneDanger, lineWidth: 3).frame(width: 34, height: 34) }
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous)).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Считать эту?").font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(verbatim: left > 1 ? String(format: "ИИ не уверен, таких мест: %lld".tr, left) : "ИИ не уверен".tr).font(.subheadline).foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 10) {
                MaketButton(title: "Нет, убрать", icon: "xmark", primary: false, fill: true) { answer(false) }
                MaketButton(title: "Есть, считать", icon: "checkmark", primary: true, fill: true) { answer(true) }
            }
        }
        .padding(14).background(Theme.dangerTint, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .id(place)
        .transition(.opacity)
    }

    /// Квадрат вокруг места: видно и саму штуку, и соседей.
    static func crop(_ image: UIImage, at place: CGPoint) -> UIImage? {
        guard let source = image.cgImage, image.imageOrientation == .up else { return nil }
        let w = CGFloat(source.width), h = CGFloat(source.height), side = min(w, h) * 0.22
        let box = CGRect(x: min(max(place.x * w - side / 2, 0), w - side), y: min(max(place.y * h - side / 2, 0), h - side), width: side, height: side)
        return source.cropping(to: box.integral).map { UIImage(cgImage: $0) }
    }
}

struct ShareBundle: Identifiable {
    let id = UUID()
    let urls: [URL]
}

struct PartThumbnail: View {
    let part: CountPart
    let number: Int
    let selected: Bool
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Image(uiImage: part.image).resizable().scaledToFill().frame(width: 78, height: 78).clipped()
            LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
            Group {
                switch part.status {
                case .counting: ProgressView().tint(.white).controlSize(.small)
                case .done: Text("\(part.points.count)").font(.subheadline.bold()).monospacedDigit().foregroundStyle(Theme.onScene)
                case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.sceneDanger)
                }
            }
            .padding(6)
            Text("\(number)").font(.footnote.bold()).foregroundStyle(Theme.onScene).padding(4).background(.black.opacity(0.6), in: MaketPlate()).padding(4)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        }
        .frame(width: 78, height: 78)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(selected ? Theme.orange : .clear, lineWidth: 2))
        .accessibilityLabel("Часть \(number): \(part.points.count) штук")
    }
}

// MARK: - Live camera: shoot part after part, counting runs in the background

struct LiveCountCameraView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var session: CountSession
    @ObservedObject private var billing = BillingCenter.shared
    @StateObject private var camera = CountCameraController()
    @State private var flash = false
    @State private var shooting = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if camera.authorized {
                CameraPreview(session: camera.session).ignoresSafeArea().hidesAssistantOrb()
            } else if camera.denied {
                VStack(spacing: 14) {
                    Text("Нет доступа к камере").font(.title3.bold()).foregroundStyle(.white)
                    Button("Открыть настройки") { MaketCamera.openSettings(from: .countPhoto) }
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 18).padding(.vertical, 11).background(Theme.fill, in: MaketPlate())
                }
            }
            Color.white.opacity(flash ? 0.6 : 0).ignoresSafeArea().allowsHitTesting(false)
            VStack(spacing: 12) {
                HStack {
                    CircleGlassButton("xmark", label: "Закрыть камеру", tone: .dark) { dismiss() }
                    if camera.authorized { TorchButton() }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(session.detectedName.isEmpty ? "Итого".tr : session.detectedName).font(.footnote.weight(.semibold))
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text("\(session.total)").font(.system(size: 34, weight: .semibold, design: .default)).monospacedDigit().contentTransition(.numericText())
                            Text("шт.").font(.subheadline.weight(.semibold))
                        }
                        if session.countingCount > 0 { HStack(spacing: 5) { ProgressView().controlSize(.mini).tint(.white); Text("считаем \(session.countingCount)").font(.footnote) } }
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 8).glassSurface(in: RoundedRectangle(cornerRadius: 18, style: .continuous), tone: .dark)
                }
                .padding(.horizontal, 16)
                Text(hint.tr).font(.subheadline.weight(.semibold)).multilineTextAlignment(.center)
                    .foregroundStyle(Theme.onScene)
                    .padding(.horizontal, 14).padding(.vertical, 10).glassSurface(in: MaketPlate(), tone: .dark)
                    .padding(.horizontal, 16)
                Spacer()
                if !session.parts.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Array(session.parts.enumerated()), id: \.element.id) { index, part in
                                PartThumbnail(part: part, number: index + 1, selected: false)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }
                if billing.me?.enabled == true {
                    Text(verbatim: String(format: "1 снимок — %@".tr, billing.price(.photoCount).text)).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onScene)
                        .padding(.horizontal, 12).padding(.vertical, 6).background(Theme.darkGlass, in: MaketPlate())
                }
                HStack {
                    Spacer().frame(width: 70)
                    Spacer()
                    Button { shoot() } label: {
                        ZStack {
                            Circle().fill(.white).frame(width: 70, height: 70)
                            Circle().stroke(.white.opacity(0.6), lineWidth: 4).frame(width: 84, height: 84)
                        }
                    }
                    .disabled(!camera.authorized)
                    .accessibilityLabel("Снять часть")
                    Spacer()
                    Button { dismiss() } label: {
                        Text("Готово").font(.headline).foregroundStyle(Theme.onAccent).frame(width: 84, height: 48).background(Theme.fill, in: MaketPlate())
                    }
                }
                .padding(.horizontal, 24).padding(.bottom, 24)
            }
            .padding(.top, 8)
        }
        .onAppear {
            camera.onPhoto = { image in
                guard !ExampleHouse.shared.stops(.photoCount) else { return }
                // Дороже показанного снимок не спишется.
                let launch = AILaunch(.photoCount, price: billing.price(.photoCount))
                Task { await launch.run { session.add(image, store: store) } }
            }
            camera.start()
        }
        .onDisappear { camera.stop() }
    }

    /// Одна подсказка за раз: сначала то, что мешает считать.
    private var hint: String {
        if session.needsTopUp { return "Не хватает кредитов — снимки сохранятся, посчитаете после пополнения" }
        return session.parts.isEmpty ? "Наведите на пачку или кучу и сделайте снимок" : "Сдвиньтесь к следующей части без перекрытия и снимите ещё"
    }

    /// Снимок платный: дрогнувший палец не должен сделать два подряд.
    private func shoot() {
        guard !shooting else { return }
        shooting = true
        Haptics.tap()
        withAnimation(.easeOut(duration: 0.08)) { flash = true }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(140))
            withAnimation(.easeIn(duration: 0.2)) { flash = false }
            try? await Task.sleep(for: .milliseconds(560))
            shooting = false
        }
        camera.capture()
    }
}

/// Minimal AVFoundation camera: live preview + still photos.
final class CountCameraController: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate {
    let session = AVCaptureSession()
    @Published var authorized = false
    @Published var denied = false
    var onPhoto: ((UIImage) -> Void)?
    private let output = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "artstroy.count.camera")
    private var configured = false

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: run()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async { if granted { self.run() } else { self.denied = true } }
            }
        default: denied = true
        }
    }

    private func run() {
        authorized = true
        queue.async {
            if !self.configured {
                self.session.beginConfiguration()
                self.session.sessionPreset = .photo
                if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                   let input = try? AVCaptureDeviceInput(device: device), self.session.canAddInput(input) {
                    self.session.addInput(input)
                }
                if self.session.canAddOutput(self.output) { self.session.addOutput(self.output) }
                self.session.commitConfiguration()
                self.configured = true
            }
            if !self.session.isRunning { self.session.startRunning() }
        }
    }

    func stop() { queue.async { if self.session.isRunning { self.session.stopRunning() } } }

    @MainActor func capture() {
        // Снимок — так же, как видно на экране (iPad могут держать горизонтально).
        let angle = CameraOrientation.videoAngle(CameraOrientation.interface)
        queue.async {
            guard self.session.isRunning else { return }
            if let connection = self.output.connection(with: .video), connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }
            self.output.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        guard error == nil, let data = photo.fileDataRepresentation(), let image = UIImage(data: data) else { return }
        DispatchQueue.main.async { self.onPhoto?(image) }
    }
}

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        nonisolated(unsafe) var started: NSObjectProtocol?

        deinit { if let started { NotificationCenter.default.removeObserver(started) } }

        /// Поворот экрана меняет размер — заодно поворачиваем картинку камеры горизонтом вниз.
        override func layoutSubviews() {
            super.layoutSubviews()
            let angle = CameraOrientation.videoAngle(window?.windowScene?.interfaceOrientation ?? .portrait)
            if let connection = previewLayer.connection, connection.isVideoRotationAngleSupported(angle), connection.videoRotationAngle != angle {
                connection.videoRotationAngle = angle
            }
        }
    }
    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        // Камера запускается в фоне: как только поток пошёл, выставляем поворот.
        view.started = NotificationCenter.default.addObserver(forName: AVCaptureSession.didStartRunningNotification, object: session, queue: .main) { [weak view] _ in
            view?.setNeedsLayout()
        }
        return view
    }
    func updateUIView(_ uiView: PreviewView, context: Context) {}
}

/// Photo with numbered marks; reports taps in 0…1 image coordinates.
struct MarkedPhoto: View {
    let image: UIImage
    let points: [CGPoint]
    var doubts: [CGPoint] = []
    var onTap: ((CGPoint) -> Void)?

    var body: some View {
        let gap = CountMarks.spacing(points + doubts)
        Image(uiImage: image)
            .resizable()
            .scaledToFit()
            .overlay {
                GeometryReader { proxy in
                    let size = proxy.size
                    let dot = max(12, min(size.width / 22, gap * min(size.width, size.height) * 0.82))
                    ZStack {
                        ForEach(Array(points.enumerated()), id: \.offset) { index, point in
                            ZStack {
                                Circle().fill(Theme.fill)
                                Circle().stroke(.white, lineWidth: 1.5)
                                Text(verbatim: "\(index + 1)").font(.system(size: dot * 0.46, weight: .semibold)).foregroundStyle(Theme.onAccent).minimumScaleFactor(0.5).lineLimit(1)
                            }
                            .frame(width: dot, height: dot)
                            .position(x: point.x * size.width, y: point.y * size.height)
                        }
                        ForEach(Array(doubts.enumerated()), id: \.offset) { _, point in
                            ZStack {
                                Circle().fill(Theme.Day.danger)
                                Circle().stroke(.white, lineWidth: 1.5)
                                Text(verbatim: "?").font(.system(size: dot * 0.6, weight: .semibold)).foregroundStyle(.white)
                            }
                            .frame(width: dot, height: dot)
                            .position(x: point.x * size.width, y: point.y * size.height)
                        }
                    }
                    .frame(width: size.width, height: size.height)
                    .contentShape(Rectangle())
                    .onTapGesture(coordinateSpace: .local) { location in
                        guard let onTap, size.width > 0, size.height > 0 else { return }
                        onTap(CGPoint(x: location.x / size.width, y: location.y / size.height))
                    }
                }
            }
            .accessibilityLabel("Фото с отметками: \(points.count)")
    }
}
