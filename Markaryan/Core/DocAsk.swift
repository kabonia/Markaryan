import Foundation

// MARK: - «Сначала спросит»: два вопроса с готовыми ответами до расчёта
// Вопросы задаёт ИИ, прочитав файл. Не спросил — спрашиваем главное сами: чьи материалы и что считать. О том, что человек уже
// сказал в задании, не спрашиваем. Чистый Foundation (Tests/Smeta).

struct DocAsk: Identifiable, Equatable {
    struct Answer: Equatable {
        /// На кнопке. Русский ключ или слова ИИ.
        let title: String
        /// Что добавить к заданию; пусто — ответ ничего не меняет («Не решил»).
        let words: String
    }

    /// Русский ключ или слова ИИ.
    let question: String
    let answers: [Answer]
    var id: String { question }

    static let most = 2

    private static let materials = DocAsk(question: "Чьи материалы?", answers: [
        Answer(title: "Мои", words: "Материалы покупаю сам"), Answer(title: "Мастера", words: "Материалы покупают мастера"), Answer(title: "Не решил", words: "")])
    private static let scope = DocAsk(question: "Что считаем?", answers: [
        Answer(title: "Всё", words: ""), Answer(title: "Только работы", words: "Посчитай только работы, без материалов"), Answer(title: "Только материалы", words: "Посчитай только материалы, без работ")])

    /// `questions` и `answers` — от сервера, ответы по порядку вопросов; прежний сервер ответов не присылает — на такой вопрос отвечают
    /// голосом, кнопок у него нет.
    static func list(questions: [String], answers: [[String]], wish: String) -> [DocAsk] {
        var out = questions.enumerated().map { index, question in
            DocAsk(question: question, answers: (answers.indices.contains(index) ? answers[index] : []).map { Answer(title: $0, words: question + " " + $0) })
        }
        let said = SmetaMatch.normalize(wish), asked = SmetaMatch.normalize(questions.joined(separator: " "))
        if out.count < most, !SmetaMatch.has(said + " " + asked, "материал|material|材料|только работ|labou?r only|only labou?r|mano de obra|人工") { out.append(materials) }
        if out.count < most, !SmetaMatch.has(said + " " + asked, "работ|\\bвсе\\b|(только|считай) материал|materials|works|only|solo|everything|\\btodo\\b|只|全部") { out.append(scope) }
        return Array(out.prefix(most))
    }

    /// Ответы одной строкой к заданию: «Материалы покупаю сам. Посчитай только работы…».
    static func words(_ asks: [DocAsk], _ picked: [String: Int], tr: (String) -> String) -> String {
        asks.compactMap { ask in picked[ask.id].flatMap { ask.answers.indices.contains($0) ? ask.answers[$0].words : nil } }.filter { !$0.isEmpty }.map(tr).joined(separator: ". ")
    }

    /// На все вопросы с кнопками ответили.
    static func isDone(_ asks: [DocAsk], _ picked: [String: Int]) -> Bool { asks.allSatisfy { $0.answers.isEmpty || picked[$0.id] != nil } }
}

// MARK: - Архив с проектом

/// Проект часто присылают архивом: достаём из него всё, что умеем читать.
enum ProjectZip {
    static let kinds: Set<String> = ["pdf", "xlsx", "xlsm", "docx", "jpg", "jpeg", "png", "heic", "txt", "csv", "rtf"]

    /// Имена файлов по порядку; служебное — мимо.
    static func files(_ names: [String]) -> [String] { own(names).filter(reads) }

    /// Что из архива не прочитать: старый Excel, чертежи CAD, архив в архиве — об этом надо сказать.
    static func skipped(_ names: [String]) -> [String] { own(names).filter { !reads($0) } }

    private static func own(_ names: [String]) -> [String] {
        names.filter { name in
            let last = name.split(separator: "/").last ?? ""
            return !name.hasSuffix("/") && !name.hasPrefix("__MACOSX") && !last.hasPrefix(".") && !last.hasPrefix("~$") && !["thumbs.db", "desktop.ini"].contains(last.lowercased())
        }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private static func reads(_ name: String) -> Bool { name.lastIndex(of: ".").map { kinds.contains(name[name.index(after: $0)...].lowercased()) } == true }

    /// Имя для человека; русские буквы старых архивов не читаются — «Файл 3».
    static func title(_ name: String, _ index: Int, word: String = "Файл") -> String {
        let last = name.split(separator: "/").last.map(String.init) ?? name
        guard last.contains("\u{FFFD}") else { return last }
        let ext = last.split(separator: ".").last.map(String.init) ?? "pdf"
        return word + " \(index + 1)." + ext
    }
}

// MARK: - «Откуда эта цифра»

/// Где искать строку сметы: листы документов, сначала те, что назвал сервер. Не назвал (прежний сервер) — короткий документ
/// просматриваем целиком.
struct DocSheetSource: Identifiable, Equatable {
    struct Page: Equatable {
        let doc: String
        /// С единицы.
        let sheet: Int
        let file: URL
    }

    /// Номер строки сметы.
    let id: String
    let name: String
    let unit: String
    let quantity: Double
    let pages: [Page]
    /// Лист назвал сервер — открываем сразу его; иначе ищем строку сами.
    let isKnown: Bool

    /// Столько листов читаем подряд, когда лист не назван: полминуты телефон ждать не заставит.
    static let most = 8

    /// `docs` — все документы сметы, у таблицы и текста листов нет. Назвали лист не из них (строка из Excel) — показывать нечего.
    init?(id: String, name: String, unit: String, quantity: Double, refs: [(doc: String, sheet: Int)], docs: [(doc: String, files: [URL])]) {
        let all = docs.flatMap { item in item.files.enumerated().map { Page(doc: item.doc, sheet: $0.offset + 1, file: $0.element) } }
        let named = refs.compactMap { ref in all.first { $0.sheet == ref.sheet && Self.served($0.doc) == ref.doc } }
        guard refs.isEmpty ? (1...Self.most).contains(all.count) : !named.isEmpty else { return nil }
        self.id = id
        self.name = name
        self.unit = unit
        self.quantity = quantity
        pages = named.isEmpty ? all : named
        isKnown = !named.isEmpty
    }

    /// Имя документа, как его пишет в ответе сервер: одиночные пробелы, до 120 знаков.
    private static func served(_ name: String) -> String {
        let clean = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return clean.isEmpty ? "Документ" : String(String.UnicodeScalarView(clean.unicodeScalars.prefix(120))).trimmingCharacters(in: .whitespaces)
    }
}
