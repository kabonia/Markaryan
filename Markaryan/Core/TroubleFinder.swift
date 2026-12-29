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

    /// По порядку: опасное и точное — раньше.
    private static let rules: [(stems: [String], trouble: Trouble)] = [
        (["пахнет газ", "запах газ", "утечка газ", "smell gas", "gas leak", "huele a gas", "煤气"], Trouble(trade: .heating, urgent: true, first: gas)),
        (["искр", "дымит", "пахнет гар", "запах гар", "горелым", "бьёт током", "бьет током", "оплавил", "sparks", "burning smell", "chispa", "冒烟", "漏电"], Trouble(trade: .electrician, urgent: true, first: power)),
        (["батаре", "радиатор", "котёл", "котел", "отоплен", "тёплый пол не", "теплый пол не", "radiator", "boiler", "heating", "caldera", "calefac", "暖气"], Trouble(trade: .heating, urgent: false, first: "Течёт — перекройте краны на трубах к батарее.")),
        (["капает", "течёт", "течет", "протек", "потек", "залил", "прорвал", "подтек", "leak", "dripping", "gotea", "fuga", "漏水", "滴水"], Trouble(trade: .plumber, urgent: true, first: water)),
        (["засор", "не уходит вода", "забил", "унитаз", "смеситель", "кран", "раковин", "душ", "ванн", "бойлер", "водонагрев", "труб", "канализ", "слив", "clog", "toilet", "faucet", "sink", "shower", "pipe", "atasc", "grifo", "inodoro", "堵", "马桶", "水龙头"], Trouble(trade: .plumber, urgent: false, first: "")),
        (["розетк", "выключател", "свет", "лампоч", "люстр", "проводк", "автомат", "щит", "выбивает", "электрич", "socket", "outlet", "light", "breaker", "enchufe", "luz", "插座", "灯"], Trouble(trade: .electrician, urgent: false, first: "")),
        (["крыш", "кровл", "roof", "tejado", "屋顶"], Trouble(trade: .roofer, urgent: false, first: "Поставьте ведро и уберите вещи от воды.")),
        (["окн", "стеклопакет", "дует", "window", "ventana", "窗"], Trouble(trade: .windows, urgent: false, first: "")),
        (["двер", "замок", "замк", "door", "lock", "puerta", "cerradura", "门", "锁"], Trouble(trade: .doors, urgent: false, first: "")),
        (["плитк", "затирк", "tile", "azulejo", "瓷砖"], Trouble(trade: .tiler, urgent: false, first: "")),
        (["ламинат", "паркет", "линолеум", "скрипит пол", "пол вздул", "пол скрип", "laminate", "parquet", "floor", "suelo", "地板"], Trouble(trade: .floorer, urgent: false, first: "")),
        (["обои", "обоев", "покрас", "краск", "потолок пожелт", "пятно на", "wallpaper", "paint", "papel pintado", "pintura", "壁纸", "油漆"], Trouble(trade: .painter, urgent: false, first: "")),
        (["штукатур", "стена осып", "трещин", "plaster", "crack", "grieta", "裂缝"], Trouble(trade: .plasterer, urgent: false, first: "Отметьте края трещины карандашом и дату: будет видно, растёт ли.")),
        (["шкаф", "кухн", "мебел", "петл", "ящик", "furniture", "cabinet", "mueble", "柜"], Trouble(trade: .furniture, urgent: false, first: "")),
        (["гипсокартон", "перегородк", "drywall", "石膏板"], Trouble(trade: .drywall, urgent: false, first: "")),
        (["забор", "фасад", "facade", "fence", "fachada"], Trouble(trade: .facade, urgent: false, first: "")),
    ]

    /// nil — не поняли.
    static func find(_ said: String) -> Trouble? {
        let text = said.lowercased()
        return rules.first { rule in rule.stems.contains { text.contains($0) } }?.trouble
    }
}
