import Foundation

// MARK: - Простые просьбы по‑испански и по‑китайски — без сети
// Разбор фраз (`AssistantParser`) знает русский и английский. Здесь — то, что приложение обещает понять без связи на двух других
// языках: открыть место, записать задачу, трату, запись, замечание и покупку, отметить оплату, перенести срок, позвонить, найти
// магазин. Правка комнаты («quita la alfombra», «把床转一下») переводится словарём и разбирается тем же разбором: второго нет.
// Имена мест — те, что на экране (`AssistantContext.features`). Не узнали хоть слово — молчим: ответит помощник. Проверка —
// Tests/NikaTongues.

enum NikaTongues {
    enum Tongue: Equatable, Sendable { case spanish, chinese }

    /// На каком языке сказано; nil — русский, английский или не узнали.
    static func tongue(_ text: String, features: [String: String] = [:]) -> Tongue? {
        if text.unicodeScalars.contains(where: { (0x400...0x52F).contains($0.value) }) { return nil }
        if isChinese(text) { return .chinese }
        if text.contains(where: { "¿¡ñáéíóúüÑÁÉÍÓÚÜ".contains($0) }) || Spanish(text).words.contains(where: Spanish.sure.contains) { return .spanish }
        // Одно имя места без глагола — «Compras», «Tareas»: по языку самого приложения.
        return features["estimate"].map { Spanish($0).words == ["presupuesto"] } == true ? .spanish : nil
    }

    static func isChinese(_ text: String) -> Bool { text.unicodeScalars.contains { (0x3400...0x9FFF).contains($0.value) } }

    /// План шагов; nil — не наш язык или не поняли.
    static func plan(_ text: String, context: AssistantContext, now: Date, calendar: Calendar) -> AssistantPlan? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count <= 300, let tongue = Self.tongue(clean, features: context.features) else { return nil }
        let scene = Scene(context: context, now: now, calendar: calendar, tongue: tongue)
        let named = tongue == .spanish ? Spanish(clean).find(scene) : Chinese(clean).find(scene)
        let found = scene.look(clean, named: named) ?? named
        if let found, !found.steps.isEmpty { return AssistantPlan(said: text, steps: found.steps, confidence: found.confidence) }
        // Язык ясен, а просьба — нет: спросим помощника. Дальше разбирать нельзя: «compré 20 sacos de cemento» по‑английски — расчёт бетона.
        guard tongue == .chinese || Spanish(clean).isSure else { return nil }
        return AssistantPlan(said: text, steps: [AssistantStep(command: .ask(clean), title: clean)], confidence: 0.2)
    }

    /// Что нужно правилам, кроме самой фразы.
    fileprivate struct Scene {
        let context: AssistantContext
        let now: Date
        let calendar: Calendar
        let tongue: Tongue

        /// Подпись шага на языке фразы: по‑испански или по‑китайски.
        func pick(_ es: String, _ zh: String) -> String { tongue == .spanish ? es : zh }

        func open(_ id: String) -> Found {
            let name = context.features[id] ?? AppGuide.place(id)?.en ?? AppGuide.tab(id).map { AppGuide.name($0).en } ?? id
            return Found(AppGuide.command(id), pick("Abro: \(name)", "打开：\(name)"))
        }

        func task(_ text: String) -> Found? {
            let dated = NikaWhen.find(in: text, now: now, calendar: calendar)
            let title = NikaTongues.capital(dated?.rest ?? text)
            // «Recuérdame mañana» — а о чём, не сказали.
            guard !title.isEmpty else { return nil }
            var found = Found(.task(NikaTongues.capital(text)), pick("Tarea: \(NikaTongues.capital(text))", "任务：\(text)"))
            if let when = dated?.when { found.steps[0].deed = .task(title, when: when, who: nil) }
            return found
        }

        func note(_ text: String) -> Found? {
            let text = NikaTongues.capital(text)
            return text.isEmpty ? nil : Found(.note(text), pick("Nota: \(text)", "记录：\(text)"))
        }

        func spend(_ value: Double, _ about: String) -> Found? {
            guard value > 0, value < 1e12 else { return nil }
            let sum = AssistantVocabulary.money(value)
            return Found(.spend(value, item: about.isEmpty ? nil : NikaTongues.item(about, tongue)), pick("Anoto el gasto: \(sum)", "记一笔支出：\(sum)"))
        }

        /// «Как в спальне», «что решили», «фото труб»; место с «фото» в названии остаётся местом.
        func look(_ text: String, named: Found?) -> Found? {
            guard let look = NikaLook.deed(text, rooms: context.roomNames, current: context.currentRoom) else { return nil }
            if case .photo = look {
                guard named == nil || named?.steps.map(\.command) == [.openFeature("files")] else { return nil }
                return deed(look, .openFeature("files"), open("files").steps[0].title)
            }
            var found = deed(look, .ask(text), text)
            if !context.deeds { found.confidence = 0.3 }
            return found
        }

        func deed(_ deed: NikaDeed, _ command: AssistantCommand, _ title: String) -> Found {
            var found = Found(command, title)
            found.steps[0].deed = deed
            return found
        }

        func remark(_ text: String, room: String?) -> Found? {
            let text = NikaTongues.capital(text)
            return text.isEmpty ? nil : deed(.remark(text, room: room), .openFeature("newRemark"), pick("Observación: \(text)", "问题：\(text)"))
        }

        func buy(_ text: String) -> Found? {
            let list = NikaPurchase.list(text)
            return list.isEmpty ? nil : deed(.buy(list), .openFeature("purchase"), pick("A las compras: \(text)", "加入采购：\(text)"))
        }

        func paid(_ name: String) -> Found? {
            let name = NikaTongues.capital(name)
            return name.isEmpty ? nil : deed(.mark(NikaMark(name: name, kind: .payment)), .openFeature("payments"), pick("Pagado: \(name)", "已付款：\(name)"))
        }

        func mark(_ name: String, _ kind: NikaMark.Kind?) -> Found? {
            let name = NikaTongues.capital(name)
            guard !name.isEmpty || kind != nil else { return nil }
            return deed(.mark(NikaMark(name: name.isEmpty ? nil : name, kind: kind)), .openFeature((kind ?? .task).place), pick("Marco: \(name)", "标记：\(name)"))
        }

        func move(_ name: String, _ when: NikaWhen, said: String) -> Found {
            let name = NikaTongues.capital(name)
            return deed(.move(NikaMark(name: name.isEmpty ? nil : name, kind: .task), to: when), .openFeature("tasks"), said)
        }

        func reach(_ who: String, message: Bool, text: String? = nil, said: String) -> Found? {
            let text = text.map(NikaTongues.capital).flatMap { $0.isEmpty ? nil : $0 }
            let person = NikaTongues.person(who, tongue)
            if person.role == nil, person.trade == nil {
                // По имени: узнает телефон среди команды объекта.
                let name = who.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty, name.split(separator: " ").count <= 3, name.count <= 30 else { return nil }
                return deed(.reach(NikaReach(name: NikaTongues.capital(name), message: message, text: text)), .ask(said), said)
            }
            let command = AssistantCommand.contact(role: person.role, trade: person.trade, message: message)
            guard let text else { return Found(command, said) }
            return deed(.reach(NikaReach(role: person.role, trade: person.trade, message: true, text: text)), command, said)
        }

        /// Своя комната, названная во фразе целиком: «Dormitorio», «主卧». Длинное имя — раньше короткого.
        func room(in text: String) -> String? {
            let said = NikaTongues.fold(text)
            return context.roomNames.filter { !$0.isEmpty && said.contains(NikaTongues.fold($0)) }.max { $0.count < $1.count }
        }

        /// Комната или объект, названные целиком и без лишнего: «abre Casa del lago».
        func own(_ name: String) -> Found? {
            let key = NikaTongues.fold(name)
            guard !key.isEmpty, let hit = (context.roomNames + context.projectNames).first(where: { NikaTongues.fold($0) == key }) else { return nil }
            return Found(.openRoom(hit, part: nil), pick("Abro: \(hit)", "打开：\(hit)"))
        }

        /// Перевод словарём → тот же разбор, что у английской фразы. `said` — подпись: слова самого человека.
        func english(_ text: String, said: String, room: String?) -> Found? {
            var inner = context
            inner.english = true
            inner.features = [:]
            let plan = AssistantParser.known(text, context: inner, now: now, calendar: calendar)
            guard plan.confidence >= 0.5, !plan.steps.isEmpty else { return nil }
            var steps: [AssistantStep] = []
            for step in plan.steps {
                switch step.command {
                case .ask, .task, .note, .contact, .help: return nil
                case .openStudio(let project, let mode):
                    let title = plan.steps.count > 1 ? pick("Abro el estudio 3D", "打开 3D 工作室") : said
                    steps.append(AssistantStep(command: .openStudio(project: own(project, room), mode: mode), title: title))
                case .openRoom(let name, let part): steps.append(AssistantStep(command: .openRoom(own(name, room) ?? name, part: part), title: said))
                case .studio(let studio): steps.append(AssistantStep(command: .studio(named(studio, room)), title: said))
                default: steps.append(AssistantStep(command: step.command, title: said))
                }
            }
            return Found(steps: steps, confidence: plan.confidence)
        }

        /// Комната — словом человека: в плане она «Salón», а не «living».
        private func own(_ name: String?, _ room: String?) -> String? {
            guard let name else { return room }
            return (context.roomNames + context.projectNames).contains(name) ? name : room ?? name
        }

        private func named(_ command: StudioCommand, _ room: String?) -> StudioCommand {
            func own(_ said: String?) -> String? { self.own(said, room) }
            switch command {
            case .add(let kind, let r, let near): return .add(kind: kind, room: own(r), near: near)
            case .finish(let surface, let query, let r): return .finish(surface: surface, query: query, room: own(r))
            case .removeItem(let name, let r): return .removeItem(name: name, room: own(r))
            case .selectItem(let name, let r): return .selectItem(name: name, room: own(r))
            case .addWall(let r, let axis, let at): return .addWall(room: own(r), axis: axis, at: at)
            case .removeWall(let r, let number): return .removeWall(room: own(r), number: number)
            case .setWallLength(let r, let number, let meters): return .setWallLength(room: own(r), number: number, meters: meters)
            case .setCeilingHeight(let r, let meters): return .setCeilingHeight(room: own(r), meters: meters)
            case .addOpening(let kind, let r, let wall, let width): return .addOpening(kind: kind, room: own(r), wall: wall, width: width)
            case .removeOpening(let kind, let r, let wall): return .removeOpening(kind: kind, room: own(r), wall: wall)
            case .listItems(let r): return .listItems(room: own(r))
            case .listDetails(let r): return .listDetails(room: own(r))
            case .deleteRoom(let r): return .deleteRoom(room: own(r))
            default: return command
            }
        }
    }

    fileprivate struct Found {
        var steps: [AssistantStep]
        var confidence = 0.9
        init(steps: [AssistantStep], confidence: Double) { self.steps = steps; self.confidence = confidence }
        init(_ command: AssistantCommand, _ title: String) { steps = [AssistantStep(command: command, title: title)] }
    }

    // MARK: Слова обоих языков

    /// Строчными и без ударений: «Salón» и «salon» — одно. Для сравнения, не для показа.
    fileprivate static func fold(_ text: String) -> String {
        var out = ""
        for ch in text.lowercased().decomposedStringWithCanonicalMapping.unicodeScalars where !(0x300...0x36F).contains(ch.value) { out.unicodeScalars.append(ch) }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Слова человека — без знаков по краям и с заглавной буквы.
    fileprivate static func capital(_ text: String) -> String {
        let line = text.trimmingCharacters(in: CharacterSet(charactersIn: " ,.;:—–-«»\"“”¡!¿?，。：；、！？\n"))
        return line.prefix(1).uppercased() + line.dropFirst()
    }

    /// Статья бюджета: «azulejos» → «Отделка»; не узнали — как сказали.
    private static func item(_ about: String, _ tongue: Tongue) -> String? {
        var known = ""
        switch tongue {
        case .spanish: known = Spanish(about).words.compactMap { Spanish.glossary[$0] }.joined(separator: " ")
        case .chinese: known = Chinese.items.first { about.contains($0.0) }?.1 ?? ""
        }
        if !known.isEmpty, let item = AssistantVocabulary.spendItem(known), item != known { return item }
        return capital(about)
    }

    /// Кого зовут: роль (`ContactRole`) или специальность (`Trade`) — роль раньше: «jefe de obra» — прораб.
    private static func person(_ who: String, _ tongue: Tongue) -> (role: String?, trade: String?) {
        // По‑испански — с начала слова: «disenador» и «disenadora».
        let said = " " + fold(who) + " ", before = tongue == .spanish ? " " : ""
        let people = tongue == .spanish ? Spanish.people : Chinese.people
        guard let hit = people.first(where: { said.contains(before + $0.0) }) else { return (nil, nil) }
        return (hit.1, hit.2)
    }

    /// Имя места на экране или как ещё его зовут → id. Слово самой студии («материалы», «смета») в открытой студии — о ней.
    fileprivate static func place(_ key: String, _ scene: Scene, also: [(String, String)], fold: (String) -> String) -> String? {
        guard !key.isEmpty else { return nil }
        // Одно имя у двух мест — раньше то, что раньше в карте; вкладка — после мест.
        func order(_ id: String) -> Int { AppGuide.places.firstIndex { $0.id == id } ?? Int.max }
        let named = scene.context.features.filter { fold($0.value) == key }.map(\.key)
        let hit = named.min { order($0) < order($1) } ?? also.first { fold($0.0) == key }?.1
        guard let id = hit else { return nil }
        if scene.context.studioOpen, AppGuide.isInStudio(id) || AppGuide.place(id)?.studioWord == true { return nil }
        return id
    }
}

// MARK: - Испанский

extension NikaTongues {
    fileprivate struct Spanish {
        /// Как сказали и для сравнения: строчными, без ударений и знаков.
        let raw: [String]
        let words: [String]

        init(_ text: String) {
            var raw: [String] = [], words: [String] = []
            for piece in text.split(whereSeparator: \.isWhitespace).map(String.init) {
                let word = NikaTongues.fold(piece).trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.symbols))
                guard !word.isEmpty else { continue }
                raw.append(piece); words.append(word)
            }
            self.raw = raw; self.words = words
        }

        private init(raw: ArraySlice<String>, words: ArraySlice<String>) { self.raw = Array(raw); self.words = Array(words) }
        private func from(_ i: Int) -> Spanish { Spanish(raw: raw[min(i, raw.count)...], words: words[min(i, words.count)...]) }
        private func upTo(_ i: Int) -> Spanish { Spanish(raw: raw[..<max(0, i)], words: words[..<max(0, i)]) }
        var text: String { raw.joined(separator: " ") }
        /// Кого назвали — без знаков по краям.
        private var name: String { text.trimmingCharacters(in: .punctuationCharacters) }

        /// Сколько слов с начала занято: каждая группа — необязательная или обязательная часть просьбы.
        private func eat(_ from: Int, _ set: Set<String>) -> Int { from < words.count && set.contains(words[from]) ? from + 1 : from }
        private func eatAll(_ from: Int, _ set: Set<String>) -> Int { var i = from; while eat(i, set) > i { i += 1 }; return i }
        private func has(_ set: Set<String>) -> Bool { words.contains(where: set.contains) }
        private func phrase(_ text: String) -> Bool { (" " + words.joined(separator: " ") + " ").contains(" " + text + " ") }

        /// Испанский без сомнений: «¿…?», глагол из словаря первым или больше трети слов — испанские. «Add a café table», «call Las Palmas» — нет.
        var isSure: Bool {
            if text.contains(where: { "¿¡ñÑ".contains($0) }) { return true }
            guard let first = words.first(where: { !Self.hello.contains($0) }) else { return false }
            if Self.sure.contains(first) || Self.spent.contains(first) || Self.adds.contains(first) { return true }
            // «A» есть и в английском.
            return words.filter { $0 != "a" && (Self.sure.contains($0) || Self.quiet.contains($0)) }.count * 3 > words.count
        }

        // MARK: Правила

        func find(_ scene: Scene) -> Found? {
            var said = self
            while let first = said.words.first, Self.hello.contains(first), said.words.count > 1 { said = said.from(1) }
            guard let first = said.words.first else { return nil }
            if said.words.count <= 3, said.words.allSatisfy(Self.cancel.contains), said.has(Self.stop) { return Found(.cancel, "Cancelo") }
            if said.has(["operador", "operadora"]) || said.phrase("persona real") || said.phrase("agente humano") { return Found(.support(operator: true), "Llamo a un operador") }
            return said.places(scene) ?? said.records(first, scene) ?? said.people(first, scene) ?? said.shops(scene) ?? said.questions(first, scene) ?? said.studio(scene)
        }

        /// «Abre el presupuesto», «¿Dónde están mis tickets?», «Compras».
        private func places(_ scene: Scene) -> Found? {
            var lower = 0, upper = words.count
            while lower < upper - 1, Self.open.contains(words[lower]) || Self.quiet.contains(words[lower]) { lower += 1 }
            while upper - 1 > lower, Self.tail.contains(words[upper - 1]) { upper -= 1 }
            let asked = lower > 0
            // «Muestra la Casa entre pinos» — пример.
            if Self.key(text).contains("casa entre pinos") { return scene.open("example") }
            for from in 0...lower {
                let part = from == 0 ? self : self.from(from)
                let said = part.upTo(upper - from)
                if let id = NikaTongues.place(Self.key(said.text), scene, also: Self.places, fold: Self.key) { return scene.open(id) }
                if asked || said.words.count == words.count, let own = scene.own(said.text) { return own }
            }
            return nil
        }

        /// Задача, трата, запись, замечание, покупка, отметка, перенос, бюджет.
        private func records(_ first: String, _ scene: Scene) -> Found? {
            let adds = Self.adds.contains(first)
            if first == "recuerdame" || first == "recuerdanos" || first == "acuerdame" { return scene.task(from(eatAll(1, ["que", "de", "por", "favor"])).text) }
            if adds || first == "nueva" || first == "nuevo" {
                let noun = eatAll(1, ["una", "un", "la", "el", "nueva", "nuevo", "otra", "otro"])
                let what = noun < words.count ? words[noun] : ""
                let rest = from(eatAll(noun + 1, ["de", "que", "para", "sobre"]))
                if ["tarea", "recordatorio", "pendiente"].contains(what) { return scene.task(rest.text) }
                if ["observacion", "incidencia", "defecto", "problema", "fallo", "desperfecto"].contains(what), !rest.words.isEmpty { return scene.remark(rest.text, room: scene.room(in: rest.text)) }
                if ["nota"].contains(what) { return scene.note(rest.text) }
                if ["gasto"].contains(what), let sum = rest.amount() { return scene.spend(sum.value, sum.about) }
                // «Añade a las compras dos sacos», «añade pegamento a la lista».
                if let i = list() {
                    let before = from(eatAll(1, [])).upTo(i.lowerBound - 1), after = from(i.upperBound)
                    return scene.buy((before.words.isEmpty ? after : before).text)
                }
            }
            if ["tarea", "recordatorio"].contains(first), words.count > 1, raw[0].hasSuffix(":") { return scene.task(from(1).text) }
            if ["observacion", "incidencia", "defecto"].contains(first), words.count > 1, raw[0].hasSuffix(":") { return scene.remark(from(1).text, room: scene.room(in: text)) }
            if ["anota", "apunta", "registra", "nota", "escribe"].contains(first) {
                let i = eatAll(1, ["que", "en", "el", "la", "las", "diario", "notas", "bitacora"])
                let rest = from(i)
                if first != "escribe" || i > 1 {
                    // «Apunta 20 mil en azulejos» — трата, «anota: llegó el laminado» — запись.
                    if first != "nota", let sum = rest.amount(), sum.start == 0 { return scene.spend(sum.value, sum.about) }
                    return scene.note(rest.text)
                }
            }
            if first == "presupuesto" || Self.sets.contains(first) && words.dropFirst().prefix(2).contains("presupuesto"), let sum = amount(), sum.value >= 1000 {
                return Found(.budget(sum.value), "Presupuesto: \(AssistantVocabulary.money(sum.value))")
            }
            if words.prefix(3).contains(where: Self.spent.contains), !["cuanto", "cuantos", "que", "cuando"].contains(first) {
                if let sum = amount() {
                    // «Compré 20 sacos de cemento» — это сколько мешков, а не рублей: пусть назовут, сколько заплатили.
                    if has(["compre", "compramos", "comprado"]), sum.start == 0 || words[sum.start - 1] != "por" { return nil }
                    return scene.spend(sum.value, sum.about)
                }
                if has(["pague", "pagamos", "pagado"]), let i = words.firstIndex(where: Self.spent.contains) { return scene.paid(from(eatAll(i + 1, Self.articles)).text) }
            }
            // «Marca el anticipo como pagado», «marca el pago del anticipo».
            if ["marca", "marcar", "marque"].contains(first) {
                let kinds: [(Set<String>, NikaMark.Kind)] = [(["pagado", "pagada", "abonado"], .payment), (["comprado", "comprada", "comprados", "compradas"], .purchase), (["hecho", "hecha", "terminada", "terminado", "lista", "listo", "completada"], .task)]
                if let end = words.lastIndex(of: "como"), let kind = kinds.first(where: { $0.0.contains(words.last ?? "") })?.1 {
                    var i = eatAll(1, Self.articles)
                    if i < end, words[i] == "tarea" || words[i] == "pago" { i = eatAll(i + 1, Self.articles) }
                    return scene.mark(from(i).upTo(end - i).text, kind)
                }
                let i = eatAll(1, Self.articles)
                if i < words.count, words[i] == "pago" { return scene.paid(from(eatAll(i + 1, Self.articles)).text) }
            }
            // «Pásalo al viernes», «aplaza la tarea de la pintura al lunes».
            if ["pasalo", "pasala", "pasa", "mueve", "muevelo", "muevela", "aplaza", "aplazalo", "pospon", "posponlo", "traslada", "cambia"].contains(first),
               let hit = NikaWhen.find(in: text, now: scene.now, calendar: scene.calendar) {
                let left = Spanish(hit.rest)
                var name = left.from(left.eatAll(1, Self.articles.union(["tarea"])))
                // «Aplaza la pintura al» — без повисшего предлога.
                while let last = name.words.last, Self.articles.contains(last) || last == "para" || last == "hasta" { name = name.upTo(name.words.count - 1) }
                return scene.move(name.text, hit.when, said: text)
            }
            return nil
        }

        /// «…a las compras», «…a la lista (de la compra)», «…en la compra».
        private func list() -> Range<Int>? {
            for i in words.indices.dropFirst() where ["compras", "compra", "lista"].contains(words[i]) {
                var lower = i
                while lower > 1, ["a", "en", "la", "las", "al", "de", "lista"].contains(words[lower - 1]) { lower -= 1 }
                guard words[lower..<i].contains(where: { $0 == "a" || $0 == "en" || $0 == "al" }) else { continue }
                var upper = i + 1
                if words[i] == "lista" { while upper < words.count, ["de", "la", "las", "compra", "compras"].contains(words[upper]) { upper += 1 } }
                return lower..<upper
            }
            return nil
        }

        private func people(_ first: String, _ scene: Scene) -> Found? {
            let message = Self.writes.contains(first)
            guard message || Self.calls.contains(first), words.count > 1 else { return nil }
            var i = eatAll(1, ["un", "una", "mensaje", "sms", "whatsapp"])
            guard i < words.count, ["a", "al", "con"].contains(words[i]) else { return nil }
            i = eatAll(i + 1, Self.articles)
            // «Escribe al jefe de obra que llegaron los azulejos».
            var that: Int? = message ? words[i...].firstIndex(of: "que") : nil
            if message, that == nil, let mark = raw[i...].firstIndex(where: { $0.hasSuffix(":") || $0.hasSuffix(",") }) { that = mark + 1 }
            guard let that else { return scene.reach(from(i).name, message: message, said: text) }
            let tail = from(that)
            return scene.reach(from(i).upTo(that - i).name, message: true, text: (tail.words.first == "que" ? tail.from(1) : tail).text, said: text)
        }

        private func shops(_ scene: Scene) -> Found? {
            let shop = words.firstIndex { ["tienda", "tiendas", "ferreteria", "ferreterias"].contains($0) }
            let buy = phrase("donde comprar") || phrase("donde puedo comprar") || phrase("donde venden")
            let search = has(["busca", "encuentra", "buscar", "cerca", "cercana", "cercanas", "donde"])
            guard buy || shop != nil && search, !has(["compara", "comparar", "barata", "barato"]) else { return nil }
            let skip = Self.articles.union(Self.open).union(["busca", "encuentra", "buscar", "cerca", "cercana", "cercanas", "aqui", "mi", "mas", "donde", "comprar", "puedo", "venden", "hay", "para", "tienda", "tiendas", "construccion", "materiales"])
            let product = dropping(skip).raw.map { $0.trimmingCharacters(in: .punctuationCharacters) }.joined(separator: " ")
            var query: String?
            if !product.isEmpty { query = has(["ferreteria", "ferreterias"]) ? "ferretería" : "tienda de " + product.lowercased() }
            return Found(.stores(query: query), "Busco: \(query ?? "tiendas de construcción")")
        }

        private func questions(_ first: String, _ scene: Scene) -> Found? {
            if first == "cuanto", has(["gaste", "gastamos", "gastado", "pague", "pagamos"]) { return scene.open("spending") }
            if first == "cuanto", has(["reforma", "reformar", "renovar", "renovacion"]) { return scene.open("fullEstimate") }
            if first == "cuanto", has(["construir", "edificar"]), has(["casa", "chale"]) { return scene.open("houseEstimate") }
            if has(["revisa", "comprueba", "verifica"]), has(["presupuesto", "oferta"]) { return scene.open("quoteCheck") }
            if has(["compara"]), has(["presupuestos", "profesionales", "ofertas"]) { return scene.open("comparePrices") }
            if has(["busca", "encuentra", "necesito"]), has(["profesional", "profesionales", "operario", "albanil", "cuadrilla"]) { return scene.open("findMaster") }
            if has(["compara"]), has(["tiendas", "precios"]) { return scene.open("compareShops") }
            return nil
        }

        /// Правка комнаты, скан, калькулятор: каждое слово — из словаря или из имени своей комнаты.
        private func studio(_ scene: Scene) -> Found? {
            let own = scene.room(in: text), ownWords = Set(own.map { Spanish($0).words } ?? [])
            var out: [String] = [], room: String? = own, i = 0
            while i < words.count {
                if let own, ownWords.contains(words[i]), Spanish(own).words.count == 1 || words[i...].starts(with: Spanish(own).words) {
                    out.append(own.lowercased()); i += Spanish(own).words.count; continue
                }
                if let (count, english) = Self.phrase(words, i) { if !english.isEmpty { out.append(english) }; i += count; continue }
                let word = words[i], next = i + 1 < words.count ? words[i + 1] : ""
                // «Cuarto» — комната, «cuarta pared» — четвёртая; «planta» — цветок, «segunda planta» — этаж.
                if word == "planta" || word == "piso", i > 0, Self.ordinals.contains(words[i - 1]) || Double(next) != nil { out.append("floor"); i += 1; continue }
                if let english = Self.glossary[word] {
                    if Self.rooms.contains(word), room == nil { room = raw[i].lowercased().trimmingCharacters(in: .punctuationCharacters) }
                    // «Roble claro» — «light oak»: прилагательное у испанцев после слова.
                    if Self.shades.contains(word), let last = out.popLast() { out += [english, last] } else { out.append(english) }
                } else if word.contains(where: \.isNumber) {
                    out.append(word)
                } else {
                    return nil
                }
                // Запятая и «y» делят просьбу на шаги.
                if raw[i].hasSuffix(","), i + 1 < words.count { out.append(",") }
                i += 1
            }
            return scene.english(out.filter { !$0.isEmpty }.joined(separator: " "), said: NikaTongues.capital(text), room: room)
        }

        /// С этого слова начинается число. «Un» — только перед «millón» и «mil»: «una observación» — не один.
        private func isSum(_ i: Int) -> Bool {
            let next = i + 1 < words.count ? words[i + 1] : ""
            switch words[i] {
            case "medio": return next == "millon"
            case "un", "una", "uno": return next == "millon" || next == "mil"
            default: return Self.number(words[i]) != nil
            }
        }

        /// Сумма: «20 mil», «2000», «un millón y medio», «20.000»; `about` — на что.
        private func amount() -> (value: Double, start: Int, about: String)? {
            guard let start = words.indices.first(where: isSum) else { return nil }
            var total = 0.0, part = 0.0, i = start
            if words[i] == "medio" { total = 500_000; i += 2 }
            while i < words.count {
                if words[i] == "mil" { total += (part == 0 ? 1 : part) * 1000; part = 0 }
                else if ["millon", "millones"].contains(words[i]) {
                    total = (total + (part == 0 ? 1 : part)) * 1_000_000; part = 0
                    if i + 2 < words.count, words[i + 1] == "y", words[i + 2] == "medio" { total += 500_000; i += 2 }
                } else if let value = Self.number(words[i]) {
                    // «12 000» — двенадцать тысяч, а не двенадцать и ноль.
                    let grouped = i > start && words[i].count == 3 && (words[i] + words[i - 1]).allSatisfy(\.isNumber)
                    part = grouped ? part * 1000 + value : part + value
                } else if words[i] != "y" || i + 1 >= words.count || Self.number(words[i + 1]) == nil { break }
                i += 1
            }
            var rest = i
            while rest < words.count, ["rublos", "rublo", "pesos", "euros"].contains(words[rest]) { rest += 1 }
            // «Gasté 20 mil en azulejos» — после суммы, «compré azulejos por 20 mil» — до неё.
            var about = from(eatAll(rest, ["en", "por", "para", "de", "los", "las", "el", "la"])).text
            if about.isEmpty { about = upTo(start).dropping(Self.spent.union(Self.articles).union(["por", "en", "hemos", "he", "ya", "hoy"])).text }
            return (total + part, start, about.trimmingCharacters(in: .punctuationCharacters))
        }

        private func dropping(_ set: Set<String>) -> Spanish {
            let keep = words.indices.filter { !set.contains(words[$0]) }
            return Spanish(raw: keep.map { raw[$0] }[...], words: keep.map { words[$0] }[...])
        }

        private static func number(_ word: String) -> Double? {
            if let value = numbers[word] { return value }
            guard word.first?.isNumber == true else { return nil }
            // «20.000» — двадцать тысяч, «2,5» — два с половиной.
            let grouped = word.split(separator: ".")
            if grouped.count > 1, grouped.dropFirst().allSatisfy({ $0.count == 3 }) { return Double(grouped.joined()) }
            return Double(word.replacingOccurrences(of: ",", with: "."))
        }

        /// Для сравнения имён: без артиклей, глагол — в повелительной форме («Añadir habitación» = «añade una habitación»).
        static func key(_ text: String) -> String {
            Spanish(text).words.map { forms[$0] ?? $0 }.filter { !quiet.contains($0) }.joined(separator: " ")
        }

        private static func phrase(_ words: [String], _ i: Int) -> (Int, String)? {
            for (said, english) in phrases {
                let parts = said.split(separator: " ").map(String.init)
                if words[i...].starts(with: parts) { return (parts.count, english) }
            }
            return nil
        }

        // MARK: Словарь

        private static func set(_ text: String) -> Set<String> { Set(text.split(whereSeparator: \.isWhitespace).map(String.init)) }

        /// Слова, по которым испанскую фразу узнаём и без ударений: среди английских таких нет.
        static let sure = set("""
        abre abrir muestra muestrame ensena ensename anade agrega quita elimina borra mueve gira deshaz gaste gastamos pague pagamos busca buscar llama llamar anota apunta
        recuerdame calcula escanea escanear empieza haz presupuesto cuanto donde techo suelo pared habitacion cocina bano dormitorio salon ventana puerta marca pasalo aplaza
        escribe tarea compras tareas los las del una mis cancela cancelar pinta cambia cierra
        """)
        static let hello = set("hola oye nika nica maks favor por ahora bien vale quiero puedes podrias")
        static let cancel = set("cancela cancelar para basta dejalo olvidalo no nada detente")
        static let stop = set("cancela cancelar para basta dejalo olvidalo detente")
        static let open = set("abre abrir abreme muestra muestrame mostrar ensena ensename ve ir vamos entra mira ver llevame donde esta estan pon ponme quiero")
        static let articles = set("el la los las un una unos unas de del al a mi mis nuestro nuestra nuestros nuestras")
        static let quiet = articles.union(set("en y o que por para con lo su sus"))
        static let tail = set("favor por ahora aqui")
        static let adds = set("anade anadir agrega agregar crea crear pon ponme apunta anota registra mete programa")
        static let sets = set("pon fija cambia establece ajusta sube baja")
        static let calls = set("llama llamar llamame telefonea contacta marca")
        static let writes = set("escribe escribele manda mandale envia enviale dile avisa avisale")
        static let spent = set("gaste gastamos gastado pague pagamos pagado compre compramos comprado")
        static let ordinals = set("primera primer primero segunda segundo tercera tercer tercero cuarta quinta quinto sexta")
        static let shades = set("claro clara oscuro oscura")
        static let rooms = set("salon sala dormitorio alcoba recamara cocina bano aseo pasillo recibidor despacho comedor balcon terraza lavadero vestidor")
        /// Инфинитив имени на экране → как просят.
        static let forms = ["anadir": "anade", "agregar": "anade", "agrega": "anade", "buscar": "busca", "comparar": "compara", "revisar": "revisa", "fotografiar": "fotografia", "contar": "cuenta", "dibujar": "dibuja",
                            "escanear": "escanea", "marcar": "marca", "invitar": "invita", "disenar": "disena", "probar": "prueba", "enviar": "envia", "manda": "envia"]
        static let numbers: [String: Double] = ["un": 1, "uno": 1, "una": 1, "dos": 2, "tres": 3, "cuatro": 4, "cinco": 5, "seis": 6, "siete": 7, "ocho": 8, "nueve": 9, "diez": 10, "once": 11, "doce": 12, "trece": 13,
                                                "catorce": 14, "quince": 15, "veinte": 20, "treinta": 30, "cuarenta": 40, "cincuenta": 50, "sesenta": 60, "setenta": 70, "ochenta": 80, "noventa": 90, "cien": 100,
                                                "ciento": 100, "doscientos": 200, "trescientos": 300, "cuatrocientos": 400, "quinientos": 500, "seiscientos": 600, "setecientos": 700, "ochocientos": 800,
                                                "novecientos": 900, "mil": 1000]

        /// Как ещё зовут места: слово → id. Имена с экрана приходят из `features`.
        static let places: [(String, String)] = [
            ("presupuesto", "estimate"), ("gastos", "spending"), ("compras", "purchase"), ("lista de la compra", "purchase"), ("lista de compras", "purchase"), ("tickets", "receipt"), ("recibos", "receipt"),
            ("facturas", "receipt"), ("pagos", "payments"), ("cinta metrica", "ar"), ("regla", "ar"), ("medir", "ar"), ("observaciones", "remarks"), ("incidencias", "remarks"), ("defectos", "remarks"),
            ("recepcion de obra", "acceptance"), ("recepcion", "acceptance"), ("tareas", "tasks"), ("pendientes", "tasks"), ("equipo", "team"), ("calendario", "schedule"), ("cronograma", "schedule"),
            ("plazos", "schedule"), ("informes", "reports"), ("diario", "diary"), ("notas", "diary"), ("documentos", "documents"), ("contrato", "contracts"), ("contratos", "contracts"), ("planos", "drawings"),
            ("calculadora", "calculators"), ("calculadoras", "calculators"), ("creditos", "credits"), ("saldo", "credits"), ("suscripcion", "credits"), ("ajustes", "settings"), ("configuracion", "settings"),
            ("ayuda", "help"), ("mis proyectos", "tab.objects"), ("proyectos", "tab.objects"), ("dinero", "tab.money"), ("obra", "tab.works"), ("obras", "tab.works"), ("trabajos", "tab.works"), ("diseno", "tab.design"),
            ("busqueda", "tab.search"), ("inicio", "tab.home"), ("perfil", "tab.profile"), ("tiendas", "stores"), ("electricidad", "engineering"), ("tuberias", "engineering"), ("nivel", "bubbleLevel"),
            ("estudio", "studio"), ("mover paredes", "studio"), ("mover las paredes", "studio"), ("mis renders", "pictures"), ("renders", "pictures"), ("ciudad", "city"), ("notificaciones", "notifications"), ("fotos", "files"), ("archivos", "files"), ("soporte", "support"),
            ("video del recorrido", "walk"), ("video del paseo", "walk"),
        ]

        /// Кто: начало слова после пробела. Роль — раньше специальности.
        static let people: [(String, String?, String?)] = [
            ("jefe de obra", "foreman", nil), ("encargado", "foreman", nil), ("capataz", "foreman", nil), ("disenador", "designer", nil), ("arquitect", "designer", nil), ("interiorista", "designer", nil),
            ("administrador", "management", nil), ("conserje", "management", nil), ("portero", "management", nil), ("proveedor", "supplier", nil), ("tienda", "store", nil),
            ("electricista", nil, "electrician"), ("fontaner", nil, "plumber"), ("plomer", nil, "plumber"), ("alicatador", nil, "tiler"), ("azulejista", nil, "tiler"), ("solador", nil, "tiler"),
            ("pintor", nil, "painter"), ("yesero", nil, "plasterer"), ("escayolista", nil, "plasterer"), ("pladur", nil, "drywall"), ("parquetista", nil, "floorer"), ("carpinter", nil, "carpenter"),
            ("ebanista", nil, "carpenter"), ("tejador", nil, "roofer"), ("techador", nil, "roofer"), ("cristaler", nil, "windows"), ("ventan", nil, "windows"), ("puertas", nil, "doors"),
            ("calefactor", nil, "heating"), ("calefaccion", nil, "heating"), ("montador", nil, "furniture"), ("limpi", nil, "cleaning"), ("fachad", nil, "facade"), ("albanil", nil, "mason"),
            ("cuadrilla", "brigade", nil), ("contratista", "brigade", nil), ("equipo", "brigade", nil), ("profesional", "master", nil), ("maestro", "master", nil), ("operario", "master", nil),
        ]

        /// Обороты — раньше отдельных слов.
        static let phrases: [(String, String)] = [
            ("recorrido por la casa", "house walkthrough"), ("paseo por la casa", "house walkthrough"), ("sala de estar", "living room"), ("cuarto de bano", "bathroom"), ("habitacion infantil", "kids room"),
            ("mesa de trabajo", "desk"), ("mesita de noche", "cabinet"), ("papel pintado", "wallpaper"), ("cinta metrica", "tape measure"), ("al lado de", "near"), ("cerca de", "near"), ("junto a", "near"),
            ("a la izquierda", "left"), ("a la derecha", "right"), ("hacia la izquierda", "left"), ("hacia la derecha", "right"), ("hacia delante", "forward"), ("hacia atras", "back"), ("en el centro", "in the center"),
            ("a las", "at"), ("en el", "in the"), ("en la", "in the"), ("en los", "in the"), ("del", "in the"), ("de la", "in the"), ("al", "to the"), ("a la", "to the"), ("metros cuadrados", "m2"), ("metro cuadrado", "m2"),
            ("mas ancho", "wider"), ("mas ancha", "wider"), ("mas largo", "longer"), ("mas larga", "longer"), ("mas alto", "higher"), ("mas alta", "higher"), ("mas bajo", "lower"), ("mas baja", "lower"),
            ("mas estrecho", "narrower"), ("mas estrecha", "narrower"), ("mas corto", "shorter"), ("mas corta", "shorter"), ("desde arriba", "from the top"), ("por fuera", "outside"), ("por dentro", "inside"),
            ("de los", ""), ("de las", ""), ("por favor", ""),
        ]

        static let glossary: [String: String] = {
            let text = """
            abre=open abrir=open muestra=show muestrame=show ensena=show ensename=show ve=go anade=add anadir=add agrega=add pon=put ponme=put coloca=put mete=put inserta=insert quita=remove elimina=delete
            borra=delete saca=remove retira=remove mueve=move desplaza=move corre=move acerca=move gira=rotate rota=rotate voltea=turn cambia=replace reemplaza=replace sustituye=replace pinta=paint haz=make
            agranda=enlarge amplia=enlarge reduce=shrink duplica=duplicate copia=duplicate deshaz=undo deshacer=undo rehaz=redo rehacer=redo calcula=calculate calculame=calculate calcular=calculate escanea=scan
            escanear=scan empieza=start inicia=start comienza=start mide=measure renombra=rename refleja=mirror sube=raise levanta=raise oculta=hide esconde=hide selecciona=select elige=select
            el=the la=the los=the las=the un=a una=a unos= unas= de= del= a=to en=in y=and luego=then despues=then hacia=to hasta=to entre=between con=with por= para=for mi=my mis=my este=this esta=this ese=that esa=that
            salon=living_room sala=living_room dormitorio=bedroom alcoba=bedroom recamara=bedroom cocina=kitchen bano=bathroom aseo=туалет pasillo=hallway recibidor=hall despacho=office comedor=dining_room balcon=балкон
            terraza=терраса lavadero=прачечная vestidor=гардеробная habitacion=room habitaciones=rooms cuarto=room casa=house vivienda=house piso=floor
            sofa=sofa cama=bed mesa=table escritorio=desk silla=chair sillon=armchair butaca=armchair taburete=stool puf=pouf armario=wardrobe comoda=dresser estanteria=shelf estante=shelf repisa=shelf mesita=cabinet
            nevera=fridge frigorifico=fridge horno=oven lavavajillas=dishwasher lavadora=washer inodoro=toilet vater=toilet lavabo=sink fregadero=sink ducha=shower banera=bathtub espejo=mirror planta=plant
            lampara=lamp televisor=tv television=tv tele=tv alfombra=rug cuadro=painting jarron=vase muebles=furniture mueble=furniture objeto=object objetos=objects
            pared=wall paredes=walls tabique=partition puerta=door ventana=window arco=arch hueco=opening techo=ceiling suelo=floor rodapie=skirting zocalo=skirting altura=height ancho=wide anchura=width
            largo=long longitud=length area=area superficie=area grosor=thickness espesor=thickness esquina=corner centro=center
            metro=meter metros=meters centimetro=cm centimetros=cm cm=cm m=m m2=m2 m²=m2 milimetros=mm mm=mm grados=degrees
            primera=first primer=first primero=first segunda=second segundo=second tercera=third tercer=third tercero=third cuarta=fourth quinta=fifth quinto=fifth sexta=sixth
            uno=1 dos=2 tres=3 cuatro=4 cinco=5 seis=6 siete=7 ocho=8 nueve=9 diez=10 once=11 doce=12 quince=15 veinte=20 treinta=30 cuarenta=40 cincuenta=50 cien=100 medio=0.5 media=0.5
            roble=oak nogal=орех fresno=ясень pino=сосна marmol=marble hormigon=concrete azulejo=tile azulejos=tiles baldosa=tile baldosas=tiles ceramica=tiles laminado=laminate parquet=parquet parque=parquet tarima=parquet
            madera=wood piedra=stone ladrillo=brick ladrillos=bricks moqueta=carpet blanco=white blanca=white blancos=white blancas=white negro=black negra=black gris=grey grises=grey beige=beige azul=blue verde=green
            rojo=red roja=red amarillo=yellow amarilla=yellow marron=brown rosa=pink claro=light clara=light oscuro=dark oscura=dark color=color
            pintura=paint solera=screed recrecido=screed enlucido=plaster yeso=plaster pladur=drywall aislamiento=insulation cimientos=foundation cimentacion=foundation losa=slab bloques=blocks tejado=roof cubierta=roof
            valla=fence cemento=cement imprimacion=primer impermeabilizacion=waterproofing
            presupuesto=estimate plano=plan 3d=3d 2d=2d luz=light exterior=outside fuera=outside dentro=inside interior=inside render=render video=video cliente=client foto=photo edificio=building
            """
            var out: [String: String] = [:]
            for pair in text.split(whereSeparator: \.isWhitespace) {
                let parts = pair.split(separator: "=", omittingEmptySubsequences: false)
                out[String(parts[0])] = parts.count > 1 ? parts[1].replacingOccurrences(of: "_", with: " ") : ""
            }
            return out
        }()
    }
}

// MARK: - Китайский: слова не разделены, ищем по вхождению

extension NikaTongues {
    fileprivate struct Chinese {
        /// Фраза без пробелов у иероглифов и без знаков по краям.
        let text: String
        /// Как сказали — для названия задачи и подписи.
        let raw: String

        init(_ text: String) {
            raw = text
            self.text = Self.key(text)
        }

        static func key(_ text: String) -> String {
            let line = text.lowercased().filter { !$0.isWhitespace }
            return line.trimmingCharacters(in: CharacterSet(charactersIn: "，。：；、！？,.;:!?“”\"《》「」()（）"))
        }

        private func has(_ words: String...) -> Bool { words.contains { text.contains($0) } }

        /// Остаток после первого из слов — с пробелами, как сказали.
        private func after(_ words: [String]) -> String? {
            for word in words {
                guard let hit = raw.range(of: word) else { continue }
                return String(raw[hit.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: " ：:，,。.“”\""))
            }
            return nil
        }

        private func cut(_ words: [String], from line: String) -> String {
            words.reduce(line) { $0.replacingOccurrences(of: $1, with: "") }
        }

        // MARK: Правила

        func find(_ scene: Scene) -> Found? {
            // «妮卡的声音» — место, а не обращение.
            if let place = places(scene) { return place }
            var said = self
            for name in ["你好", "嘿", "妮卡", "nika", "请", "帮我", "麻烦"] where said.text.hasPrefix(name) && said.text.count > name.count {
                let rest = said.raw.range(of: name, options: .caseInsensitive).map { String(said.raw[$0.upperBound...]) } ?? said.raw
                said = Chinese(rest.trimmingCharacters(in: CharacterSet(charactersIn: " ，,、")))
            }
            guard !said.text.isEmpty else { return nil }
            if ["取消", "停", "停止", "算了", "不用了", "别说了", "够了"].contains(said.text) { return Found(.cancel, "取消") }
            if said.has("人工客服", "真人", "转人工", "叫人工", "找人工") { return Found(.support(operator: true), "转人工客服") }
            return said.places(scene) ?? said.records(scene) ?? said.people(scene) ?? said.shops(scene) ?? said.questions(scene) ?? said.studio(scene)
        }

        private func places(_ scene: Scene) -> Found? {
            if has("松林之家") { return scene.open("example") }
            var line = text, changed = true
            while changed {
                if let id = NikaTongues.place(line, scene, also: Self.places, fold: Self.key) { return scene.open(id) }
                if line != text || (scene.context.roomNames + scene.context.projectNames).contains(where: { Self.key($0) == line }), let own = scene.own(line) { return own }
                changed = false
                for word in Self.open where line.hasPrefix(word) && line.count > word.count { line.removeFirst(word.count); changed = true; break }
                if !changed { for word in Self.tail where line.hasSuffix(word) && line.count > word.count { line.removeLast(word.count); changed = true; break } }
            }
            return nil
        }

        private func records(_ scene: Scene) -> Found? {
            // «提醒我明天9点给瓷砖工打电话», «明天提醒我买胶».
            if has("提醒我", "提醒一下") { return scene.task(cut(["提醒我", "提醒一下"], from: raw)) }
            if let rest = after(["添加任务", "新建任务", "加个任务", "加一个任务", "创建任务", "新任务"]) ?? (text.hasPrefix("任务") ? after(["任务"]) : nil) { return scene.task(rest) }
            if let rest = after(["添加问题", "记录问题", "新建问题", "添加缺陷", "记录缺陷", "新问题"]), !rest.isEmpty { return scene.remark(rest, room: scene.room(in: rest)) }
            // «把两袋胶加入采购», «采购清单加两袋胶».
            if has("加入采购", "加到采购", "加进采购", "添加到采购", "加入购物清单", "加到购物清单") {
                let lists = ["添加到采购清单", "加入采购清单", "加到采购清单", "加进采购清单", "加入购物清单", "加到购物清单", "添加到采购", "加入采购", "加到采购", "加进采购"]
                return scene.buy(cut(lists + ["把", "将", "里"], from: raw).trimmingCharacters(in: CharacterSet(charactersIn: " ：:，,。")))
            }
            if text.hasPrefix("预算") || has("预算改", "预算设"), let sum = Self.amount(text), sum.value >= 1000 { return Found(.budget(sum.value), "预算：\(AssistantVocabulary.money(sum.value))") }
            if has("多少") { return nil }
            // «把预付款标记为已付», «标记预付款已付».
            if has("标记") {
                let kinds: [([String], NikaMark.Kind)] = [(["已付款", "已支付", "已付", "付了"], .payment), (["已购买", "已买", "买了"], .purchase), (["已完成", "完成", "做完"], .task)]
                guard let hit = kinds.first(where: { pair in pair.0.contains { text.contains($0) } }) else { return nil }
                let ends = hit.0, kind = hit.1
                return scene.mark(cut(ends + ["标记", "任务", "把", "将", "为", "成"], from: raw).trimmingCharacters(in: .whitespaces), kind)
            }
            if let word = ["推迟到", "改到", "延期到", "挪到", "移到"].first(where: { text.contains($0) }), let hit = NikaWhen.find(in: raw, now: scene.now, calendar: scene.calendar) {
                return scene.move(cut([word, "任务", "把", "将"], from: hit.rest), hit.when, said: raw)
            }
            // «瓷砖花了两万», «买油漆花了2000», «付了3万给瓷砖工».
            if let word = ["花费了", "支付了", "花了", "付了", "用了"].first(where: { text.contains($0) }), let at = text.range(of: word) {
                if let sum = Self.amount(String(text[at.upperBound...])) {
                    let before = cut(["买", "在", "上", "我们", "我", "今天"], from: String(text[..<at.lowerBound]))
                    return scene.spend(sum.value, before.isEmpty ? cut(["买", "给", "元", "卢布"], from: sum.rest) : before)
                }
                if word != "用了" { return scene.paid(String(text[at.upperBound...])) }
            }
            if let word = ["记录", "记下", "记一下", "笔记", "备注"].first(where: { text.hasPrefix($0) }), let rest = after([word]) { return scene.note(rest) }
            return nil
        }

        private func people(_ scene: Scene) -> Found? {
            func between(_ from: String, _ to: [String]) -> (who: String, rest: String)? {
                guard let a = text.range(of: from), let word = to.first(where: { text[a.upperBound...].contains($0) }), let b = text.range(of: word, range: a.upperBound..<text.endIndex) else { return nil }
                return (String(text[a.upperBound..<b.lowerBound]), String(text[b.upperBound...]))
            }
            if text.hasPrefix("给"), let hit = between("给", ["打电话", "打个电话"]) { return scene.reach(hit.who, message: false, said: raw) }
            for verb in ["打电话给", "致电", "呼叫", "联系"] where text.hasPrefix(verb) { return scene.reach(String(text.dropFirst(verb.count)), message: false, said: raw) }
            if text.hasPrefix("给"), let hit = between("给", ["发消息", "发短信", "写信", "发信息"]) {
                return scene.reach(hit.who, message: true, text: cut(["说", "：", ":", "，", ","], from: String(hit.rest.prefix(1))) + hit.rest.dropFirst(), said: raw)
            }
            // «告诉工长，瓷砖到了»: до запятой — кому; без неё — известная роль в начале.
            for verb in ["告诉", "通知"] where text.hasPrefix(verb) {
                let rest = String(text.dropFirst(verb.count))
                if let comma = rest.firstIndex(where: { "，,：:".contains($0) }) { return scene.reach(String(rest[..<comma]), message: true, text: String(rest[rest.index(after: comma)...]), said: raw) }
                if let known = Self.people.first(where: { rest.hasPrefix($0.0) }), rest.count > known.0.count { return scene.reach(known.0, message: true, text: String(rest.dropFirst(known.0.count)), said: raw) }
            }
            return nil
        }

        private func shops(_ scene: Scene) -> Found? {
            guard has("商店", "店", "哪里买", "哪儿买", "哪里能买"), has("附近", "找", "哪里", "哪儿", "最近"), !has("比较", "对比") else { return nil }
            let product = cut(["查找", "寻找", "帮我", "找一下", "找", "附近的", "附近", "最近的", "最近", "哪里能买到", "哪里能买", "哪里可以买", "哪里买", "哪儿买", "哪里有", "哪里", "哪儿", "的", "商店", "店", "一家", "个", "到", "建材"], from: text)
            let query = product.isEmpty ? nil : product + "店"
            return Found(.stores(query: query), "查找：\(query ?? "建材店")")
        }

        private func questions(_ scene: Scene) -> Found? {
            if has("多少"), has("花了", "付了", "支出") { return scene.open("spending") }
            if has("多少钱", "多少费用"), has("装修", "翻新") { return scene.open("fullEstimate") }
            if has("多少钱", "多少费用"), has("盖房", "建房", "造房", "建一栋") { return scene.open("houseEstimate") }
            if has("核对", "核查", "检查", "审核"), has("报价") { return scene.open("quoteCheck") }
            if has("比较", "对比"), has("报价", "师傅") { return scene.open("comparePrices") }
            if has("比较", "对比"), has("商店", "价格") { return scene.open("compareShops") }
            if has("找"), has("师傅", "工人", "施工队") { return scene.open("findMaster") }
            return nil
        }

        /// Правка комнаты, скан, калькулятор. Порядок слов другой: «把沙发挪到窗边» — «move sofa to window», «在第三面墙上加一扇窗» — «add window
        /// on third wall». Незнакомый знак — не угадываем.
        private func studio(_ scene: Scene) -> Found? {
            let own = scene.room(in: text)
            var before: [String] = [], after: [String] = [], verb: String?, rooms: [String] = [], room: String? = own, rest = Substring(text)
            func add(_ word: String) { if !word.isEmpty { if verb == nil { before.append(word) } else { after.append(word) } } }
            while !rest.isEmpty {
                if let own, rest.hasPrefix(Self.key(own)) { rest = rest.dropFirst(Self.key(own).count); continue }
                if let clock = rest.range(of: "^[0-9]{1,2}[:：][0-9]{2}", options: .regularExpression) {
                    add("at " + rest[clock].replacingOccurrences(of: "：", with: ":")); rest = rest[clock.upperBound...]; continue
                }
                if !rest.hasPrefix("3d"), !rest.hasPrefix("2d"), let number = Self.number(rest) {
                    rest = rest.dropFirst(number.length)
                    // «加一扇窗» — просто окно, «加两扇窗» — уже не одна правка: её разберёт помощник.
                    if let measure = rest.first, Self.measures.contains(measure), !rest.hasPrefix("个人") {
                        guard number.value == 1 else { return nil }
                        rest = rest.dropFirst()
                    } else {
                        add(Self.plain(number.value))
                    }
                    continue
                }
                guard let (word, english) = Self.glossary.first(where: { rest.hasPrefix($0.0) }) else { return nil }
                if Self.verbs.contains(word), verb == nil || verb == "start" {
                    verb = [verb, english].compactMap { $0 }.joined(separator: " ")
                    if word.hasSuffix("到"), word.count > 1 { after.append("to") }
                } else if Self.rooms.contains(word) {
                    rooms.append(english)
                    if room == nil { room = word }
                } else {
                    add(english)
                }
                rest = rest.dropFirst(word.count)
            }
            var out: [String] = []
            if let verb { out.append(verb) }
            if verb == "show" {
                out += rooms
                out += after
                for word in before { out.append(word == "3d" || word == "2d" ? "in " + word : word) }
            } else {
                let where_ = text.contains("在") && !after.isEmpty && !before.isEmpty
                if !where_ { out += before }
                out += after
                if where_ { out.append("on the"); out += before }
                for room in rooms { out.append("in the " + room) }
            }
            return scene.english(out.joined(separator: " "), said: raw, room: room)
        }

        // MARK: Числа: «两万», «一百五十万», «2.5万», «3千»

        private static let digits: [Character: Double] = ["零": 0, "〇": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
        private static let scales: [Character: Double] = ["十": 10, "百": 100, "千": 1000, "万": 10_000, "亿": 100_000_000]

        private static let measures: Set<Character> = ["扇", "张", "个", "盏", "堵", "道", "块", "面", "把", "台", "件", "间"]

        static func plain(_ value: Double) -> String { value.rounded() == value && abs(value) < 1e15 ? String(Int(value)) : String(value) }

        static func number(_ text: Substring) -> (value: Double, length: Int)? {
            guard let first = text.first, first.isASCII && first.isNumber || digits[first] != nil || first == "十" else { return nil }
            var total = 0.0, section = 0.0, current: Double?, last = 1.0, length = 0, i = text.startIndex
            while i < text.endIndex {
                let ch = text[i]
                if ch.isASCII, ch.isNumber {
                    let run = text[i...].prefix { $0.isASCII && ($0.isNumber || $0 == "." || $0 == ",") }
                    let clean = run.trimmingCharacters(in: CharacterSet(charactersIn: ".,"))
                    let parts = clean.split(separator: ",")
                    let grouped = parts.count > 1 && parts.dropFirst().allSatisfy { $0.count == 3 }
                    current = Double(grouped ? parts.joined() : clean.replacingOccurrences(of: ",", with: "."))
                    length += clean.count; i = text.index(i, offsetBy: clean.count); last = 1
                    continue
                }
                if let digit = digits[ch] {
                    current = digit
                } else if let scale = scales[ch] {
                    if scale >= 10_000 {
                        section += current ?? 0
                        total += (section == 0 ? 1 : section) * scale
                        section = 0
                    } else {
                        section += (current ?? 1) * scale
                    }
                    current = nil; last = scale
                } else {
                    break
                }
                length += 1; i = text.index(after: i)
            }
            // «两万五» — двадцать пять тысяч: одна цифра после разряда — следующий разряд.
            if let current {
                let tail = Array(text.prefix(length).suffix(2)), next = last > 10 && tail.last.map { digits[$0] != nil } == true && tail.first != "零"
                section += next ? current * last / 10 : current
            }
            return length > 0 ? (total + section, length) : nil
        }

        /// Сумма в любом месте фразы и то, что после неё.
        static func amount(_ text: String) -> (value: Double, rest: String)? {
            var line = Substring(text)
            while !line.isEmpty {
                if let hit = number(line) { return (hit.value, String(line.dropFirst(hit.length))) }
                line = line.dropFirst()
            }
            return nil
        }

        // MARK: Словарь

        private static func longest(_ list: [String]) -> [String] { list.sorted { $0.count > $1.count } }

        static let open = longest(["打开", "显示", "查看", "看看", "看一下", "给我看", "我想看", "我要看", "进入", "转到", "切换到", "去", "展示", "看", "我的", "我们的"])
        static let tail = longest(["在哪里", "在哪儿", "在哪", "页面", "界面", "吧", "呢", "一下"])

        static let places: [(String, String)] = [
            ("预算", "estimate"), ("花销", "spending"), ("支出", "spending"), ("开支", "spending"), ("采购", "purchase"), ("采购清单", "purchase"), ("购物清单", "purchase"), ("收据", "receipt"), ("小票", "receipt"),
            ("发票", "receipt"), ("付款", "payments"), ("卷尺", "ar"), ("尺子", "ar"), ("测量", "ar"), ("问题", "remarks"), ("缺陷", "remarks"), ("整改", "remarks"), ("验收", "acceptance"), ("任务", "tasks"), ("待办", "tasks"),
            ("团队", "team"), ("进度", "schedule"), ("日程", "schedule"), ("进度表", "schedule"), ("日报", "reports"), ("日志", "diary"), ("日记", "diary"), ("文件", "documents"), ("合同", "contracts"), ("图纸", "drawings"),
            ("计算器", "calculators"), ("积分", "credits"), ("余额", "credits"), ("订阅", "credits"), ("设置", "settings"), ("帮助", "help"), ("我的项目", "tab.objects"), ("项目列表", "tab.objects"), ("资金", "tab.money"),
            ("设计", "tab.design"), ("搜索", "tab.search"), ("首页", "tab.home"), ("主页", "tab.home"), ("个人资料", "tab.profile"), ("附近商店", "stores"), ("电路", "engineering"), ("水管", "engineering"),
            ("水平仪", "bubbleLevel"), ("工作室", "studio"), ("移动墙体", "studio"), ("移动墙", "studio"), ("效果图", "pictures"), ("渲染图", "pictures"), ("城市", "city"), ("通知", "notifications"), ("照片", "files"), ("客服", "support"),
            ("妮卡的声音", "nikaSettings"), ("nika的声音", "nikaSettings"), ("漫游视频", "walk"),
        ]

        static let people: [(String, String?, String?)] = [
            ("工长", "foreman", nil), ("包工头", "foreman", nil), ("项目经理", "foreman", nil), ("设计师", "designer", nil), ("建筑师", "designer", nil), ("物业", "management", nil), ("管理员", "management", nil),
            ("供应商", "supplier", nil), ("商店", "store", nil), ("电工", nil, "electrician"), ("水管工", nil, "plumber"), ("管道工", nil, "plumber"), ("水暖工", nil, "plumber"), ("瓷砖工", nil, "tiler"), ("贴砖工", nil, "tiler"),
            ("瓦工", nil, "tiler"), ("油漆工", nil, "painter"), ("粉刷工", nil, "painter"), ("抹灰工", nil, "plasterer"), ("石膏板工", nil, "drywall"), ("地板工", nil, "floorer"), ("木工", nil, "carpenter"), ("木匠", nil, "carpenter"),
            ("屋顶工", nil, "roofer"), ("砌砖工", nil, "mason"), ("泥水匠", nil, "mason"), ("混凝土工", nil, "concrete"), ("门窗", nil, "windows"), ("暖通", nil, "heating"), ("供暖", nil, "heating"), ("家具", nil, "furniture"),
            ("保洁", nil, "cleaning"), ("清洁工", nil, "cleaning"), ("外墙工", nil, "facade"), ("拆除工", nil, "demolition"), ("施工队", "brigade", nil), ("承包商", "brigade", nil), ("师傅", "master", nil), ("工人", "master", nil),
        ]

        /// Статьи бюджета: слово → английское, которое знает `AssistantVocabulary.spendItem`.
        static let items: [(String, String)] = [
            ("瓷砖", "tile"), ("油漆", "paint"), ("涂料", "paint"), ("壁纸", "wallpaper"), ("地板", "laminate"), ("屋顶", "roof"), ("地基", "foundation"), ("混凝土", "concrete"), ("钢筋", "rebar"), ("电线", "wiring"),
            ("水管", "pipe"), ("锅炉", "boiler"), ("外墙", "facade"), ("砖", "brick"), ("木材", "timber"), ("送货", "delivery"), ("运费", "delivery"), ("吊车", "crane"), ("挖掘机", "excavator"),
        ]

        static let verbs = Set(["开始", "启动", "扫描", "添加", "加", "放", "移走", "拿走", "删除", "删掉", "去掉", "挪到", "移到", "搬到", "移动", "挪", "转一下", "旋转", "转", "撤销", "重做", "计算", "算", "显示", "展示", "打开", "看", "刷", "换成",
                                "改成", "复制", "制作", "做"])
        static let rooms = Set(["客厅", "主卧", "次卧", "卧室", "厨房", "浴室", "卫生间", "洗手间", "厕所", "走廊", "玄关", "儿童房", "书房", "餐厅", "阳台", "露台", "衣帽间"])

        /// Длинные — раньше: «卧室的» не режется на «卧» и «室».
        static let glossary: [(String, String)] = {
            let text = """
            开始=start 启动=start 扫描=scan 添加=add 加=add 放=put 移走=remove 拿走=remove 删除=delete 删掉=delete 去掉=remove 挪到=move 移到=move 搬到=move 移动=move 挪=move 转一下=rotate 旋转=rotate 转=rotate 撤销=undo
            重做=redo 计算=calculate 算=calculate 显示=show 展示=show 打开=open 看=show 刷=paint 换成=replace 改成=make 复制=duplicate 制作=make 做=make
            客厅=living_room 主卧=bedroom 次卧=bedroom 卧室=bedroom 厨房=kitchen 浴室=bathroom 卫生间=bathroom 洗手间=bathroom 厕所=туалет 走廊=hallway 玄关=hall 儿童房=kids_room 书房=office 餐厅=dining_room 阳台=балкон 露台=терраса
            衣帽间=гардеробная 房间=room 房屋=house 房子=house 别墅=house 住宅=house
            沙发=sofa 床=bed 桌子=table 餐桌=table 茶几=table 书桌=desk 椅子=chair 扶手椅=armchair 凳子=stool 衣柜=wardrobe 柜子=cabinet 书架=shelf 架子=shelf 冰箱=fridge 烤箱=oven 洗碗机=dishwasher 洗衣机=washer 马桶=toilet
            洗手池=sink 水槽=sink 淋浴=shower 浴缸=bathtub 镜子=mirror 植物=plant 绿植=plant 灯=lamp 吊灯=chandelier 电视=tv 地毯=rug 画=painting 花瓶=vase 家具=furniture
            墙=wall 隔墙=partition 门=door 窗户=window 窗边=window 窗=window 拱门=arch 层高=ceiling 天花板=ceiling 吊顶=ceiling 地面=floor 地板=floor 踢脚线=skirting 高度=height 宽度=width 长度=length 面积=area 厚度=thickness 角落=corner
            中间=center 中央=center 平方米=m2 m²=m2 m2=m2 米=meters m=m 厘米=cm 公分=cm cm=cm 毫米=mm mm=mm 度=degrees 点=oclock
            第一=first 第二=second 第三=third 第四=fourth 第五=fifth 第六=sixth
            橡木=oak 胡桃木=орех 白蜡木=ясень 松木=сосна 大理石=marble 混凝土=concrete 瓷砖=tiles 强化地板=laminate 复合地板=laminate 木地板=parquet 木头=wood 石材=stone 砖=bricks 白色=white 黑色=black 灰色=grey 米色=beige 蓝色=blue 绿色=green
            红色=red 黄色=yellow 棕色=brown 粉色=pink 浅色=light 深色=dark
            油漆=paint 涂料=paint 壁纸=wallpaper 找平=screed 抹灰=plaster 石膏板=drywall 保温=insulation 地基=foundation 屋顶=roof 围栏=fence 水泥=cement 防水=waterproofing
            预算=estimate 卷尺=tape_measure 漫游=walkthrough 光照=light 灯光=light 渲染=render 视频=video 客户=client 外观=outside 外面=outside 里面=inside 平面图=plan 3d=3d 2d=2d
            靠近=near 旁边=near 左边=left 右边=right 向左=left 向右=right 向前=forward 向后=back
            把= 将= 的= 在= 上= 里= 面= 用= 一= 扇= 张= 个= 盏= 堵= 道= 块= 为= 给= 调到= 到=to 了= 一下= 请= ，= ——= —= -= ：= :=
            """
            return text.split(whereSeparator: \.isWhitespace).map { pair -> (String, String) in
                let parts = pair.split(separator: "=", omittingEmptySubsequences: false)
                return (String(parts[0]), parts.count > 1 ? parts[1].replacingOccurrences(of: "_", with: " ") : "")
            }.sorted { $0.0.count > $1.0.count }
        }()
    }
}
