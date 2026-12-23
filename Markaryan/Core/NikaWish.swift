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
        if lower.unicodeScalars.contains(where: { (0x3400...0x9FFF).contains($0.value) }) { return chinese(lower.filter { $0.isLetter || $0.isNumber }, name: name, screen: screen) }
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
            // «Отлично, спасибо», «понятно, спасибо» — прощание, а одно «понятно» — нет.
            if rest.allSatisfy(praise.contains) { return .thanks }
            // «Спасибо, хватит» — прощание; «спасибо, закройся», «спасибо, назад» — решает остальное.
            let tail = parse(rest.joined(separator: " "), name: name, screen: screen, editing: editing, compact: compact, asked: asked)
            return tail == .hush ? .thanks : tail
        }
        if words.allSatisfy({ hushWords.contains($0) || byeWords.contains($0) }) { return words.contains(where: byeWords.contains) ? .thanks : .hush }
        if words.allSatisfy({ endWords.contains($0) || callWords.contains($0) }), words.contains(where: endWords.contains) { return .close }
        // «Шаг назад» в студии — отменить правку, а не уйти.
        if editing, words.contains("шаг") { return nil }
        if words.allSatisfy({ backWords.contains($0) || backSoft.contains($0) }), words.contains(where: backWords.contains) { return .back }
        // «Назад к смете», а смета и открыта — человек хочет её видеть.
        if words.contains(where: backWords.contains) {
            let object = words.filter { !backWords.contains($0) && !["к", "ко", "в", "на", "to", "the", "a", "al", "la"].contains($0) }
            return !object.isEmpty && object.allSatisfy({ isTitle($0, of: screen) }) && !editing ? .fold : nil
        }
        if words.allSatisfy({ foldVerbs.contains($0) || ownWords.contains($0) }), words.contains(where: foldVerbs.contains) {
            // «Сверни панель» в студии, когда Ника уже плашка, — о листе студии.
            return editing && compact && words.contains("панель") ? nil : .fold
        }
        return closing(words, screen: screen, editing: editing, compact: compact)
    }

    /// По‑китайски — без пробелов: «请收起来吧», «妮卡，返回上一页», «关闭预算».
    private static func chinese(_ text: String, name: String, screen: String) -> NikaWish? {
        if let wish = chinese[text] { return wish }
        var text = text
        for word in [plain(name), "妮卡", "请", "帮我", "一下", "吧", "可以", "你"] where !word.isEmpty { text = text.replacingOccurrences(of: word, with: "") }
        if text.isEmpty { return .unfold }
        if let wish = chinese[text] { return wish }
        guard let verb = ["关闭", "关掉", "关上", "收起"].first(where: { text.hasPrefix($0) }) else { return nil }
        let object = String(text.dropFirst(verb.count))
        if ["页面", "这个页面", "屏幕", "这个"].contains(object) { return .back }
        let title = plain(screen).filter { $0.isLetter || $0.isNumber }
        return title.count >= 2 && object.count >= 2 && (title.contains(object) || object.contains(title)) ? .closeScreen(object) : nil
    }

    /// Слово из заголовка открытого экрана в любом падеже.
    private static func isTitle(_ word: String, of screen: String) -> Bool {
        word.count >= 4 && tokens(plain(screen)).contains { $0.count >= 4 && $0.prefix(4) == word.prefix(4) }
    }

    /// «Закрой …» и «убери …»: саму Нику, экран или то, что назвали.
    private static func closing(_ words: [String], screen: String, editing: Bool, compact: Bool) -> NikaWish? {
        guard let verb = words.first(where: { closeVerbs.contains($0) || removeVerbs.contains($0) || foldVerbs.contains($0) }) else { return nil }
        let object = words.filter { !closeVerbs.contains($0) && !removeVerbs.contains($0) && !foldVerbs.contains($0) && !around.contains($0) }
        let mine = object.allSatisfy(ownWords.contains)
        // «Убери экран», «сверни экран» — назван экран; «убери приёмку» — предмет или запись: решит помощник.
        if removeVerbs.contains(verb), !object.isEmpty, object.allSatisfy(screenWords.contains), !editing { return .back }
        if removeVerbs.contains(verb) {
            guard mine else { return nil }
            let herself = object.contains { ["себя", "тебя", "шар", "шарик", "кружок", "помощника", "помощницу", "плашку", "панель", "чат", "переписку"].contains($0) }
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
        let named = object.filter { w in screens.contains { w.hasPrefix($0) } || isTitle(w, of: screen) }
        guard !named.isEmpty, object.allSatisfy({ named.contains($0) || screenWords.contains($0) || ownWords.contains($0) }) else { return nil }
        return .closeScreen(named.joined(separator: " "))
    }

    /// Имя в любом падеже: «Нику», «Никой», «Максу». «Макет» и «никак» — не имена.
    private static func isName(_ word: String, of name: String) -> Bool {
        // Имя могли дать из двух слов: зовут по любому.
        let parts = tokens(plain(name))
        if parts.count > 1 { return parts.contains { isName(word, of: $0) } }
        guard let name = parts.first, name.count >= 3, let last = name.last else { return false }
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
    /// Фразы, как их говорят: слова, которые ничего не меняют, из них уходят так же, как из сказанного.
    private static func list(_ s: String) -> Set<String> {
        Set(s.split(separator: ",").map { phrase in tokens(plain(String(phrase))).filter { !fillers.contains($0) }.joined(separator: " ") }.filter { !$0.isEmpty })
    }

    // MARK: Слова

    private static let fillers = words("эй слушай hey пожалуйста ну так давай ладно окей ок хорошо а и уже теперь сейчас можешь можете можно ка мне ты нет наконец please ok okay now "
        + "you can just por favor ahora ya puedes")
    private static let thanksWords = words("very much a lot спасибо спасибочки благодарю большое огромное тебе вам thanks thank gracias muchas")
    private static let praise = words("понятно ясно понял поняла отлично супер класс круто здорово прекрасно замечательно великолепно все great perfect got it no perfecto genial")
    private static let byeWords = words("все пока bye done")
    private static let hushWords = words("минуточку минуту секундочку тишина прекращай callate cállate стоп стой хватит достаточно замолчи помолчи молчи тихо тише остановись прекрати перестань говорить заткнись отстань отвали "
        + "подожди погоди минутку секунду stop enough quiet wait basta silencio espera")
    private static let endWords = words("сбрось сбрасывай end завершить заверши завершай завершаем завершите закончи закончить закончим заканчивай заканчиваем отбой отключись отключайся "
        + "выключись выключайся прощай конец свободна свободен goodbye finish adios adiós termina")
    private static let callWords = words("вызов звонок разговор связь связи беседу call the conversation llamada la")
    private static let backWords = words("назад вернись вернуться обратно back atras atrás vuelve")
    private static let backSoft = words("take one step шаг на экран прежний предыдущий верни меня нас я мы туда где был была были go to me")
    private static let foldVerbs = words("escondete escóndete свернись сверни сверните сворачивайся сворачивай свернуться спрячься скройся исчезни уберись уйди отойди подвинься уменьшись "
        + "сожмись minimize hide minimiza ocultate ocúltate")
    /// О самой Нике и её окне.
    private static let ownWords = words("шар шарик кружок себя тебя это эту ее чат переписку разговор беседу вниз окно окошко панель плашку помощника помощницу совсем с экрана yourself "
        + "window panel it this ventana esto")
    private static let closeVerbs = words("закройся закрывайся закрыться закрой закройте закрывай закрыть выйди выйти close dismiss exit cierra cierrate ciérrate cerrar")
    private static let removeVerbs = words("убери уберите убрать убирай спрячь скрой")
    private static let around = words("из отсюда по of the la el de")
    private static let screenWords = words("экран функцию страницу раздел вкладку screen page pantalla")
    /// Дела: их закрывают, когда сделали.
    private static let doable = words("задачу задача этап замечание платеж вопрос счет акт дверь шторы кран")
    /// Основы названий экранов, которые открывает Ника.
    private static let screens = words("walkthrough drawings paseo калькулят смет студи скан рулетк прогулк приемк закупк профил магазин контакт чертеж макет помощь поддержк calculator estimate studio scan "
        + "profile calculadora presupuesto estudio")

    /// Фразы целиком.
    private static let phrases: [(Set<String>, NikaWish)] = [
        (list("не показывай себя, не показывайся, свернись я посмотрю, go away, no molestes, не мешай, мешаешь, не видно, ничего не видно, не вижу, ничего не вижу, загораживаешь, дай посмотреть, дай глянуть, дай я посмотрю, хочу посмотреть, "
            + "я хочу посмотреть, стань маленькой, стань меньше, сделайся меньше, сверни в маленькую, покажи экран, я посмотрю, я сам посмотрю, я сама посмотрю, "
            + "освободи экран, get out of the way, let me see, déjame ver, dejame ver"), .fold),
        (list("выключи звонок, выключи разговор, see you, see you later, bye bye, hasta luego, hasta mañana, положи трубку, клади трубку, вешай трубку, до свидания, до встречи, до завтра, до вечера, до скорого, увидимся, до связи, быть свободна, быть свободен, "
            + "hang up, cuelga"), .close),
        (list("больше не нужно, больше не надо, не надо ничего, все понятно, все ясно, that's all, that's it, nothing else, no thanks, no thank you, nada más, nada mas, no gracias, пока пока, на этом все, на сегодня все, на сегодня хватит, это все, больше ничего, больше ничего не надо, больше ничего не нужно, ничего не надо, "
            + "ничего больше, that s all, that is all, eso es todo"), .thanks),
        (list("не слушай меня, не слушай нас, не подслушивай, хватит меня слушать, перестань меня слушать, поставь на паузу, don't listen, do not listen, turn off the microphone, turn the microphone off, turn off the mic, mute yourself, no escuches, deja de escuchar, apaga el micrófono, apaga el microfono, не слушай, хватит слушать, все хватит слушать, перестань слушать, выключи микрофон, отключи микрофон, пауза, на паузу, stop listening, pause, mute, "
            + "pausa"), .mute),
        (list("stop it, stop talking, be quiet, shut up, wait a minute, wait a second, one moment, one second, hold on, un momento, espera un momento, espera un segundo, deja de hablar, не говори, не разговаривай, не болтай"), .hush),
        (list("где, где ты, алло, are you there, can you hear me, estás ahí, estas ahi, me oyes, развернись, разверни, развернись обратно, покажись, появись, слышишь, слышишь меня, меня слышишь, are there, unfold"), .unfold),
        (list("что что, я не расслышала, я не расслышал, я тебя не расслышала, я тебя не расслышал, не поняла, не понял, я не поняла, я не понял, repeat that, say that again, come again, what did you say, pardon, i didn't hear, i didn't hear you, i didn't catch that, repítelo, repitelo, otra vez, qué has dicho, que has dicho, qué dijiste, no te oí, no te oi, no te entendí, повтори, повтори еще раз, еще раз, скажи еще раз, что сказала, что сказал, не расслышала, не расслышал, не услышала, не услышал, как как, repeat, "
            + "say again, repite"), .again),
        (list("верни где я был, верни где я была, верни меня где я был, верни меня где я была, верни где мы были, предыдущий экран, прежний экран"), .back),
    ]
    /// В студии и «Правке плана» это о предмете и правке: повернуть, вернуть отменённое.
    private static let editorPhrases = list("развернись, разверни, развернись обратно, повтори, повтори еще раз, еще раз")
    /// Ответы на вопрос Ники.
    private static let answers = list("не поняла, не понял, я не поняла, я не понял, где, минуту, no gracias, no thanks, не вижу, ничего не вижу, не видно, ничего не видно, покажи экран, повтори, еще раз, хочу посмотреть, я хочу посмотреть")
    private static let chinese: [String: NikaWish] = [
        "收起": .fold, "收起来": .fold, "最小化": .fold, "让开": .fold, "关闭": .close, "关掉": .close, "再见": .close, "挂断": .close, "结束": .close, "谢谢": .thanks,
        "好了": .thanks, "就这样": .thanks, "别听了": .mute, "暂停": .mute, "停": .hush, "停止": .hush, "安静": .hush, "别说了": .hush, "等一下": .hush, "返回": .back, "回去": .back,
        "隐藏": .fold, "缩小": .fold, "别挡着": .fold, "挂断电话": .close, "挂电话": .close, "挂了": .close, "拜拜": .close, "谢谢你": .thanks, "没事了": .thanks, "没有了": .thanks, "不用了": .thanks,
        "别听": .mute, "关掉麦克风": .mute, "关闭麦克风": .mute, "闭嘴": .hush, "等等": .hush, "等": .hush, "安静点": .hush, "返回上一页": .back, "回到上一页": .back, "上一页": .back, "后退": .back,
        "在吗": .unfold, "你在吗": .unfold, "没听清": .again, "没听懂": .again, "说什么": .again, "你说什么": .again, "再说一次": .again,
        "展开": .unfold, "再说一遍": .again, "重复": .again,
    ]
}
