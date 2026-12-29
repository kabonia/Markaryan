import Foundation
import Combine

// MARK: - Память голосового помощника: что он знает о человеке
// Факты из разговоров («меня зовут Анна», «ремонт в квартире на Ленина», «люблю светлый дуб») — `AssistantMemoryStore`
// (Core/AssistantBrain.swift): сервер в ответе говорит, что запомнить и что забыть. Хранится только на телефоне —
// Application Support/assistant-memory.json (UserDataPaths.assistantMemory), вне резервных копий; «Забыть всё» и удаление
// всех данных стирают файл.
// Здесь же — образ помощника: имя (по умолчанию «Ника» у женского голоса, «Макс» у мужского) и обращение «ты» / «вы»;
// «Запоминать, что вам нравится» (новое — через «Запомнить это?» в панели) и что из объекта помощник видит (`AssistantAccess`).

@MainActor final class AssistantMemory: ObservableObject {
    static let shared = AssistantMemory()

    /// Как помощник обращается к человеку.
    enum Address: String, CaseIterable, Identifiable {
        case auto, ty, vy
        var id: String { rawValue }
        var title: String {
            switch self {
            case .auto: return "Авто"
            case .ty: return "На «ты»"
            case .vy: return "На «вы»"
            }
        }
    }

    /// Факт для списка «Что помощник знает обо мне».
    struct Item: Identifiable, Hashable {
        let id: String
        let text: String
        let date: Date?
    }

    @Published private(set) var memory: AssistantMemoryStore

    /// Своё имя помощника; пустое — имя по голосу («Ника» / «Макс»).
    @Published var customName: String {
        didSet { UserDefaults.standard.set(customName.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Self.nameKey) }
    }

    @Published var address: Address {
        didSet { UserDefaults.standard.set(address.rawValue, forKey: Self.addressKey) }
    }

    /// «Запоминать, что вам нравится»: выключено — новое не предлагается и не запоминается (то, что уже помнит, остаётся).
    @Published var learns: Bool {
        didSet { UserDefaults.standard.set(learns, forKey: Self.learnsKey) }
    }

    /// Что из открытого объекта помощник получает в запросе.
    @Published var access: AssistantAccess {
        didSet {
            let defaults = UserDefaults.standard
            defaults.set(access.money, forKey: Self.seesMoneyKey)
            defaults.set(access.photos, forKey: Self.seesPhotosKey)
            defaults.set(access.team, forKey: Self.seesTeamKey)
        }
    }

    nonisolated static let nameKey = "assistant.name"
    nonisolated static let addressKey = "assistant.address"
    nonisolated static let learnsKey = "assistant.learns"
    nonisolated static let seesMoneyKey = "assistant.sees.money"
    nonisolated static let seesPhotosKey = "assistant.sees.photos"
    nonisolated static let seesTeamKey = "assistant.sees.team"

    private init() {
        let defaults = UserDefaults.standard
        customName = defaults.string(forKey: Self.nameKey) ?? ""
        address = Address(rawValue: defaults.string(forKey: Self.addressKey) ?? "") ?? .auto
        learns = defaults.object(forKey: Self.learnsKey) as? Bool ?? true
        access = AssistantAccess(money: defaults.object(forKey: Self.seesMoneyKey) as? Bool ?? true,
                                 photos: defaults.object(forKey: Self.seesPhotosKey) as? Bool ?? true,
                                 team: defaults.object(forKey: Self.seesTeamKey) as? Bool ?? true)
        memory = Self.load()
    }

    // MARK: Образ

    /// Имя помощника по умолчанию для голоса: женский — «Ника», мужской — «Макс».
    static func defaultName(voice: String) -> String { (voice == "male" ? "Макс" : "Ника").tr }

    /// Как помощника зовут сейчас.
    var name: String { name(voice: HumanVoice.voiceSetting) }

    /// Имя, которым представится этот голос: своё имя человека или «Ника» / «Макс».
    func name(voice: String) -> String {
        let own = customName.trimmingCharacters(in: .whitespacesAndNewlines)
        return own.isEmpty ? Self.defaultName(voice: voice) : String(own.prefix(24))
    }

    /// Имя для «Спросить Нику»: своё имя не склоняем.
    var askName: String {
        let own = customName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard own.isEmpty else { return String(own.prefix(24)) }
        return (HumanVoice.voiceSetting == "male" ? "Макса" : "Нику").tr
    }

    /// Обращение для сервера: "ty", "vy" или nil (решает помощник по разговору).
    var addressCode: String? {
        switch address {
        case .auto: return nil
        case .ty: return "ty"
        case .vy: return "vy"
        }
    }

    // MARK: Факты

    /// Что помощник знает — новые сверху.
    var items: [Item] {
        memory.facts.map { Item(id: String(describing: $0.id), text: $0.text, date: $0.createdAt) }.reversed()
    }

    /// Факты для запроса к серверу (не больше 40 и 3000 знаков — так принимает сервер).
    func promptFacts(limit: Int = 40) -> [String] {
        var out: [String] = []
        var total = 0
        for fact in memory.promptFacts(limit: limit) {
            let text = String(fact.prefix(300))
            guard total + text.count <= 3000 else { break }
            total += text.count
            out.append(text)
        }
        return out
    }

    /// Применить ответ помощника: запомнить новое, забыть то, что человек попросил забыть.
    func apply(remember: [String], forget: [String]) {
        let add = remember.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let drop = forget.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !add.isEmpty || !drop.isEmpty else { return }
        memory.merge(remember: add, forget: drop)
        save()
    }

    /// Ответ помощника: забыть — сразу; запомнить — сразу, только если человек сам попросил («запомни…»). Иначе
    /// возвращает, что предложить карточкой «Запомнить это?» (выключено «Запоминать» — ничего).
    @discardableResult
    func learn(remember: [String], forget: [String], said: String) -> [String] {
        apply(remember: [], forget: forget)
        guard learns, !remember.isEmpty else { return [] }
        if AssistantMemoryOffer.asked(said) {
            apply(remember: remember, forget: [])
            return []
        }
        return remember
    }

    /// Забыть один факт (× в списке); «Отменить» возвращает его на место.
    func remove(id: String) {
        guard let index = memory.facts.firstIndex(where: { String(describing: $0.id) == id }) else { return }
        let fact = memory.facts.remove(at: index)
        save()
        UndoCenter.shared.offer("Забыто") { [self] in
            memory.facts.putBack(fact, at: index)
            save()
        }
    }

    /// «Стереть всё»: факты, кэш голоса, разговоры и журнал «Что сделала Ника». Имя помощника и обращение остаются.
    func clear() {
        memory = AssistantMemoryStore()
        // Через ту же очередь, что и запись: отложенное сохранение не вернёт стёртый файл.
        Self.disk.async { DataDeletion.removePersonalData() }
        VoiceAssistantModel.shared.forgetConversation()
    }

    /// Файл стёрт снаружи (удаление всех данных) — перечитать.
    func reload() { memory = Self.load() }

    // MARK: Диск

    private static func load() -> AssistantMemoryStore {
        excludeStoredFileFromBackup()
        return StoreFiles.value(AssistantMemoryStore.self, at: UserDataPaths.assistantMemory) ?? AssistantMemoryStore()
    }

    /// Файл прежних версий мог лежать в резервной копии — убрать его оттуда сразу, не дожидаясь новой записи. Зовётся и
    /// при запуске приложения (HelperCenter): помощника могут ни разу не открыть.
    nonisolated static func excludeStoredFileFromBackup() {
        let url = UserDataPaths.assistantMemory
        disk.async {
            guard FileManager.default.fileExists(atPath: url.path) else { return }
            excludeFromBackup(url)
        }
    }

    private func save() {
        let snapshot = memory
        let url = UserDataPaths.assistantMemory
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        // Записи по очереди: последняя память ложится последней.
        Self.disk.async {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            // Атомарная запись подменяет файл и теряет отметку — ставим её после каждой записи.
            Self.excludeFromBackup(url)
        }
    }

    /// Память — только на этом iPhone: не в резервной копии iCloud или компьютера и не на новом телефоне из неё.
    nonisolated private static func excludeFromBackup(_ url: URL) {
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var target = url
        try? target.setResourceValues(values)
    }

    nonisolated private static let disk = DispatchQueue(label: "assistant.memory.disk", qos: .utility)
}
