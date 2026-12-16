import Foundation

// MARK: - Надписи на листах на языке стандарта (не интерфейса): ru — ключи, en/es/zh — переводы
// Только Foundation — проверяется тестами на Linux: у каждого ключа, который пишут листы, есть перевод.

extension DrawingStandard {
    /// Надпись листа на языке стандарта; нет перевода — русский ключ (тест ловит такие случаи).
    /// Своя таблица надписей листов, затем каталог строк приложения (надписи модели «Инженерных сетей»).
    func t(_ ru: String) -> String {
        guard language != .ru else { return ru }
        if let row = DrawingWords.table[ru] {
            switch language {
            case .en: return row.0
            case .es: return row.1
            case .zh: return row.2
            case .ru: return ru
            }
        }
        return DrawingCatalog.shared.translate(ru, language) ?? ru
    }

    /// Название группы щита на языке листа: «Кухня — розетки 2 · этаж 1» из частей модели.
    func circuitTitle(_ g: DrawingCircuit) -> String {
        guard language != .ru, !g.label.isEmpty else { return g.title }
        var base = g.place.map { t($0) + " — " + t(g.label) } ?? t(g.label)
        if let part = g.part { base += " \(part)" }
        return g.floor.map { base + " · " + t("этаж") + " \($0)" } ?? base
    }

    /// Марка окна: РФ «ОК‑1», ISO/США «W1», КНР «C1» (窗).
    func windowMark(_ n: Int) -> String {
        switch kind { case .spds: return "ОК‑\(n)"; case .gb: return "C\(n)"; default: return "W\(n)" }
    }
    /// Марка двери: РФ — номер в кружке; ISO/США «D1»; КНР «M1» (门).
    func doorMark(_ n: Int) -> String {
        switch kind { case .spds: return "\(n)"; case .gb: return "M\(n)"; default: return "D\(n)" }
    }
    /// Наименование заполнения проёма по его спецификации (профиль, стекло, вид двери) — на языке листа.
    func openingTitle(_ seg: PlanSegment) -> String {
        switch seg.kind {
        case .window:
            guard let w = seg.window else { return t("Окно") }
            if language == .ru { return "Окно, " + w.profile.title.lowercased() + ", " + w.glazing.title.lowercased() }
            let profile = ["pvc": "PVC", "aluminiumWarm": "thermally broken aluminium", "aluminiumCold": "aluminium", "wood": "timber", "woodAluminium": "timber-aluminium", "steel": "steel"][w.profile.rawValue] ?? ""
            let glass = ["single": "single glazing", "double": "double glazing", "doubleEnergy": "low-E double glazing", "triple": "triple glazing"][w.glazing.rawValue] ?? ""
            let en = "Window, " + profile + ", " + glass
            return language == .en ? en : t("Окно") + " (" + profile + ", " + glass + ")"
        case .door:
            guard let d = seg.door else { return t("Дверь") }
            if language == .ru { return d.kind.title + (d.material.title.isEmpty ? "" : ", " + d.material.title.lowercased()) }
            return t("Дверь") + " (" + d.kind.rawValue + ", " + d.material.rawValue + ")"
        default:
            return t("Проём без заполнения")
        }
    }

    /// Названия из проекта (мебель, приборы, материалы): перевод из каталога строк приложения, если он есть;
    /// иначе — как записано в проекте (свои названия человека не переводим и не придумываем).
    func name(_ text: String) -> String {
        guard language != .ru else { return text }
        return DrawingCatalog.shared.translate(text, language) ?? text
    }

    /// Данные инженерии (названия групп, ввод) — пословно на язык листа: «Розетки санузлов 1 эт.» → «Receptacles bathrooms fl. 1».
    func data(_ text: String) -> String {
        guard language != .ru else { return text }
        if let whole = DrawingCatalog.shared.translate(text, language) { return whole }
        let words: [(String, (String, String, String))] = [
            ("Освещение", ("Lighting", "Alumbrado", "照明")), ("Розетки", ("Receptacles", "Enchufes", "插座")),
            ("санузлов", ("bathrooms", "baños", "卫生间")), ("кухни", ("kitchen", "cocina", "厨房")),
            ("Варочная панель", ("Cooktop", "Placa de cocción", "灶台")), ("Духовой шкаф", ("Oven", "Horno", "烤箱")),
            ("Посудомоечная машина", ("Dishwasher", "Lavavajillas", "洗碗机")), ("Стиральная машина", ("Washing machine", "Lavadora", "洗衣机")),
            ("Водонагреватель", ("Water heater", "Termo", "热水器")), ("эт.", ("fl.", "pl.", "层")),
            ("Ввод", ("Service", "Acometida", "进线")), ("3ф 400 В", ("3-ph 400 V", "trifásica 400 V", "三相 400V")),
            ("1ф 230 В", ("1-ph 230 V", "monofásica 230 V", "单相 230V")), ("Рр", ("P", "P", "P")), ("кВт", ("kW", "kW", "kW")),
            ("УЗО", ("RCD", "Dif.", "漏保")), ("мА", ("mA", "mA", "mA")), ("АВДТ", ("RCBO", "Magnetotérmico dif.", "漏电断路器")),
            ("вводной", ("main", "general", "总开关")), ("реле напряжения", ("voltage relay", "relé de tensión", "电压保护器")),
            ("Р =", ("P =", "P =", "P =")), ("120/240 В", ("120/240 V", "120/240 V", "120/240V")), (" тип ", (" type ", " tipo ", " 型")), ("секций", ("sections", "elementos", "片")),
            ("м³/ч", ("m³/h", "m³/h", "m³/h")), ("мм²", ("mm²", "mm²", "mm²")), (" Ом)", (" Ω)", " Ω)", " Ω)")),
            ("КСПВ", ("Signal cable", "Cable de señal", "信号电缆")), (" Вт", (" W", " W", " W"))]
        var r = text
        for (ru, tr) in words {
            let v = language == .en ? tr.0 : language == .es ? tr.1 : tr.2
            r = r.replacingOccurrences(of: ru, with: v)
        }
        // Амперы: «40 А» (кириллица) → «40 A».
        var chars = Array(r)
        for i in chars.indices where chars[i] == "А" && i >= 2 && chars[i - 1] == " " && chars[i - 2].isNumber && (i + 1 == chars.count || !chars[i + 1].isLetter) { chars[i] = "A" }
        r = String(chars)
        return language == .es ? r : DrawingStandard.decimalPoint(r)
    }

    /// Обозначение трубопровода на языке стандарта: РФ — ГОСТ 21.205 (В1, Т3, К1, Т1, Т2); США — CW, HW, SAN, HHWS/HHWR;
    /// ISO — CW, HW, WW, HS/HR; КНР — GB/T 50106 и 50114 (J, RJ, W, RG/RH).
    func pipeCode(_ s: DrawingSystem) -> String {
        switch kind {
        case .spds: return s.code
        case .us:
            return [.coldWater: "CW", .hotWater: "HW", .hotWaterReturn: "HWR", .sewer: "SAN", .heating: "HHWS", .heatingReturn: "HHWR",
                    .heatingFloor: "RF"][s] ?? ""
        case .iso:
            return [.coldWater: "CW", .hotWater: "HW", .hotWaterReturn: "HWC", .sewer: "WW", .heating: "HS", .heatingReturn: "HR",
                    .heatingFloor: "UFH"][s] ?? ""
        case .gb:
            return [.coldWater: "J", .hotWater: "RJ", .hotWaterReturn: "RH", .sewer: "W", .heating: "RG", .heatingReturn: "RH",
                    .heatingFloor: "DR"][s] ?? ""
        }
    }

    /// Стояк: РФ — «Ст К1‑1» (как в модели), КНР — «WL‑1», США и ISO — «SAN R‑1».
    func riserTag(_ label: String, system: DrawingSystem?) -> String {
        let n = String(label.reversed().prefix { $0.isNumber }.reversed())
        let number = n.isEmpty ? "1" : n
        let code = system.map(pipeCode) ?? ""
        switch kind {
        case .spds: return label.isEmpty ? "Ст" : label
        case .gb: return code + "L‑" + number
        default: return (code.isEmpty ? "" : code + " ") + "R‑" + number
        }
    }

    /// Щит: РФ — ЩК (квартирный), ЩС (слаботочный); США — LP, TC; ISO — DB, LV; КНР — AL, RD.
    func panelTag(low: Bool) -> String {
        switch kind {
        case .spds: return low ? "ЩС" : "ЩК"
        case .us: return low ? "TC" : "LP"
        case .iso: return low ? "LV" : "DB"
        case .gb: return low ? "RD" : "AL"
        }
    }

    /// Кабель или труба модели на языке листа: «мм²» → «mm²», десятичная точка (кроме испанского), «Воздуховод» → «Duct».
    func cable(_ size: String) -> String {
        guard language != .ru else { return size }
        var r = size.replacingOccurrences(of: "мм²", with: "mm²")
        for word in ["Воздуховод", "Труба стальная"] where r.hasPrefix(word) { r = t(word) + r.dropFirst(word.count) }
        // Марки и единицы из модели («КСПВ 4×0,5», «RG‑6 (75 Ом)») — тем же переводом, что данные в таблицах.
        let cyrillic = r.unicodeScalars.contains { (0x400...0x4FF).contains($0.value) }
        if cyrillic { r = data(r) }
        return language == .es ? r : DrawingStandard.decimalPoint(r)
    }

    /// «1,2» → «1.2» между цифрами.
    static func decimalPoint(_ s: String) -> String {
        var chars = Array(s)
        for i in chars.indices where chars[i] == "," && i > 0 && i + 1 < chars.count && chars[i - 1].isNumber && chars[i + 1].isNumber { chars[i] = "." }
        return String(chars)
    }

    func openingMark(_ n: Int) -> String {
        switch kind { case .spds: return "ПР‑\(n)"; case .gb: return "DK\(n)"; default: return "O\(n)" }
    }
}

enum DrawingWords {
    static let table: [String: (String, String, String)] = [
        "Тип, марка, обозначение документа, опросного листа": ("Type, model, document", "Tipo, modelo, documento", "型号、规格、标准"),
        "Код продукции": ("Product code", "Código", "产品代码"),
        "Цвет": ("Color", "Color", "颜色"),
        "Высота здания от планировочной отметки земли до конька": ("Building height, grade to ridge", "Altura del edificio, de la rasante a la cumbrera", "建筑高度（室外地坪至屋脊）"),
        "Высота этажа / помещений (в чистоте)": ("Floor height / clear room height", "Altura de planta / altura libre", "层高／净高"),
        "Цоколь": ("Plinth", "Zócalo", "勒脚"),
        "Водосточная система": ("Gutters and downspouts", "Canalones y bajantes", "排水系统"),
        "Окна": ("Windows", "Ventanas", "窗"),
        "Двери наружные": ("Exterior doors", "Puertas exteriores", "外门"),
        "По спецификации элементов заполнения проёмов": ("See door and window schedule", "Según la tabla de puertas y ventanas", "见门窗表"),
        "Поставщик": ("Supplier", "Proveedor", "供应商"),
        "Ед. измерения": ("Unit", "Ud.", "单位"),
        "Масса 1 ед., кг": ("Unit mass, kg", "Masa ud., kg", "单重, kg"),
        "Однолинейная схема щита": ("Panel single-line diagram", "Esquema unifilar del cuadro", "配电箱系统图"),
        "План слаботочных сетей": ("Low-voltage systems plan", "Plano de instalaciones de baja tensión", "弱电平面图"),
        "Нормы и проверка схемы": ("Codes and design check", "Normas y comprobación del diseño", "规范与校核"),
        "Документ, пункт": ("Document, clause", "Documento, apartado", "规范、条款"),
        "Требование": ("Requirement", "Requisito", "要求"),
        "Нормы, по которым построена схема": ("Codes the design is based on", "Normas en las que se basa el diseño", "设计依据规范"),
        "норма": ("code requirement", "norma", "规范"),
        "рекомендация": ("recommendation", "recomendación", "建议"),
        "Принято условно — уточнить по месту": ("Assumptions — verify on site", "Supuestos — verificar in situ", "假定条件——现场核实"),
        "Допущение": ("Assumption", "Supuesto", "假定"),
        "Замечания проверки по нормам": ("Code check findings", "Observaciones de la comprobación normativa", "规范校核意见"),
        "Замечание": ("Finding", "Observación", "意见"),
        "Замечаний нет": ("No findings", "Sin observaciones", "无意见"),
        "Схема построена по нормам": ("Design based on", "Diseño según", "设计依据"),
        "Трассы и точки подключения уточнить по месту.": ("Verify routes and connection points on site.", "Verificar recorridos y puntos de conexión in situ.", "管线走向及接口位置现场核实。"),
        "Электромонтаж выполняет специалист с допуском; защита групп — по однолинейной схеме щита.": ("Electrical work by a licensed electrician; circuit protection per the panel single-line diagram.", "Instalación eléctrica por un instalador autorizado; protección de circuitos según el esquema unifilar.", "电气安装由持证电工施工；回路保护见配电箱系统图。"),
        "Знаком * отмечены места, принятые условно, — уточнить по месту.": ("* — location assumed, verify on site.", "* — ubicación supuesta, verificar in situ.", "* —— 位置为假定，现场核实。"),
        "Нормы, допущения и замечания проверки — на листе «Нормы и проверка схемы».": ("Codes, assumptions and check findings: see sheet “Codes and design check”.", "Normas, supuestos y observaciones: ver la hoja «Normas y comprobación del diseño».", "规范、假定及校核意见见“规范与校核”图。"),
        "водопровод хозяйственно‑питьевой": ("domestic cold water", "agua fría de consumo", "生活给水"),
        "горячее водоснабжение": ("domestic hot water", "agua caliente sanitaria", "生活热水"),
        "циркуляция горячей воды": ("hot water circulation", "retorno de ACS", "热水回水"),
        "канализация бытовая": ("sanitary drainage", "saneamiento", "生活污水"),
        "отопление — подающий трубопровод": ("heating supply", "impulsión de calefacción", "采暖供水"),
        "отопление — обратный трубопровод": ("heating return", "retorno de calefacción", "采暖回水"),
        "тёплый пол водяной": ("underfloor heating", "suelo radiante", "地暖"),
        "Линия слаботочной сети": ("Low-voltage cable", "Cable de baja tensión", "弱电线路"),
        "Воздуховод": ("Duct", "Conducto", "风管"),
        "Труба стальная": ("Steel pipe", "Tubo de acero", "钢管"),
        "Iр, А": ("Ic, A", "Ic, A", "计算电流, A"),
        "Фаза": ("Phase", "Fase", "相"),
        "мест": ("spaces", "espacios", "位"),
        "модулей": ("modules", "módulos", "模数"),
        "занято": ("used", "ocupados", "已用"),
        "продолжение": ("continued", "continuación", "续"),
        "мА": ("mA", "mA", "mA"),
        "кВт": ("kW", "kW", "kW"),
        "этаж": ("floor", "planta", "层"),
        "Длина кабеля — по трассам плана с запасом 15 %.": ("Cable lengths from plan routes plus 15 %.", "Longitud de cable según los recorridos del plano con un 15 % de margen.", "电缆长度按平面走向计算并加15%余量。"),
        "Розетка двойная с заземляющим контактом": ("Duplex grounded receptacle", "Enchufe doble con toma de tierra", "带接地双联插座"),
        "Розетка влагозащищённая IP44": ("Weatherproof receptacle IP44", "Enchufe estanco IP44", "防溅插座 IP44"),
        "Светильник настенный": ("Wall light", "Aplique", "壁灯"),
        "Выпуск канализации": ("Drain outlet", "Desagüe", "排水口"),
        "Кран шаровой": ("Ball valve", "Llave de bola", "球阀"),
        "Окно": ("Window", "Ventana", "窗"),
        "Дверь": ("Door", "Puerta", "门"),
        "Проём без заполнения": ("Opening without frame", "Hueco sin carpintería", "门洞"),
        "вверх": ("UP", "sube", "上"),
        "вниз": ("DN", "baja", "下"),
        "гр.": ("cct ", "cto. ", "回路"),
        "Ст": ("Riser", "Bajante", "立管"),
        "Ввод": ("Service", "Acometida", "进线"),
        "Щит квартирный": ("Panelboard", "Cuadro general", "配电箱"),
        "Обозначение": ("Designation", "Designación", "编号"),
        "Аппарат защиты": ("Protective device", "Protección", "保护电器"),
        "Кабель, марка, сечение": ("Cable, type, size", "Cable, tipo, sección", "电缆型号规格"),
        "Длина, м": ("Length, m", "Longitud, m", "长度 m"),
        "Руст, кВт": ("Load, kW", "Potencia, kW", "安装功率 kW"),
        "Наименование": ("Description", "Denominación", "名称"),
        "Поз.": ("Item", "Pos.", "序号"),
        "Наименование и техническая характеристика": ("Description and specification", "Denominación y características", "名称及规格"),
        "Тип, марка, обозначение документа": ("Type, model, standard", "Tipo, modelo, norma", "型号 标准"),
        "Ед. изм.": ("Unit", "Ud.", "单位"),
        "Кол.": ("Qty", "Cant.", "数量"),
        "Примечание": ("Notes", "Observaciones", "备注"),
        "Розетка штепсельная с заземляющим контактом 16 А, скрытой установки": ("Receptacle, grounded, 16 A, flush", "Base de enchufe con toma de tierra 16 A, empotrada", "带接地插座 16A 暗装"),
        "Розетка штепсельная двойная с заземляющим контактом 16 А": ("Duplex receptacle, grounded, 16 A", "Base de enchufe doble con toma de tierra 16 A", "双联带接地插座 16A"),
        "Розетка с заземляющим контактом и крышкой 16 А": ("Weatherproof receptacle with cover, 16 A", "Base de enchufe estanca con tapa 16 A", "防溅插座 16A"),
        "Вывод кабеля для стационарного электроприёмника": ("Cable outlet for fixed appliance", "Salida de cable para aparato fijo", "固定电器出线口"),
        "Выключатель одноклавишный 10 А, скрытой установки": ("Single-pole switch 10 A, flush", "Interruptor sencillo 10 A, empotrado", "单联开关 10A 暗装"),
        "Выключатель двухклавишный 10 А, скрытой установки": ("Two-gang switch 10 A, flush", "Interruptor doble 10 A, empotrado", "双联开关 10A 暗装"),
        "Светильник потолочный (по дизайн‑проекту)": ("Ceiling luminaire (per interior design)", "Luminaria de techo (según proyecto)", "吸顶灯（按设计）"),
        "Светильник точечный встраиваемый (по дизайн‑проекту)": ("Recessed downlight (per interior design)", "Downlight empotrado (según proyecto)", "嵌入式筒灯（按设计）"),
        "Светильник настенный (бра)": ("Wall luminaire (sconce)", "Aplique de pared", "壁灯"),
        "Коробка распаечная для скрытой проводки": ("Junction box, flush", "Caja de derivación empotrada", "暗装接线盒"),
        "Щит квартирный распределительный ЩРВ": ("Distribution panelboard", "Cuadro de distribución", "户内配电箱"),
        "шт.": ("pcs", "ud.", "个"),
        "м": ("m", "m", "m"),
        "компл.": ("set", "jgo.", "套"),
        "Кабель": ("Cable", "Cable", "电缆"),
        "с запасом 10 %": ("incl. 10 % reserve", "incl. 10 % reserva", "含10%余量"),
        "Автоматический выключатель дифференциального тока (АВДТ)": ("RCBO", "Interruptor magnetotérmico diferencial", "带漏电保护断路器"),
        "Автоматический выключатель": ("Circuit breaker", "Interruptor magnetotérmico", "断路器"),
        "Труба канализационная полипропиленовая": ("PP drain pipe", "Tubo de saneamiento PP", "PP排水管"),
        "Трубопровод": ("Pipe", "Tubería", "管道"),
        "PP‑R PN20 / PEX — по выбору": ("PP-R PN20 / PEX", "PP-R PN20 / PEX", "PP-R PN20 / PEX"),
        "Унитаз": ("Water closet", "Inodoro", "坐便器"),
        "Умывальник": ("Lavatory", "Lavabo", "洗脸盆"),
        "Ванна": ("Bathtub", "Bañera", "浴缸"),
        "Душевой поддон / трап": ("Shower tray / floor drain", "Plato de ducha / sumidero", "淋浴/地漏"),
        "Мойка кухонная": ("Kitchen sink", "Fregadero", "洗涤盆"),
        "Стиральная машина (подключение)": ("Washing machine connection", "Toma de lavadora", "洗衣机接口"),
        "Кран шаровой на подводке к прибору": ("Ball valve at fixture supply", "Llave de corte en la toma", "器具进水球阀"),
        "Полный комплект": ("Full set", "Juego completo", "全套图纸"),
        "Общие данные": ("General information", "Datos generales", "设计说明"),
        "помещения": ("of the room", "de la estancia", "房间"),
        "квартиры": ("of the apartment", "de la vivienda", "住宅"),
        "этажа": ("floor", "planta", "层"),
        "План": ("Floor plan", "Planta", "平面图"),
        "Обмерный план": ("Survey plan", "Planta de levantamiento", "测绘平面图"),
        "План полов": ("Floor finish plan", "Planta de pavimentos", "地面铺装图"),
        "План потолков": ("Reflected ceiling plan", "Planta de techos", "天花平面图"),
        "План расстановки мебели": ("Furniture plan", "Planta de mobiliario", "家具布置图"),
        "План монтажа перегородок": ("New work plan", "Planta de obra nueva", "新建隔墙平面图"),
        "Разрез": ("Section", "Sección", "剖面"),
        "План кровли": ("Roof plan", "Planta de cubierta", "屋顶平面图"),
        "Раскладка плитки на полу": ("Floor tile layout", "Despiece de baldosas", "地砖排版图"),
        "Развёртки стен": ("Interior elevations", "Alzados interiores", "立面展开图"),
        "Фасад": ("Elevation", "Alzado", "立面图"),
        "Фасад южный": ("South elevation", "Alzado sur", "南立面图"),
        "Фасад северный": ("North elevation", "Alzado norte", "北立面图"),
        "Фасад восточный": ("East elevation", "Alzado este", "东立面图"),
        "Фасад западный": ("West elevation", "Alzado oeste", "西立面图"),
        "конёк": ("ridge", "cumbrera", "屋脊"),
        "карниз": ("eave", "alero", "檐口"),
        "Стена": ("Wall", "Pared", "墙"),
        "Номер помещения": ("Room No.", "N.º de estancia", "房间编号"),
        "Площадь, м²": ("Area, m²", "Superficie, m²", "面积 ㎡"),
        "Кат.": ("Cat.", "Cat.", "类别"),
        "Итого": ("Total", "Total", "合计"),
        "Экспликация помещений": ("Room schedule", "Cuadro de superficies", "房间面积表"),
        "Условные обозначения": ("Legend", "Leyenda", "图例"),
        "Существующие стены и перегородки": ("Existing walls and partitions", "Muros y tabiques existentes", "原有墙体"),
        "Возводимые перегородки": ("New partitions", "Tabiques nuevos", "新建隔墙"),
        "Размер, мм": ("Size, mm", "Medidas, mm", "尺寸 mm"),
        "Пом.": ("Room", "Est.", "房间"),
        "Спецификация мебели и оборудования": ("Furniture and equipment schedule", "Relación de mobiliario y equipos", "家具设备表"),
        "Покрытие по дизайн‑проекту": ("Finish per interior design", "Acabado según proyecto", "按设计"),
        "Тип пола": ("Floor type", "Tipo", "地面类型"),
        "Данные элементов пола": ("Floor build-up", "Composición del pavimento", "地面构造"),
        "Экспликация полов": ("Floor finish schedule", "Cuadro de pavimentos", "地面做法表"),
        "Знак": ("Symbol", "Símbolo", "图例"),
        "Светильник потолочный": ("Ceiling luminaire", "Luminaria de techo", "吸顶灯"),
        "Светильник точечный встраиваемый": ("Recessed downlight", "Downlight empotrado", "嵌入式筒灯"),
        "Ведомость светильников": ("Luminaire schedule", "Relación de luminarias", "灯具表"),
        "Отметки — низ потолка от уровня чистого пола 1 этажа.": ("Levels are ceiling heights above ground-floor finished floor.", "Cotas: altura del techo sobre el suelo acabado de planta baja.", "标高为天花底标高（相对一层地面）。"),
        "Привязки светильников уточнить по дизайн‑проекту и раскладке потолка.": ("Coordinate luminaire positions with interior design.", "Replantear luminarias según el proyecto de interiorismo.", "灯具定位按室内设计复核。"),
        "Примечания": ("Notes", "Notas", "附注"),
        "начало раскладки": ("start of layout", "inicio del despiece", "排版起点"),
        "Показатель": ("Item", "Concepto", "项目"),
        "Значение": ("Value", "Valor", "数值"),
        "Плитка": ("Tile", "Baldosa", "瓷砖"),
        "Шов, мм": ("Joint, mm", "Junta, mm", "缝宽 mm"),
        "Целых плиток": ("Whole tiles", "Piezas enteras", "整砖"),
        "Подрезанных": ("Cut tiles", "Piezas cortadas", "切割砖"),
        "Самая узкая подрезка, мм": ("Narrowest cut, mm", "Corte mínimo, mm", "最窄切割 mm"),
        "Купить с запасом 10 %": ("To order incl. 10 %", "A pedir con 10 %", "含10%采购"),
        "Расход плитки": ("Tile quantities", "Medición de baldosas", "瓷砖用量"),
        "Элемент фасада": ("Element", "Elemento", "部位"),
        "Материал отделки": ("Finish", "Acabado", "饰面材料"),
        "Стены наружные": ("External walls", "Fachadas", "外墙"),
        "Кровля": ("Roof", "Cubierta", "屋面"),
        "Ведомость отделки фасадов": ("Exterior finish schedule", "Cuadro de acabados de fachada", "外装修表"),
        "Потолок": ("Ceiling", "Techo", "天花"),
        "Пл., м²": ("m²", "m²", "㎡"),
        "Стены и перегородки": ("Walls and partitions", "Paredes", "墙面"),
        "По дизайн‑проекту": ("Per interior design", "Según proyecto", "按设计"),
        "Ведомость отделки помещений": ("Room finish schedule", "Cuadro de acabados", "室内装修表"),
        "Ведомость заполнения проёмов": ("Door and window schedule", "Carpintería", "门窗表"),
        "Марка, поз.": ("Mark", "Marca", "编号"),
        "Размер проёма, мм": ("Opening size, mm", "Hueco, mm", "洞口尺寸 mm"),
        "низ": ("sill", "alféizar", "窗台"),
        "Спецификация заполнения проёмов": ("Door and window schedule", "Memoria de carpintería", "门窗表"),
        "Лист": ("Sheet", "Hoja", "图号"),
        "Ведомость листов основного комплекта": ("Sheet index", "Índice de planos", "图纸目录"),
        "Ведомость ссылочных и прилагаемых документов": ("Referenced documents", "Documentos de referencia", "引用标准"),
        "Общие указания": ("General notes", "Notas generales", "设计说明"),
        "Наименование показателя": ("Indicator", "Indicador", "指标"),
        "Технико‑экономические показатели": ("Project data", "Datos del proyecto", "技术经济指标"),
        "Обмер выполнен 3D‑сканированием (лидар iPhone); точность ±20–30 мм. Размеры уточнять по месту до начала работ.": ("Survey by 3D scan (iPhone LiDAR), accuracy ±20–30 mm. Verify all dimensions on site before work.", "Levantamiento por escaneo 3D (LiDAR de iPhone), precisión ±20–30 mm. Comprobar medidas en obra.", "采用iPhone激光雷达三维扫描测绘，精度±20–30mm，施工前现场复核尺寸。"),
        "За относительную отметку 0,000 принят уровень чистого пола": ("Datum ±0.000 is the finished floor level", "La cota ±0,000 corresponde al suelo acabado", "±0.000为室内地面标高"),
        "1 этажа": ("of the ground floor", "de planta baja", "（一层）"),
        "Размеры — в миллиметрах, отметки — в метрах.": ("Dimensions in millimetres, levels in metres.", "Cotas en milímetros, niveles en metros.", "尺寸单位为毫米，标高单位为米。"),
        "Размеры — в футах и дюймах, отметки — в футах и дюймах.": ("Dimensions and elevations in feet and inches.", "Cotas en pies y pulgadas.", "尺寸单位为英尺英寸。"),
        "Толщина наружных стен принята по данным сборки дома": ("External wall thickness taken from the house model", "Espesor de fachada según el modelo de la casa", "外墙厚度按房屋模型"),
        "мм": ("mm", "mm", "mm"),
        "Оси условные (по наружным стенам); привязку к осям здания уточнить по проекту дома.": ("Grid lines are notional (along external walls); verify against the building grid.", "Ejes convencionales (por fachadas); comprobar con los ejes del edificio.", "轴线为示意（按外墙），以建筑轴网为准。"),
        "Марки и типы заполнения проёмов — по спецификации заполнения проёмов.": ("Door and window types — see the door and window schedule.", "Tipos de carpintería según la memoria de carpintería.", "门窗编号详见门窗表。"),
        "Перепланировку выполнять после согласования в установленном порядке.": ("Alterations subject to approval by the authority having jurisdiction.", "Las reformas requieren licencia municipal.", "改造须经主管部门批准后施工。"),
        "Схема выполнена как ориентир по нормам РФ; трассы и точки подключения уточнить по месту.": ("Schematic layout to Russian codes as guidance; verify routes and points on site.", "Esquema orientativo; comprobar trazados en obra.", "本图为示意，管线及点位现场复核。"),
        "Высота установки: розеток — 300 мм, выключателей — 900 мм от уровня чистого пола, если не указано иное.": ("Mounting heights unless noted: receptacles 300 mm, switches 900 mm AFF.", "Alturas salvo indicación: enchufes 300 mm, interruptores 900 mm.", "除注明外：插座距地300，开关距地900。"),
        "Электромонтаж выполняет специалист с допуском; групповые линии розеток — через УЗО/АВДТ 30 мА, санузлы — 10 мА.": ("Electrical work by a licensed electrician; receptacle circuits on 30 mA RCD (bathrooms 10 mA).", "Instalación por instalador autorizado; enchufes con diferencial 30 mA (baños 10 mA).", "电气施工由持证人员完成；插座回路设30mA漏电保护（卫生间10mA）。"),
        "Кабели прокладывать скрыто в штробах и гофротрубе, горизонтально — в 150 мм от потолка.": ("Run cables concealed in conduit; horizontal runs 150 mm below ceiling.", "Cableado empotrado bajo tubo; tramos horizontales a 150 mm del techo.", "电缆穿管暗敷，水平敷设距顶150。"),
        "Уклоны канализации — по СП 30.13330: Ø50 — не менее 0,03, Ø110 — не менее 0,02.": ("Drain slopes: Ø50 min 0.03, Ø110 min 0.02.", "Pendientes: Ø50 mín. 0,03; Ø110 mín. 0,02.", "排水坡度：DN50不小于0.03，DN110不小于0.02。"),
        "Стояки и отключающие устройства на ответвлениях от стояков — общее имущество; переносить только по согласованию.": ("Risers and riser shut-off valves are common property; relocate only with approval.", "Las bajantes son elementos comunes; no trasladar sin autorización.", "立管属公共部分，未经批准不得移位。"),
        "Отопительные приборы размещать под окнами; тип и мощность — по теплотехническому расчёту.": ("Locate heaters below windows; size per heat-loss calculation.", "Radiadores bajo ventanas; potencia según cálculo.", "散热器设于窗下，规格按热负荷计算。"),
        "Площадь застройки": ("Building footprint", "Superficie ocupada", "建筑占地面积"),
        "Этажность": ("Storeys", "Plantas", "层数"),
        "эт.": ("", "", "层"),
        "м²": ("m²", "m²", "㎡"),
        "Общая площадь помещений": ("Total floor area", "Superficie útil total", "总使用面积"),
        "Жилая площадь": ("Living area", "Superficie habitable", "居住面积"),
        "Количество помещений": ("Number of rooms", "Número de estancias", "房间数"),
        "Стены (разрез)": ("Walls (cut)", "Muros (sección)", "墙体（剖切）"),
        "Перекрытия (железобетон)": ("Slabs (reinforced concrete)", "Forjados (hormigón armado)", "楼板（钢筋混凝土）"),
        "Ось и её марка": ("Grid line and tag", "Eje y su marca", "轴线及编号"),
        "Марка двери": ("Door tag", "Marca de puerta", "门编号"),
        "Марка окна": ("Window tag", "Marca de ventana", "窗编号"),
        "Номер и площадь помещения": ("Room number and area", "Número y superficie", "房间编号及面积"),
        "Отметка уровня": ("Level mark", "Cota de nivel", "标高"),
        "Розетка с заземляющим контактом": ("Receptacle, grounded", "Enchufe con tierra", "带接地插座"),
        "Розетка двойная": ("Duplex receptacle", "Enchufe doble", "双联插座"),
        "Розетка IP44": ("Weatherproof receptacle", "Enchufe estanco", "防溅插座"),
        "Вывод для стационарного электроприёмника": ("Outlet for fixed appliance", "Salida para aparato fijo", "固定电器出线"),
        "Выключатель одноклавишный": ("Single-pole switch", "Interruptor sencillo", "单联开关"),
        "Выключатель двухклавишный": ("Two-gang switch", "Interruptor doble", "双联开关"),
        "Светильник точечный": ("Downlight", "Downlight", "筒灯"),
        "Щит распределительный": ("Panelboard", "Cuadro", "配电箱"),
        "Коробка распаечная": ("Junction box", "Caja de derivación", "接线盒"),
        "Линия розеточной сети": ("Receptacle circuit", "Circuito de enchufes", "插座回路"),
        "Линия сети освещения": ("Lighting circuit", "Circuito de alumbrado", "照明回路"),
        "В1 — водопровод хозяйственно‑питьевой": ("CW — domestic cold water", "AF — agua fría", "J1 生活给水"),
        "Т3 — горячее водоснабжение": ("HW — domestic hot water", "ACS — agua caliente", "RJ 热水"),
        "К1 — канализация бытовая": ("SAN — sanitary drain", "Saneamiento", "W 污水"),
        "Стояк": ("Riser", "Bajante", "立管"),
        "Вывод под прибор": ("Fixture stub-out", "Toma de aparato", "器具接口"),
        "Радиатор отопления": ("Radiator", "Radiador", "散热器"),
        "Решётка вытяжная": ("Exhaust grille", "Rejilla de extracción", "排风口"),
        "Контур тёплого пола": ("Underfloor heating loop", "Suelo radiante", "地暖盘管"),
        "Однолинейная схема щита ЩК": ("Panelboard single-line diagram", "Esquema unifilar del cuadro", "配电箱系统图"),
        "Спецификация оборудования, изделий и материалов": ("Equipment and materials schedule", "Relación de equipos y materiales", "设备材料表"),
        "План розеточной сети": ("Power plan", "Planta de enchufes", "插座平面图"),
        "План сети освещения": ("Lighting plan", "Planta de alumbrado", "照明平面图"),
        "План сетей водопровода и канализации": ("Plumbing plan", "Planta de fontanería y saneamiento", "给排水平面图"),
        "Схема систем В1, Т3": ("Water supply riser diagram", "Esquema de agua fría y caliente", "给水系统图"),
        "Схема системы К1": ("Drainage riser diagram", "Esquema de saneamiento", "排水系统图"),
        "План отопления и вентиляции": ("HVAC plan", "Planta de climatización", "暖通平面图"),
        "Архитектурные решения": ("Architecture", "Arquitectura", "建筑"),
        "Электрооборудование и электроосвещение": ("Electrical", "Electricidad", "电气"),
        "Водопровод и канализация": ("Plumbing", "Fontanería", "给排水"),
        "Отопление и вентиляция": ("HVAC", "Climatización", "暖通"),
        "Владелец": ("Legal owner", "Propietario", "所有者"),
        "Разработал": ("Created by", "Autor", "设计"),
        "Утвердил": ("Approved by", "Aprobado", "审定"),
        "Вид документа": ("Document type", "Tipo de documento", "文件类型"),
        "Чертёж": ("Drawing", "Plano", "图纸"),
        "Статус": ("Document status", "Estado", "状态"),
        "Название": ("Title", "Título", "图名"),
        "Объект": ("Project", "Proyecto", "项目"),
        "Номер документа": ("Identification number", "Número de documento", "图号"),
        "Дата выпуска": ("Date of issue", "Fecha", "日期"),
        "Яз.": ("Lang.", "Idioma", "语言"),
        "Организация": ("Firm", "Estudio", "设计单位"),
        "Ревизии": ("Revisions", "Revisiones", "修改"),
        "Дата": ("Date", "Fecha", "日期"),
        "Масштаб": ("Scale", "Escala", "比例"),
        "Проверил": ("Checked by", "Revisado", "校对"),
        "Номер проекта": ("Project No.", "N.º de proyecto", "项目编号"),
        "Стадия": ("Phase", "Fase", "阶段"),
        "Название листа": ("Sheet title", "Título del plano", "图名"),
        "Номер листа": ("Sheet number", "Número de plano", "图号")
    ]
}
