import SwiftUI

// MARK: - «Наклейка на щиток»
//
// Одна кнопка: собрать страницу паспорта (фото стен до отделки и чем отделано) и напечатать код на дверцу щита. Мастер через годы
// наводит телефон и видит, что внутри стен. Добавили снимок — «Обновить страницу»: адрес тот же, клеить заново не нужно.

struct WallStickerView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @Environment(\.openURL) private var openURL
    @State private var passport: WallPassport?
    @State private var sticker: WallPassport.Sticker?
    @State private var busy = false
    @State private var problem: String?
    @State private var file: SharedFile?
    @State private var job: Task<Void, Never>?
    /// Страницу закрывали: код другой, наклейка на щитке уже никуда не ведёт.
    @State private var isNewCode = false

    /// Страница отстала от объекта: появились снимки или сменилась отделка.
    private var stale: Bool { sticker.map { $0.mark != passport?.mark } ?? false }

    var body: some View {
        page
            .pageTitle("Наклейка на щиток")
            .screenBackground()
            .helperScreen("Наклейка на щиток")
            .sheet(item: $file) { ActivityShareSheet(items: [$0.url]) }
            .onAppear(perform: refresh)
            .onDisappear { job?.cancel() }
            .onChange(of: store.projectPhotos.count) { _, _ in refresh() }
    }

    @ViewBuilder private var page: some View {
        if let passport, !passport.isEmpty {
            ScrollView { content(passport).padding(.horizontal, 20).padding(.vertical, 16).readableWidth() }
                .maketPinned { bar }
        } else if passport != nil {
            MaketEmptyState(clip: "photo", title: "Снимите стены до отделки", text: "Трубы и провода потом не видно. На наклейке будет код: навёл телефон — видно, что внутри стены.",
                            button: "Добавить фото", icon: "camera.fill", page: true) { open(.files) }
        }
    }

    private func content(_ passport: WallPassport) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            StickerFace(url: sticker?.url)
            if isNewCode {
                Label("Код сменился: прежняя наклейка больше не открывается. Напечатайте новую и переклейте.", systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true)
            }
            Text("Приклейте на дверцу щита. Мастер наведёт телефон и увидит, что внутри стен и чем отделано.")
                .font(.body).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                ForEach(Array(passport.rooms.enumerated()), id: \.offset) { index, room in
                    if index > 0 { Divider() }
                    row(room)
                }
            }
            .padding(.horizontal, 16).softCard()
            VStack(alignment: .leading, spacing: 8) {
                Label("Страницу видит каждый, кто наведёт телефон. Адреса, имён и цен на ней нет.", systemImage: "eye")
                Label("Это ваши фото и расчёт. Перед сверлением проверьте место детектором.", systemImage: "exclamationmark.triangle")
                Label("Отделка — из выбранного дизайна комнаты. Сделали иначе — поправьте дизайн.", systemImage: "paintbrush")
            }
            .font(.subheadline).foregroundStyle(Theme.inkSecondary).fixedSize(horizontal: false, vertical: true)
            if let sticker, let url = URL(string: sticker.url + "#own") {
                MaketActionGroup {
                    MaketActionRow(symbol: "safari", title: "Посмотреть страницу", detail: stale ? "пока прежняя" : "как её увидит мастер", separator: true) { openURL(url) }
                    MaketActionRow(symbol: "eye", title: "Кто видит объект", detail: "закрыть страницу можно там") { open(.whoSees) }
                }
            }
            if let problem { Label(problem, systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(Theme.danger) }
        }
    }

    private func row(_ room: WallPassport.Room) -> some View {
        var facts: [String] = []
        if !room.photos.isEmpty { facts.append(String(format: "фото: %lld".tr, room.photos.count)) }
        facts += room.lines.prefix(3).map { $0.title.lowercased() + " — " + $0.value }
        return VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: room.name).font(.body.weight(.semibold)).foregroundStyle(Theme.ink)
            Text(verbatim: facts.joined(separator: " · ")).font(.subheadline).foregroundStyle(Theme.muted).lineLimit(3)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var bar: some View {
        if busy {
            HStack(spacing: 12) { ProgressView(); Text("Собираю страницу…").font(.headline).foregroundStyle(Theme.ink) }.frame(maxWidth: .infinity, minHeight: 60)
        } else if sticker == nil {
            PrimaryButton(title: "Сделать наклейку", icon: "qrcode") { publish(print: true) }
        } else if stale {
            PrimaryButton(title: "Обновить страницу", icon: "arrow.clockwise") { publish(print: false) }
        } else {
            // Страницу могли закрыть: перед печатью сверяем её с сервером, а без сети печатаем прежний код.
            PrimaryButton(title: "Напечатать", icon: "printer.fill") { publish(print: true) }
        }
    }

    private func refresh() {
        passport = store.wallPassport()
        sticker = WallStickers.load(store.activeProjectID)
    }

    private func publish(print now: Bool) {
        guard let passport, let object = store.activeProjectID ?? store.activeWorkspace?.id, !busy else { return }
        problem = nil
        busy = true
        let files = store.passportFiles(passport), before = sticker?.url
        job = Task {
            defer {
                busy = false
                if let before, before != sticker?.url { isNewCode = true }
            }
            do {
                sticker = try await WallStickers.publish(passport, files: files, object: object)
                Haptics.success()
                store.track("wall_sticker")
                if now { printSticker() }
            } catch is CancellationError {
            } catch {
                // Страницу закрыли или фото до неё не доехали — такой код печатать нельзя.
                sticker = WallStickers.load(object)
                if now, sticker?.mark == passport.mark { printSticker(); return }
                problem = error.localizedDescription
                Haptics.warning()
            }
        }
    }

    private func printSticker() {
        guard let sticker, let url = WallStickers.pdf(sticker.url) else { problem = "Не получилось собрать файл. Попробуйте ещё раз.".tr; return }
        file = SharedFile(url: url)
        isNewCode = false
    }
}

/// Наклейка, как она выйдет из принтера: всегда белая. Кода ещё нет — его место.
private struct StickerFace: View {
    let url: String?

    var body: some View {
        HStack(spacing: 16) {
            code.frame(width: 108, height: 108)
            VStack(alignment: .leading, spacing: 6) {
                Text("Что внутри стен").font(.title3.weight(.bold))
                Text("Наведите камеру телефона: фото труб и проводов, отделка по комнатам.").font(.footnote).foregroundStyle(Theme.paperMuted)
            }
            .foregroundStyle(Theme.paperInk).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(Theme.paper, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.paperStroke) }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var code: some View {
        if let url, let picture = BrandGraphics.qrCode(url, size: 324) {
            Image(uiImage: picture).interpolation(.none).resizable().accessibilityLabel(Text("Код страницы"))
        } else {
            Image(systemName: "qrcode").resizable().scaledToFit().padding(14).foregroundStyle(Theme.paperStroke)
                .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.paperStroke, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])) }
                .accessibilityHidden(true)
        }
    }
}

// MARK: - Что уходит, сервер и печать

extension AppStore {
    /// Содержимое страницы: снимки скрытых работ, отделка выбранных дизайнов, купленные краска, плитка и покрытия.
    func wallPassport() -> WallPassport {
        let rooms = floorPlans.map { plan -> WallPassport.Room in
            let look = plan.chosenProposal.map { FinishLook($0) }
            return WallPassport.Room(id: plan.id, name: plan.name.tr, lines: look.map(Self.finishLines) ?? [])
        }
        let shots = projectPhotos.filter { $0.hidden == true }.map { photo in
            WallPassport.Shot(photo: .init(id: photo.id, caption: photo.caption, wall: photo.wall.map(MaketWalls.title) ?? "", date: photo.date), room: photo.roomID)
        }
        // Название объекта часто — адрес: на странице только «Квартира», «Дом» или «Помещение».
        return WallPassport.make(title: (passport.kind ?? .apartment).title.tr, rooms: rooms, shots: shots, bought: boughtFinishes(), whole: "Весь объект".tr)
    }

    private static func finishLines(_ look: FinishLook) -> [WallPassport.Line] {
        [("Стены", look.walls), ("Пол", look.floor), ("Потолок", look.ceiling)].map { title, finish in
            let words = finish.material.isEmpty ? finish.details : finish.material
            return WallPassport.Line(title: title.tr, value: words.tr)
        }
    }

    /// Чем именно: что из красок, плитки и покрытий отмечено купленным — с артикулом, без цен.
    private func boughtFinishes() -> [WallPassport.Line] {
        let key = (activeProjectID ?? AppStore.looseWorkID).uuidString
        guard let list = ShoppingListStore().load(key) else { return [] }
        return list.items.filter { $0.boughtAt != nil && [.paints, .tiles, .flooring].contains($0.section) }.map { item in
            let article = item.article.map { String(format: "артикул %@".tr, $0) }
            return WallPassport.Line(title: item.section.title.tr, value: ([item.name.tr] + [article].compactMap { $0 }).joined(separator: ", "))
        }
    }

    fileprivate func passportFiles(_ passport: WallPassport) -> [String: URL] {
        let wanted = Set(passport.photos.map(\.id))
        var files: [String: URL] = [:]
        for photo in projectPhotos where wanted.contains(photo.id) { files[photo.id.uuidString.lowercased()] = projectPhotoURL(photo) }
        return files
    }
}

/// Страница на сервере и лист для печати. Какая наклейка у объекта — помнит телефон.
enum WallStickers {
    private static func key(_ object: UUID) -> String { "wallSticker." + object.uuidString }

    static func load(_ object: UUID?) -> WallPassport.Sticker? {
        guard let object, let data = UserDefaults.standard.data(forKey: key(object)) else { return nil }
        return try? JSONDecoder().decode(WallPassport.Sticker.self, from: data)
    }

    private static func save(_ sticker: WallPassport.Sticker?, _ object: UUID) {
        UserDefaults.standard.set(sticker.flatMap { try? JSONEncoder().encode($0) }, forKey: key(object))
    }

    /// Сначала — без снимков: сервер скажет, каких у него нет; потом только они, пачками, чтобы плохая связь не гоняла всё заново.
    @MainActor static func publish(_ passport: WallPassport, files: [String: URL], object: UUID) async throws -> WallPassport.Sticker {
        let old = load(object)
        var answer: WallPassport.Answer
        do {
            answer = try await send(passport.body(id: old?.id, lang: AppLanguage.code))
        } catch ClosedPage.closed {
            // Страницу закрыли в «Кто видит объект»: новая — с новым кодом, прежнюю наклейку надо заменить.
            save(nil, object)
            answer = try await send(passport.body(id: nil, lang: AppLanguage.code))
        }
        // Связь оборвётся на фото — следующая попытка продолжит эту же страницу, а не заведёт ещё одну.
        save(WallPassport.Sticker(id: answer.id, url: answer.url, mark: "", updatedAt: Date()), object)
        var waiting = answer.need
        while !waiting.isEmpty {
            try Task.checkCancellation()
            let part = Array(waiting.prefix(6))
            waiting.removeFirst(part.count)
            let images = await pictures(part.compactMap { name in files[name].map { (name, $0) } })
            // Файла на телефоне уже нет — страница обойдётся без него.
            guard !images.isEmpty else { continue }
            answer = try await send(passport.body(id: answer.id, lang: AppLanguage.code, images: images))
        }
        let sticker = WallPassport.Sticker(id: answer.id, url: answer.url, mark: passport.mark, updatedAt: Date())
        save(sticker, object)
        return sticker
    }

    private enum ClosedPage: Error { case closed }

    private static func pictures(_ files: [(String, URL)]) async -> [String: String] {
        await Task.detached(priority: .userInitiated) {
            var out: [String: String] = [:]
            for (name, url) in files {
                autoreleasepool {
                    guard let image = UIImage(contentsOfFile: url.path) else { return }
                    let small = WalkShareLink.shrink(image, maxSide: 1280)
                    for quality in [0.75, 0.55, 0.35] {
                        if let data = small.jpegData(compressionQuality: quality), data.count <= 690_000 { out[name] = data.base64EncodedString(); return }
                    }
                }
            }
            return out
        }.value
    }

    private static func send(_ body: [String: Any]) async throws -> WallPassport.Answer {
        guard let base = AIServerConfig.marketURL else { throw ClaudeError.api("Нет связи с сервером.".tr) }
        var request = AIServerConfig.request(base, "v1/share/passport", method: "POST", timeout: 120)
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request) } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw ClaudeError.api("Нет интернета.".tr)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 200, let answer = WallPassport.Answer(data) { return answer }
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        if json["code"] as? String == "closed_link" { throw ClosedPage.closed }
        // Прежний сервер такой страницы не знает.
        if status == 404 { throw ClaudeError.api("Наклейки скоро заработают: сервер обновляется. Попробуйте позже.".tr) }
        throw ClaudeError.api((json["error"] as? String) ?? "Не получилось собрать страницу. Попробуйте ещё раз.".tr)
    }

    /// Лист A4 с двумя наклейками 100 × 56 мм: на щиток и на шкаф с трубами.
    static func pdf(_ link: String) -> URL? {
        guard let code = BrandGraphics.qrCode(link, size: 600) else { return nil }
        let mm = 72 / 25.4, page = CGRect(x: 0, y: 0, width: 210 * mm, height: 297 * mm)
        let ink = UIColor(Theme.paperInk), muted = UIColor(Theme.paperMuted)
        func write(_ text: String, _ rect: CGRect, _ size: CGFloat, _ weight: UIFont.Weight, _ color: UIColor) {
            (text as NSString).draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine],
                                    attributes: [.font: UIFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color], context: nil)
        }
        let data = UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            context.beginPage()
            write("Печатайте в настоящем размере, вырежьте по линии. Одна — на щиток, вторая — на шкаф с трубами.".tr,
                  CGRect(x: 20 * mm, y: 14 * mm, width: 170 * mm, height: 12 * mm), 10, .regular, muted)
            for row in 0..<2 {
                let card = CGRect(x: 20 * mm, y: (30 + Double(row) * 66) * mm, width: 100 * mm, height: 56 * mm)
                let edge = UIBezierPath(roundedRect: card, cornerRadius: 4 * mm)
                edge.lineWidth = 0.7
                edge.setLineDash([4, 3], count: 2, phase: 0)
                muted.setStroke()
                edge.stroke()
                context.cgContext.interpolationQuality = .none
                code.draw(in: CGRect(x: card.minX + 5 * mm, y: card.minY + 8 * mm, width: 40 * mm, height: 40 * mm))
                let x = card.minX + 49 * mm, width = 47 * mm
                write("Что внутри стен".tr, CGRect(x: x, y: card.minY + 9 * mm, width: width, height: 15 * mm), 16, .bold, ink)
                write("Наведите камеру телефона: фото труб и проводов, отделка по комнатам.".tr, CGRect(x: x, y: card.minY + 24 * mm, width: width, height: 15 * mm), 9, .regular, ink)
                write("Перед сверлением проверьте место детектором.".tr, CGRect(x: x, y: card.minY + 40 * mm, width: width, height: 10 * mm), 8, .regular, muted)
            }
        }
        let url = ExportFiles.url("Наклейка на щиток".tr + ".pdf")
        do { try data.write(to: url, options: .atomic); return url } catch { return nil }
    }
}
