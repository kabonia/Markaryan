import Foundation

// MARK: - Ника: какого она размера, слушает ли и что показывает
// Чистая логика, без экрана, звука и сети. Сюда приходит, что случилось (`Event`), отсюда — что сделать с самой Никой (`Effect`).
// Открыть, закрыть или сменить экран среди действий нельзя — такого действия нет. Поэтому ни сворачивание, ни «Завершить» не
// могут увести человека с нужного экрана: переходы делает только дверь (Views/NikaDoor.swift) и только по просьбе открыть.
// Микрофон (`ear`) и дело (`busy`) — разные вещи: «Слушаю» написано, только когда микрофон и правда включён.
// Проверка — Tests/NikaStage: таблица переходов и 20 000 случайных разговоров.

struct NikaStage: Equatable, Sendable {
    /// Размер. Карточка вопроса — та же плашка со вторым рядом кнопок, отдельного размера у неё нет.
    enum Size: Int, CaseIterable, Sendable { case orb, pill, panel, chat }

    /// Микрофон.
    enum Ear: Equatable, Sendable {
        case off(NikaCall.Pause)
        /// Включается: разрешения, наушники.
        case opening
        case open
    }

    /// Чем занята.
    enum Busy: Equatable, Sendable {
        case no
        /// Слышит речь.
        case hearing
        /// Ждёт ответа сервера или делает дело.
        case thinking
        /// Голос звучит на самом деле, а не качается.
        case speaking
    }

    /// Крупная строка вместо состояния: итог дела или сообщение. `until` nil — пока не скажут новое или не нажмут кнопку.
    struct News: Equatable, Sendable {
        var state: NikaCall.State
        var at: TimeInterval
        var until: TimeInterval?
    }

    /// «Рендер · 4 кредита. Делаем?» — ждёт ответа.
    struct Ask: Equatable, Sendable {
        var state: NikaCall.State
        var at: TimeInterval
        /// До этой секунды «да» принимается голосом; nil — вопрос ещё звучит. Кнопкой — всё время, пока он на экране.
        var spokenUntil: TimeInterval?
    }

    /// Что сделала просьба.
    enum Did: Equatable, Sendable {
        /// Открыла экран или что‑то поменяла на открытом: человек хочет это видеть — Ника маленькая.
        case shown
        /// Записала трату, задачу, заметку: на экране не видно, итог — у самой Ники.
        case saved
        /// Только ответила, на виду число: «412 000 ₽».
        case told
        /// Несколько дел за одну просьбу: список с «Отменить» у каждого — его успевают прочитать.
        case many
    }

    /// Почему Ники не видно или она молчит: пройдёт само — вернётся сама.
    enum Away: Int, CaseIterable, Sendable {
        case camera, keyboard, system
        case background, phone, headphones, sound
        /// Пока это на экране, Ники нет совсем; начатое она договорит. От остального замолкает сразу.
        var hides: Bool { self == .camera || self == .keyboard || self == .system }
    }

    enum Event: Equatable, Sendable {
        // Касания
        /// Шар или тело плашки · большой шар в панели.
        case tapped, bigOrb
        /// «Свернуть», жест вниз, касание экрана мимо Ники.
        case fold
        /// Крестик, «Завершить».
        case close
        /// Микрофон на плашке.
        case mic
        /// «Говорить», ссылка, «Спросить голосом» · «Чат», поиск «Спросить Нику про …».
        case talk, chat
        /// «Да» или «Не надо» — голосом или кнопкой.
        case answered(Bool)
        /// Слова о самой Нике. «Назад» и «закрой смету» меняют здесь только её размер: экран — дело двери.
        case wish(NikaWish)
        // Ход разговора
        case micOn, micFailed(NikaCall.State)
        /// Первое слово · фраза ушла · первый звук ответа · и договорила, и доделала.
        case heard, asked, sounded, replied
        case notForMe, unclear
        /// Просьба начала открывать экран — Ника уже маленькая, экран ещё едет.
        case opening(String)
        /// Смотрит на снимок: дольше обычного ответа, и он уже оплачен — «Связь слабая» и отказ приходят на минуту позже.
        case looking(String)
        /// `show` — есть где посмотреть: «Показать» рядом с «Отменить».
        case did(Did, String, detail: String, undo: Bool, show: Bool = false)
        case question(NikaCall.State)
        case message(NikaCall.State)
        /// Просьба пришла из Siri: приложение открылось само, микрофон человек не включал.
        case siri
        // Снаружи
        case away(Away), back(Away)
        /// Раз в секунду, пока Ника не шар.
        case tick
    }

    enum Effect: Equatable, Sendable {
        /// Прежнее место Ники недолго ловит касания впустую. Всегда первым.
        case shield
        /// Включить микрофон; ответ — `micOn` или `micFailed`.
        case startMic
        /// Слушать следующую фразу: микрофон уже включён.
        case listen
        /// Микрофон выключить, звук отпустить. Всегда после того, как сменился вид.
        case stopMic
        /// Замолчать на полуслове.
        case stopVoice
        /// Фраза кончена — отправить, не дожидаясь паузы.
        case finishPhrase
        /// Ответа больше не ждём: номер просьбы сменился.
        case dropRequest
        /// Вопрос снят — это «нет».
        case decline
        /// Прошло 15 минут: разговор с чистого листа.
        case newTalk
        case cue(Cue)
    }
    /// Короткие звуки: слышно тому, кто не смотрит на экран.
    enum Cue: Sendable { case listen, pause, error }

    // MARK: Сроки, которых нет в NikaCall

    /// Вопрос без ответа снимается сам.
    static let askSeconds: TimeInterval = 120
    /// Перерыв короче — слушает дальше сама.
    static let returnSeconds: TimeInterval = 60
    /// Не слушает столько — сама уходит в шар; разговор помнится `resumeSeconds`.
    static let leaveSeconds: TimeInterval = 60
    /// «Открыла приёмку» — столько после показа и после голоса.
    static let shownSeconds: TimeInterval = 2.5
    /// Число — столько: его читают.
    static let toldSeconds: TimeInterval = 8
    /// «Это вы мне?», «Не расслышала».
    static let noteSeconds: TimeInterval = 5
    /// Чаще не переспрашиваем: рядом просто разговаривают.
    static let noteGap: TimeInterval = 60
    /// Экран едет дольше — «Открываю приёмку»; раньше подпись мигала бы.
    static let openingSeconds: TimeInterval = 0.6
    /// Ответа по снимку ждём настолько дольше.
    static let lookingSeconds: TimeInterval = 60

    // MARK: Состояние

    private(set) var size: Size = .orb
    private(set) var ear: Ear = .off(.rest)
    private(set) var busy: Busy = .no
    private(set) var news: News?
    private(set) var ask: Ask?
    private(set) var away: Set<Away> = []
    private var awaySince: TimeInterval?
    /// Перед перерывом слушала.
    private var listened = false
    /// Попрощались: договорит «Пожалуйста!» — и микрофон выключен.
    private var leaving = false
    /// Последняя просьба или ответ: 3 минуты тишины и 15 минут памяти — от неё.
    private(set) var lastAt: TimeInterval?
    /// С какой секунды занята этим делом · когда последний раз что‑то случилось.
    private var busySince: TimeInterval = 0
    private var movedAt: TimeInterval = 0
    private var ignored = 0
    private var notForMeAt: TimeInterval = -.infinity
    private var unclearOnce = false

    /// Микрофон включён: значок, кольцо, «Слушаю» — только от этого.
    var micOn: Bool { ear == .open }
    /// Включён или включается.
    var hearing: Bool { micOn || ear == .opening }
    /// Пишут, а не говорят: шар и свёрнутая плашка возвращают в переписку.
    var typing: Bool { ear == .off(.typing) }
    var visible: Bool { !away.contains { $0.hides } }
    /// Ответ — вслух; в переписке и в перерыве — только текстом.
    var aloud: Bool { !typing && !away.contains { !$0.hides } }
    /// Экран не гасить: слушает, думает или говорит.
    var keepsAwake: Bool { size != .orb && (hearing || busy != .no) }

    // MARK: Что показать

    /// Одно на всю Нику: вопрос важнее сообщения, сообщение — состояния.
    func shown(at now: TimeInterval) -> NikaCall.State {
        if let ask { return ask.state }
        if let news, news.until.map({ $0 > now || busy == .speaking }) ?? true {
            // Экран открылся сразу — «Открываю» не мигает.
            if case .opening = news.state, now - news.at < Self.openingSeconds { return state(at: now) }
            return news.state
        }
        return state(at: now)
    }

    /// Чем занята — мелкой строкой под итогом: «говорю», «слушаю».
    func state(at now: TimeInterval) -> NikaCall.State {
        switch busy {
        case .hearing: return .hearing
        case .thinking: return NikaCall.waiting(for: now - busySince)
        case .speaking: return .speaking
        case .no: break
        }
        switch ear {
        case .opening: return .connecting
        case .open: return .listening
        case .off(let why): return .paused(why)
        }
    }

    /// Подпись и кнопки — одни и те же в плашке, в панели и для VoiceOver.
    func line(at now: TimeInterval, name: String, male: Bool = false) -> NikaCall.Line {
        let shown = shown(at: now)
        var line = NikaCall.line(shown, name: name, male: male, meanwhile: state(at: now))
        // Касание перебивает её в панели (большой шар), а плашку — разворачивает.
        if size == .pill, shown == .speaking { line.detail = "" }
        return line
    }

    /// «Да» голосом ещё принимается.
    func hearsYes(at now: TimeInterval) -> Bool { ask.map { ($0.spokenUntil ?? .infinity) > now } ?? false }

    // MARK: Переходы

    mutating func on(_ event: Event, at now: TimeInterval) -> [Effect] {
        if event != .tick { movedAt = now }
        // Шар: разговора нет. Всё, что доделывается после закрытия, его не трогает.
        if size == .orb {
            switch event {
            case .tapped, .talk, .chat, .siri, .away, .back, .wish(.unfold): break
            case .question: return [.decline]
            default: return []
            }
        }
        let out = step(event, now)
        // Ники не видно, фраза договорена — под камерой и клавиатурой микрофон не остаётся включённым.
        guard !visible, hearing, busy == .no || busy == .hearing else { return out }
        off(.rest, now)
        var quiet = out.filter { effect in effect != .listen && effect != .cue(.listen) }
        quiet.append(.stopMic)
        return quiet
    }

    private mutating func step(_ event: Event, _ now: TimeInterval) -> [Effect] {
        switch event {
        case .tapped: return tapped(now)
        case .bigOrb: return bigOrb(now)
        case .fold: return resize(.pill)
        case .close: return close(now)
        case .mic:
            guard size != .chat else { return [] }
            return hearing ? mute(.muted, now, small: false) : listen(now)
        case .talk:
            guard visible else { return [] }
            return resize(.panel) + fresh(now) + listen(now)
        case .chat: return chat(now)
        case .answered(let yes):
            guard ask != nil else { return [] }
            ask = nil
            news = nil
            lastAt = now
            let quiet = silence(now)
            set(yes ? .thinking : .no, now)
            return quiet + goOn()
        case .wish(let wish): return self.wish(wish, now)

        case .micOn:
            guard ear == .opening else { return ear == .open ? [] : [.stopMic] }
            ear = .open
            return busy == .no ? [.cue(.listen), .listen] : []
        case .micFailed(let why):
            guard hearing else { return [] }
            off(.rest, now)
            news = News(state: why, at: now)
            return resize(.pill) + [.stopMic, .cue(.error)]
        case .heard:
            guard micOn, busy != .hearing else { return [] }
            // Заговорили поверх ответа — замолкает. Договаривают фразу после паузы — прежняя просьба снята.
            let out = busy == .thinking ? [.dropRequest] : silence(now)
            leaving = false
            set(.hearing, now)
            dropNews()
            return out
        case .asked:
            let quiet = silence(now)
            leaving = false
            unclearOnce = false
            set(.thinking, now)
            dropNews()
            lastAt = now
            return quiet
        case .sounded:
            if busy == .no || busy == .thinking { set(.speaking, now) }
            return []
        case .replied: return replied(now)
        case .notForMe:
            guard busy != .speaking else { return [] }
            set(.no, now)
            ignored += 1
            if ignored >= 3 { ignored = 0; return mute(.rest, now) }
            if now - notForMeAt > Self.noteGap {
                notForMeAt = now
                news = News(state: .notForMe, at: now, until: now + Self.noteSeconds)
            }
            return goOn()
        case .unclear:
            guard busy != .speaking else { return [] }
            set(.no, now)
            news = News(state: .unclear(again: unclearOnce), at: now, until: now + Self.noteSeconds)
            unclearOnce = true
            return [.cue(.error)] + goOn()
        case .opening(let what):
            if busy == .thinking { busySince = now }
            news = News(state: .opening(what), at: now)
            return resize(.pill)
        case .looking(let what):
            guard busy == .thinking else { return [] }
            busySince = now + Self.lookingSeconds
            news = News(state: .opening(what), at: now, until: busySince)
            return []
        case .did(let did, let text, let detail, let undo, let show):
            if busy == .thinking { busySince = now }
            var keep = Self.shownSeconds
            if did == .told { keep = Self.toldSeconds }
            if undo { keep = did == .many ? NikaCall.manySeconds : NikaCall.undoSeconds }
            let state: NikaCall.State = did == .many ? .deeds(text, detail: detail) : .done(text, detail: detail, undo: undo, show: show)
            news = News(state: state, at: now, until: now + keep)
            return did == .shown || did == .saved && size == .panel ? resize(.pill) : []
        case .question(let state):
            ask = Ask(state: state, at: now)
            news = nil
            return size == .panel ? resize(.pill) : []
        case .message(let state):
            news = News(state: state, at: now)
            return []
        case .siri:
            // Микрофон сам не включается: человек говорил с Siri, а не с Никой.
            let start = resize(.pill) + fresh(now) + silence(now), was = hearing
            off(.rest, now)
            set(.thinking, now)
            dropNews()
            lastAt = now
            return was ? start + [.stopMic] : start
        case .away(let why): return leave(why, now)
        case .back(let why): return comeBack(why, now)
        case .tick: return tick(now)
        }
    }

    // MARK: Касания

    private mutating func tapped(_ now: TimeInterval) -> [Effect] {
        guard visible else { return [] }
        switch size {
        case .orb:
            let start = fresh(now)
            return typing ? resize(.chat) + start : resize(.panel) + start + listen(now)
        case .pill:
            // Вопрос на экране: тело карточки не прячет его кнопки, а только замолкает.
            if ask != nil { return silence(now) + goOn() }
            if typing { return resize(.chat) }
            // Развернуть — только размер; микрофон был выключен — включается: одно касание, и можно говорить.
            let shape = resize(.panel)
            return hearing ? shape : shape + listen(now)
        case .panel: return bigOrb(now)
        case .chat: return []
        }
    }

    private mutating func bigOrb(_ now: TimeInterval) -> [Effect] {
        guard size == .panel else { return [] }
        switch busy {
        case .hearing: set(.thinking, now); return [.finishPhrase]
        case .thinking: set(.no, now); return [.dropRequest] + listen(now)
        case .speaking: return listen(now)
        case .no:
            if micOn { return mute(.muted, now, small: false) }
            return hearing ? [] : listen(now)
        }
    }

    private mutating func chat(_ now: TimeInterval) -> [Effect] {
        guard size != .chat, visible else { return [] }
        let start = resize(.chat) + fresh(now) + silence(now), was = hearing
        off(.typing, now)
        return was ? start + [.stopMic] : start
    }

    /// Закрыть — выключить микрофон и вернуть шар. Экран тот же: здесь о нём ничего не известно.
    private mutating func close(_ now: TimeInterval) -> [Effect] {
        var out = resize(.orb)
        if busy == .thinking { out.append(.dropRequest) }
        out += unask()
        news = nil
        ignored = 0
        leaving = false
        set(.no, now)
        if !typing { off(.rest, now) }
        // Сначала шар на экране, потом отпустить звук: остановка движка занимает до полусекунды.
        return out + [.stopVoice, .stopMic]
    }

    private mutating func wish(_ wish: NikaWish, _ now: TimeInterval) -> [Effect] {
        // Сказанное было о ней самой: ответа сервера никто не ждёт.
        if busy == .thinking || busy == .hearing { set(.no, now) }
        lastAt = now
        switch wish {
        case .fold where size == .pill && ask == nil, .close: return close(now)
        case .fold, .back, .closeScreen: return resize(.pill) + unask() + goOn()
        case .hush: return unask() + silence(now) + goOn()
        case .mute: return resize(.pill) + unask() + mute(.muted, now)
        case .unfold: return typing ? resize(.chat) : resize(.panel) + fresh(now) + listen(now)
        case .thanks:
            // «Пожалуйста!» звучит тем же движком, что и весь разговор; микрофон выключится, когда договорит.
            let out = resize(.pill) + unask() + silence(now)
            leaving = hearing
            set(.thinking, now)
            return out
        case .again:
            let quiet = silence(now)
            set(.thinking, now)
            return quiet
        }
    }

    // MARK: Ход разговора

    private mutating func replied(_ now: TimeInterval) -> [Effect] {
        guard busy != .hearing else { return [] }
        set(.no, now)
        lastAt = now
        ignored = 0
        ask?.spokenUntil = now + NikaCall.spokenYesSeconds
        // «Открываю…», «Смотрю на снимок» — пока делается; дальше на плашке итог или «Слушаю».
        if case .opening? = news?.state { news = nil }
        if let until = news?.until { news?.until = max(until, now + Self.shownSeconds) }
        if leaving { leaving = false; return mute(.rest, now) }
        return goOn()
    }

    /// Микрофон включён и дел нет — слушать дальше; выключен — так и остаётся.
    private func goOn() -> [Effect] { micOn && busy == .no ? [.listen] : [] }

    private mutating func silence(_ now: TimeInterval) -> [Effect] {
        guard busy == .speaking else { return [] }
        set(.no, now)
        return [.stopVoice]
    }

    private mutating func unask() -> [Effect] {
        guard ask != nil else { return [] }
        ask = nil
        return [.decline]
    }

    /// Человек заговорил — прежний итог уходит; «Отменить» остаётся свои десять секунд.
    private mutating func dropNews() {
        if case .done(_, _, let undo, _)? = news?.state, undo { return }
        if case .deeds? = news?.state { return }
        news = nil
    }

    /// Человек хочет сказать: говорит — замолкает, микрофон включается. Начатая просьба не теряется.
    private mutating func listen(_ now: TimeInterval) -> [Effect] {
        guard visible else { return [] }
        let quiet = silence(now)
        lastAt = now
        leaving = false
        away = []
        if case .micDenied? = news?.state { news = nil }
        if case .micBusy? = news?.state { news = nil }
        guard !hearing else { return quiet + goOn() }
        ear = .opening
        return quiet + [.startMic]
    }

    /// Уснула или попросили не слушать. Разговор помнится; одно касание — продолжить. Думает — ответ придёт и прозвучит.
    private mutating func mute(_ why: NikaCall.Pause, _ now: TimeInterval, small: Bool = true) -> [Effect] {
        let shape = small ? resize(.pill) : []
        guard hearing else { return shape }
        let quiet = silence(now)
        off(why, now)
        movedAt = now
        return shape + quiet + [.stopMic, .cue(.pause)]
    }

    // MARK: Камера, клавиатура, звонок, фон

    private mutating func leave(_ why: Away, _ now: TimeInterval) -> [Effect] {
        // Вопрос iPhone про микрофон — её собственный, это не перерыв.
        if why == .system, ear == .opening { return [] }
        guard away.insert(why).inserted else { return [] }
        if away.count == 1 {
            awaySince = now
            listened = hearing
        }
        guard size != .orb else { return [] }
        // Камеру открыла сама Ника и ещё говорит «Открываю скан» — договорит и замолчит (конец `on`).
        if why.hides, busy == .speaking || busy == .thinking { return [] }
        // Просьбу не бросаем: ответ придёт и будет на плашке.
        let quiet = silence(now)
        guard hearing else { return quiet }
        off(Self.pause(why), now)
        return quiet + [.stopMic]
    }

    private mutating func comeBack(_ why: Away, _ now: TimeInterval) -> [Effect] {
        guard away.remove(why) != nil, away.isEmpty else { return [] }
        let gone = now - (awaySince ?? now)
        guard size != .orb else { return [] }
        if gone >= NikaCall.resumeSeconds { return close(now) }
        // Переписка возвращается перепиской, звонок — плашкой: панель легла бы на «Сохранить план».
        guard !typing else { return [] }
        let small = resize(.pill)
        if hearing { return small }
        if listened, gone <= Self.returnSeconds { return small + listen(now) }
        if ear != .off(.muted) { off(.rest, now) }
        return small
    }

    static func pause(_ why: Away) -> NikaCall.Pause {
        switch why {
        case .phone: .phoneCall
        case .headphones: .headphones
        default: .rest
        }
    }

    // MARK: Время

    private mutating func tick(_ now: TimeInterval) -> [Effect] {
        if let until = news?.until, until <= now, busy != .speaking { news = nil }
        // 25 секунд без ответа: больше не ждём, фраза сохранена — «Ещё раз».
        if busy == .thinking, NikaCall.waiting(for: now - busySince) == .slow(failed: true) {
            set(.no, now)
            news = News(state: .slow(failed: true), at: now)
            return [.dropRequest, .cue(.error)] + goOn()
        }
        guard busy == .no else { return [] }
        if let asked = ask, now - max(asked.at, lastAt ?? 0) > Self.askSeconds { return unask() }
        // Наушники могут и не вернуться: дальше — как обычная пауза.
        guard away.subtracting([.headphones]).isEmpty else { return [] }
        if micOn, now - (lastAt ?? now) > NikaCall.restSeconds { return mute(.rest, now) }
        if !hearing, size != .chat, ask == nil, now - movedAt > Self.leaveSeconds { return close(now) }
        return []
    }

    /// Прошло 15 минут — новый разговор, и начинаем голосом.
    private mutating func fresh(_ now: TimeInterval) -> [Effect] {
        guard lastAt.map({ now - $0 >= NikaCall.resumeSeconds }) ?? true else { return [] }
        lastAt = now
        if typing { off(.rest, now) }
        return [.newTalk]
    }

    // MARK: Мелочи

    /// Меняется только размер: дело, микрофон и просьба — прежние. Прежнее место — под щитом.
    private mutating func resize(_ next: Size) -> [Effect] {
        guard next != size else { return [] }
        size = next
        return [.shield]
    }

    private mutating func set(_ next: Busy, _ now: TimeInterval) {
        busy = next
        busySince = now
        // Вопрос договорён или оборван — пошли секунды голосового «да».
        if next == .no, let ask, ask.spokenUntil == nil { self.ask?.spokenUntil = now + NikaCall.spokenYesSeconds }
    }

    private mutating func off(_ why: NikaCall.Pause, _ now: TimeInterval) {
        ear = .off(why)
        if busy == .hearing { set(.no, now) }
    }
}
