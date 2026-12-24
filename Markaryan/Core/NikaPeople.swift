import Foundation

// MARK: - Человек по имени: «позвони Сергею», «напиши Олегу», «набери Серёжу»
// Имена людей на сервер не уходят: он возвращает имя так, как его сказали, а человека находит телефон — среди команды объекта и
// «Моих мастеров». Понимает падежи и уменьшительные. Проверка — Tests/NikaDeed.

enum NikaPeople {
    /// Кого назвали — номера в списке, лучшие. Несколько — спросить, кому. `people` — «Сергей, плитка», «Иван Петров».
    static func find(_ said: String, in people: [String]) -> [Int] {
        let asked = tokens(said).filter { $0.count >= 2 }
        guard !asked.isEmpty else { return [] }
        let scored = people.enumerated().map { index, person -> (index: Int, hits: Int) in
            let own = tokens(person)
            return (index, asked.filter { word in own.contains { same(word, $0) } }.count)
        }
        guard let top = scored.map(\.hits).max(), top > 0 else { return [] }
        let best = scored.filter { $0.hits == top }.map(\.index)
        // «Иван Петров» — не «Иван Сидоров»: фамилию назвали, а её ни у кого нет.
        return asked.count > 1 && top == 1 && best.count > 1 ? [] : best
    }

    /// Имя, которое есть у людей: «Сергею», «Анне», «Лёше», “Sergey”.
    static func isName(_ word: String) -> Bool {
        let word = fold(word)
        return names.contains { forms($0).contains(word) } || short.keys.contains { forms($0).contains(word) }
    }

    /// Имя в именительном падеже, чтобы ответить «Сергея в команде нет»: «сергею» → «Сергей»; незнакомое — как сказали.
    static func title(_ said: String) -> String {
        tokens(said).map { word in
            let known = names.first { forms($0).contains(word) } ?? short.keys.sorted().first { forms($0).contains(word) } ?? word
            return known.prefix(1).uppercased() + known.dropFirst()
        }.joined(separator: " ")
    }

    // MARK: Падежи и уменьшительные

    private static func same(_ said: String, _ own: String) -> Bool {
        if said == own || forms(own).contains(said) { return true }
        // Полное имя вместо уменьшительного и наоборот: «Серёже» — «Сергей», «Александру» — «Саша».
        let a = full(said), b = full(own)
        if !a.isDisjoint(with: b) { return true }
        // По‑английски и по‑китайски падежей нет, а короткое имя — начало полного.
        return said.count >= 3 && own.hasPrefix(said) && said.allSatisfy(\.isASCII) || said.unicodeScalars.allSatisfy { (0x3400...0x9FFF).contains($0.value) } && own.contains(said)
    }

    /// Полные имена, которые могут стоять за словом.
    private static func full(_ word: String) -> Set<String> {
        var out = Set(names.filter { forms($0).contains(word) })
        for (small, list) in short where forms(small).contains(word) { out.formUnion(list) }
        return out
    }

    /// Имя или фамилия во всех падежах.
    static func forms(_ name: String) -> Set<String> {
        guard name.count > 2, name.unicodeScalars.allSatisfy({ (0x400...0x52F).contains($0.value) }) else { return [name] }
        func with(_ base: String, _ ends: [String]) -> [String] { ends.map { base + $0 } }
        var out: Set<String> = [name]
        let cut = String(name.dropLast())
        switch name.last {
        case "й": out.formUnion(with(cut, ["я", "ю", "ем", "е", "и"]))
        case "ь": out.formUnion(with(cut, ["я", "ю", "ем", "е", "и", "ью"]))
        case "а": out.formUnion(with(cut, ["ы", "и", "е", "у", "ой", "ей"]))
        case "я": out.formUnion(with(cut, ["и", "е", "ю", "ей", "ею"]))
        case "о", "е", "и", "у", "ю", "э", "ы": break
        default: out.formUnion(with(name, ["а", "у", "ом", "ым", "е"]))
        }
        // Беглая гласная: Павел — Павлу, Лев — Льву, Пётр — Петру (буква «е» уже без точек).
        let odd = ["павел": "павл", "лев": "льв", "петр": "петр", "любовь": "любов"]
        if let base = odd[name] { out.formUnion(with(base, name == "любовь" ? ["и", "ью"] : ["а", "у", "ом", "е"])) }
        return out
    }

    private static func fold(_ word: String) -> String { word.lowercased().replacingOccurrences(of: "ё", with: "е") }
    private static func tokens(_ text: String) -> [String] { fold(text).split { !$0.isLetter && $0 != "-" }.map(String.init) }

    private static let names = """
        александр алексей анатолий андрей антон арсений артем артур борис вадим валентин валерий василий виктор виталий владимир владислав вячеслав геннадий георгий григорий даниил денис дмитрий евгений егор
        иван игорь илья кирилл константин лев леонид максим марат матвей михаил никита николай олег павел петр ринат роман руслан рустам семен сергей станислав степан тимофей тимур федор эдуард юрий ярослав
        александра алина алла анастасия анна валентина валерия вера вероника виктория галина дарья диана евгения екатерина елена елизавета ирина карина кристина ксения лариса лидия любовь людмила маргарита марина
        мария надежда наталья наталия нина оксана ольга полина светлана софья софия тамара татьяна юлия яна ашот арам гагик карен армен ахмед мурад рашид азиз бахтияр
        """.split(whereSeparator: \.isWhitespace).map(String.init)

    /// Уменьшительное → полные имена.
    private static let short: [String: [String]] = [
        "саша": ["александр", "александра"], "шура": ["александр", "александра"], "саня": ["александр"], "санек": ["александр"], "леша": ["алексей"], "толя": ["анатолий"], "андрюша": ["андрей"], "антоша": ["антон"],
        "тема": ["артем"], "боря": ["борис"], "валя": ["валентин", "валентина"], "валера": ["валерий", "валерия"], "вася": ["василий"], "витя": ["виктор"], "вова": ["владимир"], "володя": ["владимир"], "влад": ["владислав"],
        "слава": ["вячеслав", "ярослав", "станислав"], "гена": ["геннадий"], "жора": ["георгий"], "гоша": ["георгий", "егор"], "гриша": ["григорий"], "даня": ["даниил"], "дэн": ["денис"], "дима": ["дмитрий"], "митя": ["дмитрий"],
        "женя": ["евгений", "евгения"], "ваня": ["иван"], "илюша": ["илья"], "костя": ["константин"], "лева": ["лев"], "леня": ["леонид"], "макс": ["максим"], "миша": ["михаил"], "коля": ["николай"], "олежка": ["олег"], "паша": ["павел"],
        "петя": ["петр"], "рома": ["роман"], "русик": ["руслан"], "сема": ["семен"], "сережа": ["сергей"], "серега": ["сергей"], "стас": ["станислав"], "степа": ["степан"], "федя": ["федор"], "эдик": ["эдуард"], "юра": ["юрий"],
        "настя": ["анастасия"], "аня": ["анна"], "вика": ["виктория"], "галя": ["галина"], "даша": ["дарья"], "катя": ["екатерина"], "лена": ["елена"], "лиза": ["елизавета"], "ира": ["ирина"], "ксюша": ["ксения"], "лида": ["лидия"],
        "люба": ["любовь"], "люда": ["людмила"], "рита": ["маргарита"], "маша": ["мария"], "надя": ["надежда"], "наташа": ["наталья", "наталия"], "оля": ["ольга"], "света": ["светлана"], "соня": ["софья", "софия"], "таня": ["татьяна"],
        "юля": ["юлия"],
    ]
}
