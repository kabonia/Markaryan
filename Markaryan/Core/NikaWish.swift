import Foundation

// MARK: - Просьба к самой Нике
// «Сверни», «закройся», «не слушай», «назад» — не о приложении, а о ней: разбираются на телефоне, до сервера. Там для такой
// просьбы нет действия, и ответом мог бы стать переход на другой экран. Сомнение — в пользу экрана: открытое уходит, только
// если человек назвал его или сказал «назад». Порядок в разговоре: ответ «да» или «нет» на вопрос, потом эта таблица, потом
// остальное. Чистый Foundation, проверка — Tests/NikaWish.

enum NikaWish: Equatable, Sendable {
    /// «Сверни», «не мешай», «дай посмотреть»: панель и чат становятся плашкой, плашка — шаром. Без слов.
    case fold
    /// «Закройся», «закрой это», «завершить», «до свидания»: микрофон выключен, остаётся шар, экран на месте.
    case close
    /// «Спасибо», «всё», «больше ничего»: «Пожалуйста!» — и микрофон выключен, плашка остаётся.
    case thanks
    /// «Не слушай», «пауза»: микрофон выключен молча.
    case mute
    /// «Стоп», «хватит», «подожди»: замолчать и слушать. На вопрос «делаем?» — это «нет».
    case hush
    /// «Назад», «вернись», «закрой экран»: прежнее место, один шаг.
    case back
    /// «Закрой смету», «выйди из студии»: закрыть названное, если открыто именно оно.
    case closeScreen(String)
    /// «Развернись», «покажись», «ты тут?», одно имя: плашка или шар — в панель, слушает.
    case unfold
    /// «Повтори», «что ты сказала», «не расслышала»: тот же звук ещё раз.
    case again

    /// - Parameters:
    ///   - name: имя помощника; `screen` — заголовок верхнего экрана.
    ///   - editing: открыта студия или «Правка плана»: там «убери» и «окно» — о предмете и проёме.
    ///   - compact: Ника уже плашка: «убери это» — скорее об экране.
    ///   - asked: Ника только что спросила: «не вижу», «покажи экран» — ответ ей, а не просьба подвинуться.
    static func parse(_ text: String, name: String = "Ника", screen: String = "", editing: Bool = false, compact: Bool = false, asked: Bool = false) -> NikaWish? {
        let lower = plain(text)
        if let wish = chinese[lower.filter { $0.isLetter || $0.isNumber }] { return wish }
        let all = tokens(lower)
        guard !all.isEmpty, all.count <= 9 else { return nil }
        var words = all.filter { !fillers.contains($0) && !isName($0, of: name) }
        // Одно имя — позвали; одно «ну» или «пожалуйста» — ничего.
        guard !words.isEmpty else { return all.contains { isName($0, of: name) } ? .unfold : nil }
        // «Закройся на минуту» — то же, что «закройся».
        if words.count >= 3, words[words.count - 2] == "на", ["минуту", "минутку", "секунду", "время"].contains(words[words.count - 1]) { words.removeLast(2) }
        let phrase = words.joined(separator: " ")
        if editing && editorPhrases.contains(phrase) || asked && answers.contains(phrase) { return nil }
        // «Ты тут?», «Ника, ты здесь?» — позвали; одно «здесь» — о месте на экране.
        if ["тут", "здесь"].contains(phrase) { return all.contains { $0 == "ты" || isName($0, of: name) } ? .unfold : nil }
        for (list, wish) in phrases where list.contains(phrase) { return wish }
        // «Всё, больше ничего», «всё, закройся» — решает то, что после «всё»; «всё, открой деньги» — просьба к приложению.
        if words[0] == "все", words.count > 1,
           let tail = parse(words.dropFirst().joined(separator: " "), name: name, screen: screen, editing: editing, compact: compact, asked: asked) {
            return tail == .hush ? .thanks : tail
        }
        let rest = words.filter { !thanksWords.contains($0) }
        if rest.count < words.count {
            if rest.isEmpty { return .thanks }
            // «Спасибо, хватит» — прощание; «спасибо, закройся», «спасибо, назад» — решает остальное.
            let tail = parse(rest.joined(separator: " "), name: name, screen: screen, editing: editing, compact: compact, asked: asked)
            return tail == .hush ? .thanks : tail
        }
        if words.allSatisfy({ hushWords.contains($0) || byeWords.contains($0) }) { return words.contains(where: byeWords.contains) ? .thanks : .hush }
        if words.allSatisfy({ endWords.contains($0) || callWords.contains($0) }), words.contains(where: endWords.contains) { return .close }
        // «Шаг назад» в студии — отменить правку, а не уйти.
        if editing, words.contains("шаг") { return nil }
        if words.allSatisfy({ backWords.contains($0) || backSoft.contains($0) }), words.contains(where: backWords.contains) { return .back }
        if words.allSatisfy({ foldVerbs.contains($0) || ownWords.contains($0) }), words.contains(where: foldVerbs.contains) {
            // «Сверни панель» в студии, когда Ника уже плашка, — о листе студии.
            return editing && compact && words.contains("панель") ? nil : .fold
        }
        return closing(words, screen: screen, editing: editing, compact: compact)
    }

    /// «Закрой …» и «убери …»: саму Нику, экран или то, что назвали.
    private static func closing(_ words: [String], screen: String, editing: Bool, compact: Bool) -> NikaWish? {
        guard let verb = words.first(where: { closeVerbs.contains($0) || removeVerbs.contains($0) }) else { return nil }
        let object = words.filter { !closeVerbs.contains($0) && !removeVerbs.contains($0) && !around.contains($0) }
        let mine = object.allSatisfy(ownWords.contains)
        if removeVerbs.contains(verb) {
            guard mine else { return nil }
            let herself = object.contains { ["себя", "тебя", "помощника", "помощницу", "плашку", "панель", "чат", "переписку"].contains($0) }
            return herself || !(editing || compact) ? .fold : nil
        }
        if mine {
            if editing, compact, object.contains("панель") { return nil }
            // «Выйди отсюда» — с экрана; одно «выйди» — скорее ей.
            return words.contains("отсюда") ? .back : .close
        }
        // «Закрой задачу», «закрой этап» — отметить сделанным, а не уйти с экрана.
        if object.contains(where: doable.contains) { return nil }
        if object.allSatisfy(screenWords.contains) { return .back }
        // Назван экран: основа из списка или слово из его заголовка.
        let title = tokens(plain(screen)).filter { $0.count >= 4 }
        let named = object.filter { w in screens.contains { w.hasPrefix($0) } || title.contains { w.count >= 4 && $0.prefix(4) == w.prefix(4) } }
        guard !named.isEmpty, object.allSatisfy({ named.contains($0) || screenWords.contains($0) || ownWords.contains($0) }) else { return nil }
        return .closeScreen(named.joined(separator: " "))
    }

    /// Имя в любом падеже: «Нику», «Никой», «Максу». «Макет» и «никак» — не имена.
    private static func isName(_ word: String, of name: String) -> Bool {
        let name = plain(name).trimmingCharacters(in: .whitespaces)
        guard name.count >= 3, let last = name.last else { return false }
        let vowel = "аяоеийыь".contains(last)
        let base = vowel ? String(name.dropLast()) : name
        guard word.hasPrefix(base) else { return false }
        return (vowel ? vowelEnds : consonantEnds).contains(String(word.dropFirst(base.count)))
    }
    private static let vowelEnds: Set<String> = ["", "а", "я", "у", "ю", "е", "и", "ы", "о", "й", "ь", "ой", "ей", "ою", "ею"]
    private static let consonantEnds: Set<String> = ["", "а", "у", "е", "ом", "ем"]

    private static func plain(_ s: String) -> String { s.lowercased().replacingOccurrences(of: "ё", with: "е") }
    private static func tokens(_ s: String) -> [String] { s.split { !$0.isLetter && !$0.isNumber }.map(String.init) }
    private static func words(_ s: String) -> Set<String> { Set(s.split(separator: " ").map(String.init)) }
    private static func list(_ s: String) -> Set<String> { Set(s.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }) }

    // MARK: Слова

    private static let fillers = words("пожалуйста ну так давай ладно окей ок хорошо а и уже теперь сейчас можешь можете можно ка мне ты нет наконец please ok okay now "
        + "you can just por favor ahora ya puedes")
    private static let thanksWords = words("спасибо спасибочки благодарю большое огромное тебе вам thanks thank gracias muchas")
    private static let byeWords = words("все пока bye done")
    private static let hushWords = words("стоп стой хватит достаточно замолчи помолчи молчи тихо тише остановись прекрати перестань говорить заткнись отстань отвали "
        + "подожди погоди минутку секунду stop enough quiet wait basta silencio espera")
    private static let endWords = words("завершить заверши завершай завершаем завершите закончи закончить закончим заканчивай заканчиваем отбой отключись отключайся "
        + "выключись выключайся прощай конец свободна свободен goodbye finish adios adiós termina")
    private static let callWords = words("звонок разговор связь связи беседу call the conversation llamada la")
    private static let backWords = words("назад вернись вернуться обратно back atras atrás vuelve")
    private static let backSoft = words("шаг на экран прежний предыдущий верни меня нас я мы туда где был была были go to me")
    private static let foldVerbs = words("свернись сверни сверните сворачивайся сворачивай свернуться спрячься скройся исчезни уберись уйди отойди подвинься уменьшись "
        + "сожмись minimize hide minimiza ocultate ocúltate")
    /// О самой Нике и её окне.
    private static let ownWords = words("себя тебя это эту ее чат переписку разговор беседу вниз окно окошко панель плашку помощника помощницу совсем с экрана yourself "
        + "window panel it this ventana esto")
    private static let closeVerbs = words("закройся закрывайся закрыться закрой закройте закрывай закрыть выйди выйти close dismiss exit cierra cierrate ciérrate cerrar")
    private static let removeVerbs = words("убери уберите убрать убирай спрячь скрой")
    private static let around = words("из отсюда по of the la el de")
    private static let screenWords = words("экран функцию страницу раздел вкладку screen page pantalla")
    /// Дела: их закрывают, когда сделали.
    private static let doable = words("задачу задача этап замечание платеж вопрос счет акт дверь шторы кран")
    /// Основы названий экранов, которые открывает Ника.
    private static let screens = words("калькулят смет студи скан рулетк прогулк приемк закупк профил магазин контакт чертеж макет помощь поддержк calculator estimate studio scan "
        + "profile calculadora presupuesto estudio")

    /// Фразы целиком.
    private static let phrases: [(Set<String>, NikaWish)] = [
        (list("не мешай, мешаешь, не видно, ничего не видно, не вижу, ничего не вижу, загораживаешь, дай посмотреть, дай глянуть, дай я посмотрю, хочу посмотреть, "
            + "я хочу посмотреть, стань маленькой, стань меньше, сделайся меньше, сверни в маленькую, покажи экран, я посмотрю, я сам посмотрю, я сама посмотрю, "
            + "освободи экран, get out of the way, let me see, déjame ver, dejame ver"), .fold),
        (list("положи трубку, клади трубку, вешай трубку, до свидания, до встречи, до завтра, до вечера, до скорого, увидимся, до связи, быть свободна, быть свободен, "
            + "hang up, cuelga"), .close),
        (list("пока пока, на этом все, на сегодня все, на сегодня хватит, это все, больше ничего, больше ничего не надо, больше ничего не нужно, ничего не надо, "
            + "ничего больше, that s all, that is all, eso es todo"), .thanks),
        (list("не слушай, хватит слушать, все хватит слушать, перестань слушать, выключи микрофон, отключи микрофон, пауза, на паузу, stop listening, pause, mute, "
            + "pausa"), .mute),
        (list("не говори, не разговаривай, не болтай"), .hush),
        (list("развернись, разверни, развернись обратно, покажись, появись, слышишь, слышишь меня, меня слышишь, are there, unfold"), .unfold),
        (list("повтори, повтори еще раз, еще раз, скажи еще раз, что сказала, что сказал, не расслышала, не расслышал, не услышала, не услышал, как как, repeat, "
            + "say again, repite"), .again),
        (list("верни где я был, верни где я была, верни меня где я был, верни меня где я была, верни где мы были, предыдущий экран, прежний экран"), .back),
    ]
    /// В студии и «Правке плана» это о предмете и правке: повернуть, вернуть отменённое.
    private static let editorPhrases = list("развернись, разверни, развернись обратно, повтори, повтори еще раз, еще раз")
    /// Ответы на вопрос Ники.
    private static let answers = list("не вижу, ничего не вижу, не видно, ничего не видно, покажи экран, повтори, еще раз, хочу посмотреть, я хочу посмотреть")
    private static let chinese: [String: NikaWish] = [
        "收起": .fold, "收起来": .fold, "最小化": .fold, "让开": .fold, "关闭": .close, "关掉": .close, "再见": .close, "挂断": .close, "结束": .close, "谢谢": .thanks,
        "好了": .thanks, "就这样": .thanks, "别听了": .mute, "暂停": .mute, "停": .hush, "停止": .hush, "安静": .hush, "别说了": .hush, "等一下": .hush, "返回": .back, "回去": .back,
        "展开": .unfold, "再说一遍": .again, "重复": .again,
    ]
}
