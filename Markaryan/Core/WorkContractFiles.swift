import Foundation

// MARK: - Личное к договору — только на этом iPhone
//
// Паспорта вписывают, только если сами хотят. Они, телефон мастера и подписанная бумага лежат в своей папке и в запись
// объекта не попадают: ни второму участнику, ни на сервер, ни в файл копии объекта они не уходят.
// Только Foundation: проверяется тестами (Tests/WorkContract).

struct ContractPapers: Codable, Equatable {
    /// Паспорт стороны — как его пишут в договор.
    struct Passport: Codable, Equatable {
        /// Серия и номер.
        var number = ""
        /// Кем и когда выдан.
        var issued = ""
        /// Адрес регистрации.
        var address = ""

        var isEmpty: Bool { [number, issued, address].allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }

        init(number: String = "", issued: String = "", address: String = "") { self.number = number; self.issued = issued; self.address = address }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init(number: (try? c.decode(String.self, forKey: .number)) ?? "", issued: (try? c.decode(String.self, forKey: .issued)) ?? "",
                      address: (try? c.decode(String.self, forKey: .address)) ?? "")
        }
    }

    var masterPhone = ""
    var owner = Passport()
    var master = Passport()

    var isEmpty: Bool { masterPhone.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && owner.isEmpty && master.isEmpty }

    init(masterPhone: String = "", owner: Passport = Passport(), master: Passport = Passport()) {
        self.masterPhone = masterPhone; self.owner = owner; self.master = master
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(masterPhone: (try? c.decode(String.self, forKey: .masterPhone)) ?? "", owner: (try? c.decode(Passport.self, forKey: .owner)) ?? Passport(),
                  master: (try? c.decode(Passport.self, forKey: .master)) ?? Passport())
    }
}

/// Папка объекта: `WorkContracts/<объект>/<договор>/`. Удалили объект — уходит вся папка (`removeAll`).
struct ContractFiles {
    let object: UUID

    /// Для тестов — своя папка.
    nonisolated(unsafe) static var rootOverride: URL?

    static var root: URL {
        rootOverride ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("WorkContracts", isDirectory: true)
    }

    private var home: URL { Self.root.appendingPathComponent(object.uuidString, isDirectory: true) }
    private func folder(_ id: UUID) -> URL { home.appendingPathComponent(id.uuidString, isDirectory: true) }
    private func papersURL(_ id: UUID) -> URL { folder(id).appendingPathComponent("papers.json") }

    // MARK: Паспорта и телефон

    func papers(_ id: UUID) -> ContractPapers {
        (try? Data(contentsOf: papersURL(id))).flatMap { try? JSONDecoder().decode(ContractPapers.self, from: $0) } ?? ContractPapers()
    }

    /// Записать; всё стёрли — файла не остаётся. false — не записалось (нет места).
    @discardableResult
    func save(_ papers: ContractPapers, for id: UUID) -> Bool {
        guard !papers.isEmpty else {
            try? FileManager.default.removeItem(at: papersURL(id))
            return true
        }
        guard let data = try? JSONEncoder().encode(papers), write(data, to: papersURL(id), of: id) else { return false }
        // Паспорта не уходят и в копию телефона в облаке.
        #if canImport(Darwin)
        var url = papersURL(id), values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        #endif
        return true
    }

    // MARK: Подписанная бумага

    /// Файл подписанной копии; nil — её приложили на другом телефоне.
    func signedURL(_ contract: WorkContract) -> URL? {
        guard let copy = contract.signedCopy else { return nil }
        let url = folder(contract.id).appendingPathComponent(copy.file)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Записать подписанный PDF. false — не записалось.
    func keepSigned(_ data: Data, copy: WorkContract.SignedCopy, for id: UUID) -> Bool {
        write(data, to: folder(id).appendingPathComponent(copy.file), of: id)
    }

    /// Убрать прежние копии: в папке остаётся только `keep` (nil — ни одной).
    func dropSigned(of id: UUID, except keep: WorkContract.SignedCopy?) {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder(id).path)) ?? [] where name.hasSuffix(".pdf") && name != keep?.file {
            try? FileManager.default.removeItem(at: folder(id).appendingPathComponent(name))
        }
    }

    private func write(_ data: Data, to url: URL, of id: UUID) -> Bool {
        do {
            try FileManager.default.createDirectory(at: folder(id), withIntermediateDirectories: true)
            // Телефон заблокирован — файл не прочитать.
            #if canImport(Darwin)
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            #else
            try data.write(to: url, options: .atomic)
            #endif
            return true
        } catch {
            return false
        }
    }

    // MARK: Удаление и копии

    func remove(_ id: UUID) { try? FileManager.default.removeItem(at: folder(id)) }

    /// Объект удалили: ни паспортов, ни подписанных бумаг на телефоне не остаётся.
    func removeAll() { try? FileManager.default.removeItem(at: home) }

    /// Убрать папки договоров, которых в объекте больше нет: договор удалили на другом телефоне.
    func sweep(keeping alive: Set<UUID>) {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? [] {
            guard let id = UUID(uuidString: name), !alive.contains(id) else { continue }
            remove(id)
        }
    }

    /// Договор переехал в другой объект этого iPhone («Без объекта» → объект): его папка — следом. Там уже своя — не трогаем.
    func hand(_ id: UUID, to target: ContractFiles) {
        let from = folder(id), to = target.folder(id)
        guard FileManager.default.fileExists(atPath: from.path), !FileManager.default.fileExists(atPath: to.path) else { return }
        try? FileManager.default.createDirectory(at: target.home, withIntermediateDirectories: true)
        try? FileManager.default.moveItem(at: from, to: to)
    }

    /// Копия объекта на этом же iPhone: у её договоров свои номера — личное и подписанные бумаги переписываются к ним.
    /// `old` — договоры исходного объекта, `new` — те же по порядку в копии.
    func carry(_ old: [WorkContract], to target: ContractFiles, _ new: [WorkContract]) {
        for (source, twin) in zip(old, new) {
            target.save(papers(source.id), for: twin.id)
            guard let copy = twin.signedCopy, let url = signedURL(source), let data = try? Data(contentsOf: url) else { continue }
            _ = target.keepSigned(data, copy: copy, for: twin.id)
        }
    }
}
