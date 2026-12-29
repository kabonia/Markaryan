import Foundation

// MARK: - «Скажите, что сломалось»: по словам — кто нужен и что сделать прямо сейчас
// «Течёт под раковиной» — сантехник, а пока перекройте воду. Правила на телефоне, без сети; не поняли — так и говорим и спрашиваем
// специальность. Цену не называем: её скажет мастер. Проверка — Tests/Contacts.

struct Trouble: Equatable {
    let trade: Trade
    /// Опасно ждать: сначала это, потом звонок.
    let urgent: Bool
    /// Что сделать до мастера. Русский ключ; пусто — ничего особенного.
    let first: String
    /// Русский ключ: кто нужен.
    var who: String { trade.title }

    private static let water = "Перекройте воду: кран обычно у счётчика."
    private static let power = "Выключите автомат в щитке и не трогайте это место."
    private static let gas = "Перекройте газ, откройте окна, не включайте свет и позвоните 104."
    private static let smoke = "Погасите огонь и откройте окна: угарный газ опасен."

    /// Основа с пробелом впереди — начало слова, с пробелами вокруг — слово целиком; «ё» пишем как «е».
    private struct Rule {
        let stems: [String]
        /// Второй признак, если одного слова мало. Порядок любой: «пахнет газом» и «газом пахнет».
        let with: [String]
        let trouble: Trouble

        init(_ trade: Trade, _ stems: [String], with: [String] = [], urgent: Bool = false, first: String = "") {
            (self.stems, self.with, trouble) = (stems, with, Trouble(trade: trade, urgent: urgent, first: first))
        }

        func fits(_ text: String) -> Bool { stems.contains { text.contains($0) } && (with.isEmpty || with.contains { text.contains($0) }) }
    }

    /// По порядку: опасное и точное — раньше.
    private static let rules: [Rule] = [
        Rule(.electrician, ["датчик дым", "smoke detector", "smoke alarm", "detector de humo", "烟雾报警"]),
        Rule(.heating, [" газ ", " газа ", " газу ", " газом ", " газе ", " газов", " gas ", "煤气", "燃气", "天然气"], with: ["пах", "воня", "вонь", "утеч", "утек", " шип", "свист", "травит", "чувству", " чую ", "smell", "stink", "leak", "hiss", "huele", " olor", "fuga", "escap", "味", "漏", "闻", "泄", "中毒"], urgent: true, first: gas),
        // «Газовый котёл течёт» — это вода, поэтому здесь только сам газ.
        Rule(.heating, [" газ "], with: ["течет", "подтек", "протек", "выходит"], urgent: true, first: gas),
        Rule(.heating, [" камин", " печь", " печи", " печк", " котел", " котла ", " дымоход", "fireplace", "chimney", "chimenea", "壁炉"], with: [" дым", "угар", "smok", "humo", "烟"], urgent: true, first: smoke),
        Rule(.electrician, ["искрит", "искрят", "искрил", " искр ", " искра", " искры ", "дымит", "задым", " дым ", " дыма ", " дымом ", " гарь ", " гарью ", " гари ", "горелым", "горелой", "сгорел",
                     " пален", "оплав", "плавит", " током ", "коротит", "коротнул", "замыкани", "замкнуло", " spark", "smoke", "smoking", "burning", "burnt smell", "smells burnt", " shock", "chispa", "a quemado", " humo ", "calambre",
                     "冒烟", "漏电", "触电", "焦"], urgent: true, first: power),
        Rule(.electrician, ["розетк", " провод", " щит", "выключател", " вилк", "удлинител", "socket", "outlet", " plug", " wire", "enchufe", "插座"], with: [" горит ", "загорел", "горяч", "греет", "нагрел", "трещит", " hot ", " fire", "caliente", "发热"], urgent: true, first: power),
        Rule(.heating, ["кондицион", "сплит систем", "air condition", "aire acondicionado", "空调"]),
        Rule(.heating, ["батаре", "радиатор", " котел", " котла ", "отоплен", "теплый пол", "теплые полы", "теплого пола", "radiator", "boiler", "heating", "caldera", "calefac", "暖气"], first: "Течёт — перекройте краны на трубах к батарее."),
        // Крыша и окно — раньше воды: их течь краном у счётчика не остановить.
        Rule(.roofer, [" крыша", " крыши", " крышу", " крыше", "кровл", "кровел", " roof", "tejado", "gotera", "屋顶"], first: "Поставьте ведро и уберите вещи от воды."),
        Rule(.windows, [" окн", " окон ", " оконн", "подоконник", "стеклопакет", " балкон", " лоджи", "window", "ventana", "窗"]),
        Rule(.plumber, ["капает", "течет", " текут ", " течь ", "протек", "протеч", "потек", "подтек", "залил", "заливает", "затоп", "потоп", "прорвал", "хлещет", " льет", " лужа", " leak", "dripping", "flood", "gotea", "fuga", "漏水", "滴水"], urgent: true, first: water),
        Rule(.plumber, [" труб", "шланг"], with: ["лопнул"], urgent: true, first: water),
        Rule(.plumber, ["засор", "не уходит вода", "вода не уходит", "забил", "унитаз", "смеситель", " кран", "раковин", " душ ", " душа ", " душе", " ванн", "бойлер", "водонагрев", " труб", "канализ", " слив", "туалет", "сануз", "нет воды", "горячей воды",
                     "clog", "blocked", " drain", "toilet", "faucet", " tap ", " sink", "shower", " pipe", "atasc", "grifo", "inodoro", "堵", "马桶", "水龙头", "阀"]),
        Rule(.electrician, ["розетк", "выключател", " свет", " ламп", "люстр", " провод", "автомат", " щит", "выбивает", " пробки ", "электр", "socket", "outlet", " light", "breaker", "enchufe", " luz ", "插座", "灯", "跳闸"]),
        // «Дверца» — у шкафа, она ниже.
        Rule(.doors, [" дверь", " двери", " дверей", " дверя", " дверн", " замок", " замк", " door", " lock", "puerta", "cerradura", "门", "锁"]),
        Rule(.tiler, ["плитк", "затирк", "кафел", " tile", "azulejo", "瓷砖"]),
        Rule(.floorer, ["ламинат", "паркет", "линолеум", "laminate", "parquet", " floor", "suelo", "地板"]),
        Rule(.floorer, [" пол ", " полы ", "половиц"], with: ["скрип", "вздул", "прогиба"]),
        Rule(.painter, [" обои", " обоев", "покрас", " краск", "потолок пожелт", "пятно на", "wallpaper", "paint", "papel pintado", "pintura", "壁纸", "油漆"]),
        Rule(.windows, [" дует ", "поддувает", "сквозняк", "стекло"]),
        Rule(.plasterer, ["штукатур", "стена осып", "трещин", "треснул", "plaster", "crack", "grieta", "裂缝"], first: "Отметьте края трещины карандашом и дату: будет видно, растёт ли."),
        Rule(.furniture, ["шкаф", "дверц", "кухн", "мебел", " петл", "ящик", "столешниц", "кроват", "тумб", "furniture", "cabinet", "mueble", "柜"]),
        Rule(.drywall, ["гипсокартон", "перегородк", "натяжн", "drywall", "石膏板"]),
        Rule(.carpenter, ["лестниц", "ступен", "stairs", "escalera", "楼梯"]),
        Rule(.facade, ["забор", "фасад", "facade", " fence", "fachada"]),
    ]

    /// «В ванной», «под раковиной», «у окна» — это где, а не что сломалось. «Из‑под окна» — само окно.
    private static let places = #" (в|на|из|с|у|около|возле) (ванной|ванную|ванных|душ|туалет|санузл|кухн|комнат|спальн|гостин|детск|коридор|прихож|балкон|лоджи)\S*"#
        + #"|(?<! из) (у|под|над|за|около|возле|рядом с) (ванн|раковин|унитаз|мойк|окн|двер)\S*"#
        + #"| in (the |my |our )?(bathroom|shower|kitchen|bedroom|hallway)\b| (at|near|by|under|behind) (the |my |our )?(sink|toilet|window|door)\b"#

    /// nil — не поняли.
    static func find(_ said: String) -> Trouble? {
        let text = (" " + said.lowercased().replacingOccurrences(of: "ё", with: "е").split { !$0.isLetter }.joined(separator: " ") + " ").replacingOccurrences(of: " не горит ", with: " ")
        let thing = text.replacingOccurrences(of: places, with: "", options: .regularExpression)
        // Кроме места, ничего не назвали: «Сломалось в ванной» — кто работает в ванной.
        return (rules.first { $0.fits(thing) } ?? rules.first { $0.fits(text) })?.trouble
    }
}
