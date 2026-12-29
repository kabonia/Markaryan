import Foundation

// MARK: - Папка рендеров варианта: MarkaryanPresentations/<вариант>
// Готовый кадр кладётся сразу, не дожидаясь остальных: приложение закрыли — оплаченное уже в комнате. Имя у каждого нового
// кадра своё: по прежнему имени экраны показали бы прежнюю картинку. Новое пишем рядом и меняем папку целиком: не хватило
// места — прежние картинки на месте. Только Foundation (Tests/Room).

enum PresentationFiles {
    struct Shot {
        var title: String
        /// Номер ракурса; nil — по порядку.
        var shot: Int?
        var exact = false
        /// Кадр уже лежит в папке варианта под этим именем.
        var file: String?
        /// JPEG нового кадра.
        var data: () -> Data?
    }

    private static func fresh(_ folder: URL) -> URL { folder.deletingLastPathComponent().appendingPathComponent(folder.lastPathComponent + "-new", isDirectory: true) }

    /// Собрать новую папку рядом с `folder`. Сжатие и запись — не на главном потоке.
    static func prepare(_ folder: URL, pdf: URL?, shots: [Shot], now: Date = Date()) throws -> [SavedPresentation.Picture] {
        let fm = FileManager.default, fresh = fresh(folder), stamp = Int(now.timeIntervalSince1970 * 1000)
        do {
            try? fm.removeItem(at: fresh)
            try fm.createDirectory(at: fresh, withIntermediateDirectories: true)
            if let pdf { try fm.copyItem(at: pdf, to: fresh.appendingPathComponent(pdf.lastPathComponent)) }
            var saved: [SavedPresentation.Picture] = []
            for (index, shot) in shots.enumerated() {
                var name = shot.file ?? ""
                if name.isEmpty || (try? fm.copyItem(at: folder.appendingPathComponent(name), to: fresh.appendingPathComponent(name))) == nil {
                    guard let data = shot.data() else { continue }
                    name = "picture-\((shot.shot ?? index) + 1)-\(stamp).jpg"
                    // Рендеры дорисовываются и в фоне: файл с полной защитой при заблокированном экране не записать.
                    try data.write(to: fresh.appendingPathComponent(name), options: StoreFiles.writing)
                }
                saved.append(SavedPresentation.Picture(title: shot.title, file: name, shot: shot.shot, exact: shot.exact ? true : nil))
            }
            return saved
        } catch {
            try? fm.removeItem(at: fresh)
            throw error
        }
    }

    /// Собранную папку — на место прежней.
    static func swap(_ folder: URL) throws {
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.moveItem(at: fresh(folder), to: folder)
    }
}
