import Foundation

// MARK: - Корзина отмены: файлы удалённого, пока на экране «Отменить»
//
// Удалили смету, 3D‑модель, обход дома или предложение — файлы сразу уходят со своих мест сюда (перенос на том же диске
// мгновенный, даже если это сотни мегабайт), поэтому все списки перечитываются как обычно. «Отменить» кладёт их обратно
// вместе с записью журнала DataLedger. Время вышло — оплаченное переезжает в «Оплаченные» (PaidArchive), остальное
// стирается. Приложение закрыли, пока плашка была видна, — `sweep` доделает при следующем запуске.
// Только Foundation (Tests/UndoTrash).

enum UndoTrash {
    /// Номер запуска: оставшееся от прошлого запуска отличаем от удалённого только что. Тесты подменяют.
    static var session = UUID()

    static var root: URL { UserDataPaths.base.appendingPathComponent("UndoTrash", isDirectory: true) }
    static func folder(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }

    /// Опись одного удаления.
    struct Entry: Codable, Identifiable, Equatable, Sendable {
        var id = UUID()
        var at = Date()
        var session: UUID
        /// Данные приложения (смета, модель, файл «Моих файлов»); nil — просто файлы, их архив не ждёт.
        var kind: UserDataKind?
        var key = ""
        var title = ""
        var projectName: String?
        /// Запись журнала: чьё это и когда сделано.
        var owner: UUID?
        var madeAt: Date?
        var files: [Item] = []
    }

    struct Item: Codable, Equatable, Sendable {
        /// Подпапка в корзине: имя файла остаётся своим.
        var slot: Int
        var place: Place
        /// Путь от папки `place`: после обновления приложения полный путь другой.
        var path: String
        /// Настройки рядом с оплаченным (состав сметы, закупка): возвращаются вместе с ним, но в «Оплаченные» не идут.
        var extra: Bool
        var name: String { (path as NSString).lastPathComponent }
    }

    enum Place: String, Codable, Sendable { case support, documents }

    // MARK: Убрать

    /// Данные вида: после срока оплаченное уйдёт в «Оплаченные». `extra` — служебные файлы рядом. nil — удалять нечего.
    @discardableResult
    static func put(_ target: DeletionTarget, projectName: String? = nil, extra: [URL] = []) -> Entry? {
        var entry = Entry(session: session, kind: target.kind, key: target.key, title: target.title, projectName: projectName)
        entry.owner = DataLedger.project(of: target.kind, key: target.key)
        entry.madeAt = entry.owner.flatMap { owner in
            DataLedger.entries(project: owner).last { $0.kind == target.kind && $0.key == target.key }?.at
        }
        guard let moved = move(target.paths, extra: extra, entry) else { return nil }
        DataLedger.forget(target.kind, key: target.key)
        return moved
    }

    /// Просто файлы и папки (фото проверки, PDF предложения, обход дома).
    @discardableResult
    static func put(files: [URL]) -> Entry? { move(files, extra: [], Entry(session: session)) }

    private static func move(_ files: [URL], extra: [URL], _ blank: Entry) -> Entry? {
        let fm = FileManager.default
        var entry = blank
        var sources: [URL] = []
        for (url, isExtra) in files.map({ ($0, false) }) + extra.map({ ($0, true) }) where fm.fileExists(atPath: url.path) {
            guard let spot = spot(url) else { continue }
            entry.files.append(Item(slot: sources.count, place: spot.place, path: spot.path, extra: isExtra))
            sources.append(url)
        }
        guard !sources.isEmpty else { return nil }
        // Сначала опись, потом перенос: приложение закроют посередине — при запуске есть по чему закончить.
        guard write(entry) else { return nil }
        var moved = 0
        for (item, source) in zip(entry.files, sources) {
            let place = location(item, in: entry.id)
            try? fm.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
            if (try? fm.moveItem(at: source, to: place)) != nil { moved += 1 }
        }
        guard moved > 0 else { try? fm.removeItem(at: folder(entry.id)); return nil }
        return entry
    }

    // MARK: Вернуть

    /// «Отменить»: файлы — на свои места, запись журнала — тоже. Место успело занять новое — его не затираем.
    @discardableResult
    static func restore(_ id: UUID) -> Bool {
        let fm = FileManager.default
        guard let entry = read(id) else { return false }
        var back = 0
        for item in entry.files {
            let source = location(item, in: id), home = original(item)
            guard fm.fileExists(atPath: source.path) else { continue }
            try? fm.createDirectory(at: home.deletingLastPathComponent(), withIntermediateDirectories: true)
            if moveBack(source, to: home) { back += 1 }
        }
        if back > 0, let kind = entry.kind, let owner = entry.owner {
            DataLedger.record(kind, key: entry.key, project: owner, at: entry.madeAt ?? entry.at)
        }
        // Что вернуть не удалось (место занято) — не теряем: оплаченное уходит в «Оплаченные».
        finish(id)
        return back > 0
    }

    /// На своё место. Хранилища создают папку записи, стоит на неё посмотреть, — такая пустая папка не «занятое место»:
    /// возвращаем в неё то, чего в ней нет.
    private static func moveBack(_ source: URL, to home: URL) -> Bool {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: home.path, isDirectory: &isDir) else { return (try? fm.moveItem(at: source, to: home)) != nil }
        var fromDir: ObjCBool = false
        guard isDir.boolValue, fm.fileExists(atPath: source.path, isDirectory: &fromDir), fromDir.boolValue else { return false }
        var moved = false
        for name in (try? fm.contentsOfDirectory(atPath: source.path)) ?? [] {
            let target = home.appendingPathComponent(name)
            guard !fm.fileExists(atPath: target.path) else { continue }
            if (try? fm.moveItem(at: source.appendingPathComponent(name), to: target)) != nil { moved = true }
        }
        return moved
    }

    // MARK: Закончить

    /// Время вышло: оплаченное — в «Оплаченные», остальное — стереть. Большие папки — зовите не с главного потока.
    static func finish(_ id: UUID) {
        // Описи нет или её писала более новая версия — не знаем, что это: чужое не стираем.
        guard let entry = read(id) else { return }
        if let kind = entry.kind, let archive = kind.archiveKind(key: entry.key) {
            let files = paidFiles(entry, kind)
            if !files.isEmpty {
                PaidArchive.keep(kind: archive, title: entry.title, ref: kind.archiveRef(key: entry.key), files: files,
                                 projectName: entry.projectName, move: true)
            }
        }
        try? FileManager.default.removeItem(at: folder(id))
    }

    /// При запуске: доделать удаления, чьё время не успело выйти в прошлый раз. Удалённое в этом запуске не трогает.
    static func sweep() {
        for entry in entries() where entry.session != session { finish(entry.id) }
    }

    /// Всё, что сейчас в корзине.
    static func entries() -> [Entry] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return names.compactMap { UUID(uuidString: $0) }.compactMap(read).sorted { $0.at < $1.at }
    }

    /// Оплаченный результат среди перенесённого — по тем же правилам, что у удаления без отмены (UserDataPaths.paidFiles).
    private static func paidFiles(_ entry: Entry, _ kind: UserDataKind) -> [URL] {
        let fm = FileManager.default
        var out: [URL] = []
        for item in entry.files where !item.extra {
            let url = location(item, in: entry.id)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                let names = ((try? fm.contentsOfDirectory(atPath: url.path)) ?? []).sorted(by: UserDataPaths.natural)
                out += names.filter { UserDataPaths.keepsFile(kind, name: $0) }.map { url.appendingPathComponent($0) }
            } else if kind != .roomLook || !item.name.hasSuffix(".base.jpg") {
                out.append(url)
            }
        }
        return out
    }

    // MARK: Пути и опись

    private static func location(_ item: Item, in id: UUID) -> URL {
        folder(id).appendingPathComponent(String(item.slot), isDirectory: true).appendingPathComponent(item.name)
    }

    private static func original(_ item: Item) -> URL {
        (item.place == .support ? UserDataPaths.base : UserDataPaths.documents).appendingPathComponent(item.path)
    }

    /// Где файл лежит относительно папок приложения; nil — не наш. Списки папок отдают путь и через /private/var.
    private static func spot(_ url: URL) -> (place: Place, path: String)? {
        let path = url.resolvingSymlinksInPath().path
        for (place, base) in [(Place.support, UserDataPaths.base), (.documents, UserDataPaths.documents)] {
            let prefix = base.resolvingSymlinksInPath().path + "/"
            if path.hasPrefix(prefix), path.count > prefix.count { return (place, String(path.dropFirst(prefix.count))) }
        }
        return nil
    }

    private static func write(_ entry: Entry) -> Bool {
        let dir = folder(entry.id)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(entry) else { return false }
        return (try? data.write(to: dir.appendingPathComponent("entry.json"), options: .atomic)) != nil
    }

    private static func read(_ id: UUID) -> Entry? {
        guard let data = try? Data(contentsOf: folder(id).appendingPathComponent("entry.json")) else { return nil }
        return try? JSONDecoder().decode(Entry.self, from: data)
    }
}
