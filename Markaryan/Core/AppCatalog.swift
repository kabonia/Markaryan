import Foundation

// MARK: - Все функции приложения: один список
// Им пользуются «Все функции», поиск и «Дальше»: одна функция — одно имя, одно место и один раздел (вкладка).
// Экранов здесь нет: место (`AppSpot`) превращает в экран каркас (`AppNavigator`), цену — прайс, ролик — `shelf-<clip>`.
// Имена — общие на всё приложение: на плитке то же слово, что в заголовке экрана за ней. Проверка — Tests/Search.

typealias AppSpot = AppPlace

extension AppPlace {
    static let tabHome = AppPlace.tab(.home), tabObjects = AppPlace.tab(.objects), tabMoney = AppPlace.tab(.money), tabWorks = AppPlace.tab(.works)
    var name: String { key }
}

/// Функция в «Всех функциях» и в поиске.
struct AppFunction: Identifiable {
    /// Раздел каталога — вкладка, где функция живёт.
    enum Section: String, CaseIterable, Identifiable {
        case measure, design, money, works, more

        var id: String { rawValue }
        /// Русский ключ.
        var title: String {
            switch self {
            case .measure: return "Измерить"
            case .design: return "Дизайн"
            case .money: return "Деньги"
            case .works: return "Мастера"
            case .more: return "Ещё"
            }
        }
    }

    let spot: AppSpot
    let section: Section
    /// Русские ключи: имя и что даёт — одной короткой фразой.
    let title: String
    let note: String
    /// Ролик `shelf-<clip>`; nil — ролика нет.
    var clip: String? = nil
    /// Функция в витрине: пример «посмотреть вживую».
    var showcase: String? = nil
    /// Чья цена на метке: id витрины (`FeatureCatalog.price(of:)`), «planPhoto» (`MaketPrice`) или «atLaunch» — зависит от
    /// задачи, на метке «цена — перед запуском». nil — бесплатно: платное внутри бесплатного (замечания по фото в «Приёмке»)
    /// пишет цену на своей кнопке.
    var price: String? = nil
    /// Работает только на iPhone Pro: на обычном на полку не ставим, в списках — последней, с меткой «нужен iPhone Pro».
    var needsPro = false
    /// false — в «Всех функциях» не показываем (вкладки, настройки): находит только поиск.
    var listed = true
    /// Как это называют люди: фразы через запятую.
    let ru: String
    let en: String
    let es: String
    let zh: String

    var id: String { spot.name }
}

/// «Смотреть все ролики»: где стоим и что дальше. Экран только показывает; ушли по «Попробовать» и вернулись — тот же ролик.
struct ClipReel {
    let items: [AppFunction]
    private(set) var index: Int
    private(set) var isPaused = false
    /// Включено «Уменьшение движения» или выключено автовоспроизведение: сами не листаем, ждём «Дальше».
    var byHand: Bool

    /// `start` — с какой функции начать: id примера (`AppFunction.showcase`).
    init(pro: Bool, byHand: Bool = false, start: String? = nil) {
        let list = AppCatalog.reel(pro: pro)
        items = list
        index = start.flatMap { id in list.firstIndex { $0.showcase == id } } ?? 0
        self.byHand = byHand
    }

    var current: AppFunction { items[index] }
    /// На последнем вместо «Дальше» — «Сначала».
    var isLast: Bool { index == items.count - 1 }
    /// «3 из 34».
    var counter: String { String(format: "%lld из %lld".tr, index + 1, items.count) }

    /// Ролик доиграл: следующий сам. На паузе, на последнем и по кнопке — стоим.
    mutating func ended() { if !byHand, !isPaused, !isLast { index += 1 } }
    /// Касание ролика.
    mutating func pause() { isPaused.toggle() }
    mutating func next() { index = isLast ? 0 : index + 1; isPaused = false }
    mutating func back() { index = max(0, index - 1); isPaused = false }
}

enum AppCatalog {
    /// Функции раздела — для «Всех функций». `pro` — этот iPhone с датчиком (`RoomScanView.lidarAvailable`): на обычном то, что
    /// на нём не работает, стоит в конце.
    static func items(_ section: AppFunction.Section, pro: Bool) -> [AppFunction] {
        let list = all.filter { $0.section == section && $0.listed }
        return pro ? list : list.filter { !$0.needsPro } + list.filter(\.needsPro)
    }

    static func function(_ spot: AppSpot) -> AppFunction? { bySpot[spot] }

    private static let bySpot: [AppSpot: AppFunction] = Dictionary(all.map { ($0.spot, $0) }, uniquingKeysWith: { a, _ in a })

    /// «Смотреть все ролики»: все примеры подряд, каждый один раз; чего этот iPhone не умеет — последним. Идут — `ClipReel`.
    static func reel(pro: Bool) -> [AppFunction] {
        let list = all.filter { $0.showcase != nil }
        return pro ? list : list.filter { !$0.needsPro } + list.filter(\.needsPro)
    }

    // MARK: Полки: ровно по четыре функции, имя и ролик — из каталога

    /// Инструменты «Поиска» — две полки: каждая сразу открывает камеру или счёт. «Площадь» — режим «Рулетки», её находит поиск.
    static let tools: [AppSpot] = [.ruler, .scanRoom, .barcode, .scanReceipt, .bubbleLevel, .level, .pile, .countPhoto]

    /// Полка «Калькуляторы» там же; четвёртая плитка — «Все калькуляторы» (`.calculators`).
    static let calculatorShelf: [(kind: CalculationKind, title: String, clip: String)] =
        [(.tiles, "Плитка", "tiles"), (.paint, "Краска", "roller"), (.concreteMix, "Бетон", "concrete")]

    /// Порядок — как на вкладках: сначала частое.
    static let all: [AppFunction] = measure + design + money + works + more

    // MARK: Измерить

    private static let measure: [AppFunction] = [
        AppFunction(spot: .addRoom, section: .measure, title: "Добавить комнату", note: "камерой, по фото плана, размерами или рисунком",
                    clip: "blank", listed: false,
                    ru: "новая комната, ещё комната, добавить, начать, с чего начать, снять комнату",
                    en: "new room, add, start, get started", es: "nueva habitación, añadir, empezar", zh: "新房间, 添加, 开始"),
        AppFunction(spot: .scanRoom, section: .measure, title: "Скан комнаты", note: "план, размеры и 3D за 2 минуты", clip: "scan", showcase: "scan",
                    ru: "сканировать, отсканировать, скан, снять комнату, снять камерой, обмер, замер, обмерить квартиру, измерить комнату, план комнаты, лидар, датчик",
                    en: "scan, scan a room, lidar, measure a room, measure my flat, floor plan, survey",
                    es: "escanear, escanear habitación, lidar, medir habitación, medir el piso, plano",
                    zh: "扫描, 扫描房间, 测量房间, 量房, 平面图"),
        AppFunction(spot: .planPhoto, section: .measure, title: "План по фото", note: "бумажный план станет комнатами", clip: "planfoto", price: "planPhoto",
                    ru: "фото плана, план с фото, план бти, бти, план квартиры, сфотографировать план, загрузить план, план из pdf, распознать план, поэтажный план",
                    en: "photo of a plan, upload a floor plan, plan from pdf, blueprint photo",
                    es: "foto del plano, subir plano, plano desde pdf",
                    zh: "平面图照片, 上传平面图, 户型图"),
        AppFunction(spot: .roomBySize, section: .measure, title: "По размерам", note: "впишите длину, ширину и высоту", clip: "photomeasure",
                    ru: "ввести размеры, размеры вручную, вручную, комната по размерам, длина ширина высота, вписать размеры, без камеры, без лидара",
                    en: "enter dimensions, enter sizes, by hand, manual, length width height, without lidar",
                    es: "introducir medidas, a mano, manual, largo ancho alto, sin lidar",
                    zh: "输入尺寸, 手动, 长宽高"),
        AppFunction(spot: .drawRoom, section: .measure, title: "Нарисовать комнату", note: "пальцем, любой формы", clip: "draw",
                    ru: "нарисовать, нарисовать план, рисовать, начертить, начертить план, план пальцем, эскиз, планировка, план квартиры",
                    en: "draw, draw a plan, sketch, layout", es: "dibujar, dibujar plano, boceto, distribución", zh: "画图, 画平面图, 草图, 布局"),
        AppFunction(spot: .outlineFloor, section: .measure, title: "Обвести пол камерой", note: "план комнаты на любом iPhone", clip: "scan",
                    ru: "обвести пол, контур пола, обойти углы, обычный iphone, без лидара, без датчика, нет iphone pro",
                    en: "outline the floor, trace the floor, any iphone, without lidar, no iphone pro",
                    es: "contornear el suelo, trazar el suelo, cualquier iphone, sin lidar",
                    zh: "描出地面, 任何 iphone, 没有激光雷达"),
        AppFunction(spot: .roomByPhotos, section: .measure, title: "Размеры по фото", note: "примерный план по снимкам комнаты", clip: "photo",
                    showcase: "photoRoom", price: "photoRoom",
                    ru: "комната по фото, по фото комнаты, обмер по фото, измерить по фото, без датчика",
                    en: "dimensions from photos, measure from photos, room from photos", es: "medidas por fotos, medir con fotos", zh: "照片测量, 按照片量尺寸"),
        AppFunction(spot: .readyRoom, section: .measure, title: "Готовая комната", note: "типовая, уже с мебелью", clip: "template",
                    ru: "готовые комнаты, шаблон, шаблоны, типовая планировка, типовая комната, кухня, спальня, гостиная, ванная, детская, санузел",
                    en: "ready room, template, typical layout, kitchen, bedroom, living room, bathroom",
                    es: "habitación lista, plantilla, cocina, dormitorio, salón, baño", zh: "现成房间, 模板, 厨房, 卧室, 客厅, 卫生间"),
        AppFunction(spot: .importRoom, section: .measure, title: "Из файла", note: "план в PDF, картинка или копия объекта", clip: "box", price: "planPhoto",
                    ru: "загрузить файл, открыть файл, импорт, pdf, восстановить копию, восстановить объект",
                    en: "from a file, import, open file, pdf, restore backup", es: "desde archivo, importar, pdf, restaurar copia", zh: "从文件导入, 导入, 恢复备份"),
        AppFunction(spot: .houseOutside, section: .measure, title: "Дом снаружи", note: "макет с размерами стен и крыши", clip: "housescan",
                    showcase: "house", price: "house", needsPro: true,
                    ru: "макет дома, скан дома, обойти дом, дом в 3d, 3d модель дома, крыша, площадь крыши, площадь фасада, дача, коттедж",
                    en: "house exterior, scan a house, walk around the house, house in 3d, roof area, cottage",
                    es: "casa por fuera, escanear casa, casa en 3d, superficie del tejado", zh: "房屋外观, 扫描房屋, 房屋三维, 屋顶面积"),
        AppFunction(spot: .houseFromRooms, section: .measure, title: "Дом из комнат", note: "комнаты и этажи — в один дом", clip: "house",
                    showcase: "houseRooms",
                    ru: "собрать дом, собрать комнаты, объединить комнаты, два этажа, второй этаж, этажи",
                    en: "assemble house, join rooms, two floors, second floor", es: "montar la casa, unir habitaciones, dos plantas", zh: "拼合房间, 两层, 二楼"),
        AppFunction(spot: .ruler, section: .measure, title: "Рулетка", note: "длина и высота камерой, без рулетки", clip: "ruler", showcase: "ar",
                    ru: "измерить, замерить, померить, измерить длину, измерить стену, длина стены, высота потолка, расстояние, линейка, ar рулетка, метр",
                    en: "measure, measure length, ceiling height, distance, ar ruler, ruler", es: "medir, medir longitud, distancia, regla", zh: "测量, 测长度, 距离, 尺子"),
        AppFunction(spot: .area, section: .measure, title: "Площадь", note: "сколько квадратов: обвести пол", clip: "calc",
                    ru: "площадь комнаты, площадь пола, площадь стены, квадратура, квадратные метры, сколько квадратов, измерить площадь",
                    en: "room area, floor area, wall area, square metres, square feet", es: "superficie, metros cuadrados, área del suelo", zh: "房间面积, 平方米"),
        AppFunction(spot: .bubbleLevel, section: .measure, title: "Уровень", note: "приложите телефон: ровно или нет", clip: "shield",
                    ru: "пузырьковый уровень, строительный уровень, лазерный уровень, нивелир, горизонт, отвес, наклон, уклон, угол, градусы, повесить ровно, ровно ли висит, криво",
                    en: "spirit level, bubble level, plumb, tilt, slope, angle, degrees, hang straight", es: "nivel de burbuja, plomada, inclinación, pendiente, ángulo, grados", zh: "水平尺, 气泡水平仪, 垂直, 倾斜, 坡度, 角度"),
        AppFunction(spot: .pile, section: .measure, title: "Сколько кубов в куче", note: "песок, щебень, грунт: кубы, тонны, машины", clip: "pile",
                    ru: "куча, кубы, кубометры, сколько кубов, сколько кубов в куче, объём кучи, объем кучи, куча песка, куча щебня, гора песка, гора материала, сколько песка, сколько щебня, "
                        + "привезли песок, недовоз, кузов, самосвал, камаз, вывоз грунта, вывоз мусора, сколько машин, яма, котлован, сыпучие, чернозём, проверить накладную на песок, не довезли песок, накладная на щебень",
                    en: "pile, pile volume, cubic metres, cubic yards, sand pile, gravel pile, heap, truckload, haul away, pit volume, excavation, check the delivery note for sand, short delivery",
                    es: "montón, volumen del montón, metros cúbicos, arena, grava, camión, excavación, entregaron de menos, albarán de arena", zh: "料堆, 沙堆体积, 立方米, 沙子, 碎石, 卡车, 土坑, 沙子送少了, 核对送货单"),
        AppFunction(spot: .item3D, section: .measure, title: "Предмет в 3D", note: "снять мебель, деталь или двор и измерить", clip: "photo3d", showcase: "photoScan",
                    needsPro: true,
                    ru: "3d копия, 3d копия предмета, скан предмета, скан участка, отсканировать мебель, 3d модель предмета, скан модели, отсканировать предмет, скан кучи, двор",
                    en: "3d copy of an object, scan an object, 3d copy, scan a model, yard", es: "objeto en 3d, escanear objeto, copia 3d", zh: "物体三维, 扫描物体"),
        AppFunction(spot: .houseYard, section: .measure, title: "Дом и участок", note: "участок в 3D, фасад, дом снаружи", clip: "facadesite",
                    ru: "дача, загородный дом, частный дом, двор, дом снаружи, фасад и участок, всё про дом", en: "house and yard, country house, exterior, yard",
                    es: "casa y parcela, casa de campo, exterior, patio", zh: "房屋和院子, 乡间别墅, 室外"),
        AppFunction(spot: .yardScan, section: .measure, title: "Снять двор", note: "обойдите забор — двор появится в 3D", clip: "facadesite",
                    ru: "снять двор, снять участок, скан двора, скан участка, скан улицы, скан террасы, обойти участок, двор в 3d, сад в 3d, терраса",
                    en: "scan the yard, yard scan, scan the garden, scan the terrace, walk the plot, yard in 3d",
                    es: "escanear el patio, escanear el jardín, patio en 3d, terraza", zh: "扫描庭院, 扫描花园, 庭院三维, 露台"),
        AppFunction(spot: .parcel, section: .measure, title: "Участок", note: "границы, дом, забор, можно ли строить", clip: "facadesite", showcase: "parcel",
                    ru: "участок по егрн, егрн, кадастр, кадастровый номер, выписка, земля, границы участка, снт, можно ли строить, где поставить дом, где солнце, тень от дома, куда поставить теплицу, отступ, отступы, расстояние до соседа, длина забора, баня, септик, план участка",
                    en: "land plot, parcel, land registry, cadastre, can i build, setback, boundaries, site plan", es: "parcela, catastro, terreno, límites, retranqueo, plano de parcela", zh: "地块, 地籍, 土地边界, 退距"),
    ]

    // MARK: Дизайн

    private static let design: [AppFunction] = [
        AppFunction(spot: .roomDesign, section: .design, title: "Сделать дизайн", note: "стиль, мебель и материалы по вашему плану", clip: "variants",
                    showcase: "roomDesign", price: "roomDesign",
                    ru: "дизайн комнаты, дизайн квартиры, дизайн проект, дизайн по скану, подобрать стиль, выбрать стиль, расставить мебель, новый дизайн",
                    en: "design a room, room design, interior project, choose a style, arrange furniture", es: "diseñar habitación, proyecto de interior, elegir estilo", zh: "设计房间, 室内方案, 选择风格"),
        AppFunction(spot: .variants, section: .design, title: "Варианты", note: "сравнить дизайны комнат", clip: "variants", listed: false,
                    ru: "варианты дизайна, сравнить варианты, сравнить дизайн, выбрать вариант, концепции",
                    en: "design options, compare designs, compare options, choose a variant", es: "comparar diseños, opciones de diseño, elegir variante", zh: "比较方案, 设计方案, 选择方案"),
        AppFunction(spot: .designPhoto, section: .design, title: "Дизайн по фото", note: "ваша комната в новом стиле", clip: "dphoto",
                    showcase: "design", price: "design",
                    ru: "дизайн, дизайн интерьера, интерьер, комната в новом стиле, переделать комнату, как будет после ремонта, до и после, дизайн кухни, дизайн ванной, дизайн спальни, редизайн, стиль, пусть выберет семья, вещи и цены, похожий диван, найти похожие, оживить картинку, поменять одно",
                    en: "design, interior, interior design, restyle, redesign, new style, before and after, kitchen design, bathroom design, let the family choose, find similar, items and prices, animate the picture", es: "diseño, interior, rediseño, nuevo estilo, antes y después, diseño de cocina, que elija la familia, buscar parecidos, animar la imagen", zh: "设计, 室内设计, 改造, 新风格, 前后对比, 厨房设计, 让家人选, 找同款, 图片动起来"),
        AppFunction(spot: .tryFinish, section: .design, title: "Примерить отделку", note: "стены, пол и потолок на фото", clip: "roller", showcase: "finish",
                    ru: "примерка отделки, примерить обои, примерить плитку, примерить краску, материал на стене, плитка на моей стене, цвет стен, покрасить стены, поменять пол, цвет пола, снять плитку в магазине, плитка на стене",
                    en: "try paint, try wallpaper, wall colour, wall color, floor colour, change the floor, tiles from the store, tile on my wall", es: "probar pintura, probar papel, color de paredes, cambiar suelo, azulejo de la tienda en mi pared", zh: "试颜色, 墙面颜色, 换地板, 壁纸, 店里的瓷砖, 瓷砖上墙"),
        AppFunction(spot: .facade, section: .design, title: "Фасад дома", note: "дом и участок после стройки", clip: "facadesite", showcase: "facade", price: "facade",
                    ru: "фасад, фасад и участок, отделка фасада, цвет фасада, цвет забора, ландшафт, дом снаружи дизайн, внешний вид дома",
                    en: "facade, house front, facade colour, landscape, fence look", es: "fachada, color de fachada, paisaje, exterior", zh: "外立面, 房屋外观设计, 景观"),
        AppFunction(spot: .pictures, section: .design, title: "Мои рендеры", note: "все рендеры объекта", clip: "render",
                    ru: "рендер, рендеры, готовые картинки, картинки, картинка, визуализация, визуализации, фотореализм, как будет, как станет, мои картинки",
                    en: "renders, render, pictures, visualisation, visualization, images", es: "renders, imágenes, visualización", zh: "渲染图, 图片, 效果图"),
        AppFunction(spot: .materials, section: .design, title: "Материалы", note: "свои обои, плитка, пол и мебель в 3D", clip: "mats", showcase: "materials", price: "materials",
                    ru: "мои материалы, свои материалы, своя плитка, свои обои, своя краска, своя отделка, свой пол, своя мебель, добавить обои, добавить плитку, добавить мебель, текстура, каталог материалов, добавить материал",
                    en: "my materials, own materials, texture, catalogue, catalog, own tiles", es: "mis materiales, textura, catálogo, azulejo propio", zh: "我的材料, 纹理, 材料目录"),
        AppFunction(spot: .furniture, section: .design, title: "Мебель", note: "каталог и подбор в магазинах", clip: "finish",
                    ru: "диван, кровать, шкаф, стол, стул, кухонный гарнитур, купить мебель, где купить мебель, подобрать мебель, каталог мебели, встанет ли",
                    en: "sofa, bed, wardrobe, table, chair, buy furniture, will it fit", es: "sofá, cama, armario, mesa, silla, comprar muebles", zh: "沙发, 床, 衣柜, 桌子, 椅子, 买家具"),
        AppFunction(spot: .ideas, section: .design, title: "Идеи", note: "интерьеры и стили", clip: "magic",
                    ru: "идеи для ремонта, идеи для дома, вдохновение, примеры интерьеров, стили, скандинавский, лофт, современный, классика",
                    en: "inspiration, interiors, styles, scandinavian, loft, modern", es: "inspiración, interiores, estilos, escandinavo, loft", zh: "灵感, 室内风格, 北欧, 工业风, 现代"),
        AppFunction(spot: .studio, section: .design, title: "3D‑студия", note: "мебель, стены и отделка в 3D", clip: "studio", showcase: "studio",
                    ru: "своя мебель, usdz, glb, 3d модель из файла, студия, открыть в 3d, 3d, в 3d, комната в 3d, квартира в 3d, редактор, двигать мебель, перенести стену, подвинуть стены, поправить размеры, планировщик, расставить мебель",
                    en: "3d studio, studio, open in 3d, editor, move furniture, move a wall, move walls, planner", es: "estudio 3d, abrir en 3d, editor, mover muebles, mover paredes", zh: "3d 工作室, 三维, 编辑器, 移动家具, 移动墙体"),
        AppFunction(spot: .walk, section: .design, title: "Прогулка", note: "пройтись по дому как вживую", clip: "tour", showcase: "live360",
                    ru: "прогулка по дому, прогулка по квартире, пройтись, 3d тур, тур, виртуальный тур, фото 360, 360, внутри дома, погулять вместе, гулять вдвоём, позвать на прогулку",
                    en: "walk, 3d tour, virtual tour, 360 photo, 360, walk through, walk together, invite for a walk", es: "recorrido 3d, tour virtual, foto 360, paseo, pasear juntos, invitar a pasear", zh: "三维漫游, 虚拟参观, 360 照片, 一起逛, 邀请参观"),
        AppFunction(spot: .movie, section: .design, title: "Видеоролик", note: "фильм по дому с новым дизайном", clip: "reel", showcase: "walk", price: "walk",
                    ru: "видеоролик прогулки, видео, ролик, видео прогулки, фильм, снять видео, видео дома, показать семье",
                    en: "walkthrough video, video, film, movie of the house", es: "vídeo del recorrido, vídeo, película", zh: "漫游视频, 视频, 影片"),
        AppFunction(spot: .clientVideo, section: .design, title: "Видео для заказчика", note: "ролик с голосом и субтитрами", clip: "voice", showcase: "reel",
                    ru: "видео для клиента, ролик для клиента, рилс, reels, сторис, ролик для соцсетей, субтитры, было и стало, ролик до и после",
                    en: "client video, reels, stories, social media video, subtitles, before and after video", es: "vídeo para el cliente, reels, redes sociales, vídeo antes y después", zh: "客户视频, 短视频, 社交媒体, 前后对比视频"),
        AppFunction(spot: .drawings, section: .design, title: "Чертежи", note: "планы, развёртки и размеры для мастеров", clip: "template",
                    ru: "чертёж, рабочие чертежи, чертежи для мастеров, развёртка, развёртки стен, план с размерами, альбом чертежей, листы а3, ар, проект дома, проект квартиры, экспликация, оживить чертёж, раздать чертежи мастерам, листы мастерам, размер на чертеже",
                    en: "drawing, working drawings, elevations, plan with dimensions, a3 sheets, share drawings with the crew, animate the drawing", es: "plano, planos de obra, alzados, plano con medidas, repartir planos", zh: "图纸, 施工图, 立面图, 尺寸图, 分发图纸, 图纸动起来"),
        AppFunction(spot: .networks, section: .design, title: "Электрика и трубы", note: "проводка, розетки, вода, отопление", clip: "rebar", showcase: "engineering",
                    ru: "инженерные сети, сети, проводка, розетки, розетка, выключатель, щиток, щит, автомат, узо, кабель, трубы, вода, канализация, отопление, тёплый пол, вентиляция, сантехника, смеситель, унитаз, раковина, где сверлить, трассы, эом, вк, ов, щиток на фото, подписать автоматы, пропал свет, нет света, выбило автомат, выбивает пробки, не выбьет ли, можно ли включить вместе, нагрузка на линию, розетки по мебели",
                    en: "wiring, electrics, electrical, sockets, outlets, switchboard, pipes, plumbing, water, sewage, heating, ventilation, faucet, where to drill, no power, power went out, breaker trips, label the breakers, overload",
                    es: "electricidad, cableado, enchufes, cuadro eléctrico, tuberías, fontanería, agua, calefacción, grifo, dónde taladrar, se fue la luz, salta el automático, rotular el cuadro",
                    zh: "水电, 电气, 布线, 插座, 配电箱, 水管, 给排水, 供暖, 通风, 水龙头, 哪里可以钻孔, 停电, 跳闸, 标注空开, 线路负荷"),
        AppFunction(spot: .liveHouse, section: .design, title: "Дом вживую", note: "крутите, меняйте фасад и погоду", clip: "facadesite",
                    ru: "живая студия, дом в 3d, дом снаружи в 3d, дом зимой, дом осенью, времена года, погода, поменять фасад, участок в 3d",
                    en: "live house, house in 3d, seasons, winter, rain, change the facade", es: "casa en vivo, casa en 3d, estaciones, fachada", zh: "实景房屋, 三维房屋, 四季, 外墙"),
        AppFunction(spot: .buildWords, section: .design, title: "Построить словами", note: "скажите — и постройка стоит с ценой", clip: "blank", price: "atLaunch",
                    ru: "построить баню, поставить беседку, бассейн, гараж, детская площадка, теплица, постройка на участке",
                    en: "build a sauna, gazebo, pool, garage, playground, greenhouse", es: "construir sauna, cenador, piscina, garaje, invernadero", zh: "建桑拿房, 凉亭, 泳池, 车库, 温室"),
        AppFunction(spot: .xray, section: .design, title: "Рентген дома", note: "провода и трубы сквозь стены", clip: "rebar",
                    ru: "рентген, рентген дома, прозрачный дом, провода в стенах, трубы в стенах, что внутри стен, где идёт провод, где идёт труба",
                    en: "x-ray, xray, house x-ray, wires in the walls, pipes in the walls, see through walls",
                    es: "radiografía, cables en las paredes, tuberías en las paredes", zh: "透视, 墙内电线, 墙内水管"),
        AppFunction(spot: .openings, section: .design, title: "Окна и двери", note: "типы, размеры и цены", clip: "facade",
                    ru: "окно, окна, дверь, двери, межкомнатные двери, входная дверь, пластиковые окна, подоконник, откосы окон, проёмы, замер окон",
                    en: "window, windows, door, doors, window sill, front door", es: "ventana, ventanas, puerta, puertas, alféizar", zh: "窗, 门, 窗台, 入户门"),
    ]

    // MARK: Деньги

    private static let money: [AppFunction] = [
        AppFunction(spot: .tabMoney, section: .money, title: "Вкладка «Деньги»", note: "сколько потрачено и что платить", clip: "pay", listed: false,
                    ru: "деньги, финансы, расходы", en: "money, finances", es: "dinero, finanzas", zh: "财务, 资金"),
        AppFunction(spot: .price, section: .money, title: "Сколько стоит ремонт", note: "сумма «от и до» за две минуты", clip: "apartment", showcase: "fullEstimate",
                    ru: "сколько стоит, стоимость ремонта, стоимость, цена ремонта, цена, цена за метр, посчитать ремонт, посчитать стоимость, рассчитать ремонт, смета по площади, типовая смета, сколько денег нужно, ремонт квартиры цена, ремонт под ключ",
                    en: "how much does renovation cost, how much, renovation cost, repair cost, price per metre, cost calculator, rough estimate",
                    es: "cuánto cuesta la reforma, cuánto cuesta, coste de la reforma, precio por metro, presupuesto aproximado",
                    zh: "装修多少钱, 多少钱, 装修费用, 每平方米价格, 粗略预算"),
        AppFunction(spot: .estimate, section: .money, title: "Смета", note: "работы и материалы по комнатам", clip: "smeta",
                    ru: "смета квартиры, смета объекта, мои сметы, сохранённая смета, сохранённые сметы, сравнить сметы, сравнить две сметы, позиции сметы, работы и материалы, посчитать смету, составить смету, сделать смету, таблица сметы, расценки",
                    en: "estimate, my estimates, saved estimates, compare estimates, bill of quantities, labour and materials, calculate the estimate, make an estimate", es: "presupuesto del piso, mis presupuestos, comparar presupuestos, partidas, mano de obra y materiales, calcular presupuesto", zh: "我的预算, 比较预算, 工程量清单, 人工和材料, 计算预算"),
        AppFunction(spot: .estimateDocs, section: .money, title: "Смета по документам", note: "чертежи, задание или Excel", clip: "docs", showcase: "docs", price: "docs",
                    ru: "смета по чертежам, смета из pdf, смета из excel, тз, техническое задание, загрузить чертежи, посчитать по проекту, ведомость, объёмы работ",
                    en: "estimate from drawings, estimate from pdf, estimate from excel, upload drawings, specification", es: "presupuesto desde planos, desde pdf, desde excel, subir planos", zh: "按图纸做预算, 按 pdf 做预算, 上传图纸"),
        AppFunction(spot: .houseEstimate, section: .money, title: "Смета дома", note: "фундамент, стены, кровля и фасад", clip: "house", showcase: "houseEstimate",
                    ru: "построить дом, сколько стоит построить дом, стоимость дома, дом под ключ, строительство дома, фундамент дома, коробка дома, баня, гараж, пристройка",
                    en: "house estimate, build a house, cost to build a house, turnkey house", es: "construir una casa, coste de construir, casa llave en mano", zh: "建房预算, 建房子多少钱, 交钥匙房屋"),
        AppFunction(spot: .metalEstimate, section: .money, title: "Навес, ангар, забор", note: "металлоконструкции по размерам", clip: "metal", showcase: "metal",
                    ru: "навес, ангар, забор, склад, каркас, металлоконструкции, металл, навес для машины, сколько стоит забор, сколько стоит навес, ворота, калитка, раскрой, раскрой навеса, раскрой для цеха, забор камерой",
                    en: "canopy, carport, hangar, fence, metal frame, gate, fence with the camera", es: "pérgola, hangar, valla, estructura metálica, portón, valla con la cámara", zh: "雨棚, 车棚, 厂房, 围栏, 钢结构, 用相机量围栏"),
        AppFunction(spot: .roomMaterials, section: .money, title: "Сколько купить", note: "плитка, клей и краска для комнаты", clip: "tiles", showcase: "roomMaterials",
                    ru: "материалы комнаты, расход материалов, материалы на комнату, сколько плитки, сколько краски, сколько клея, посчитать материалы, расчёт материалов",
                    en: "room materials, materials for a room, how many tiles, how much paint, material quantities", es: "cuánto comprar, materiales para la habitación, cuántos azulejos, cuánta pintura", zh: "买多少, 房间材料, 多少瓷砖, 多少涂料"),
        AppFunction(spot: .designPrice, section: .money, title: "Цена этого дизайна", note: "по магазинам и мастерам города", clip: "render", showcase: "market", price: "market",
                    ru: "сколько стоит дизайн, сколько стоит этот дизайн, цены дизайн проекта, стоимость дизайна, рыночные цены, цены магазинов",
                    en: "price of this design, design cost, market prices", es: "precio de este diseño, precios de mercado", zh: "这个设计多少钱, 市场价格"),
        AppFunction(spot: .shopping, section: .money, title: "Закупка", note: "что купить и что уже куплено", clip: "cart", showcase: "purchase",
                    ru: "список покупок, список закупки, покупки, купить, купить материалы, купить плитку, купить краску, купить обои, краска, плитка, обои, сухие смеси, что купить, куплено, заказать материалы, доставка, чем заменить, нет в магазине, замена материала, список на экране блокировки, покупать вдвоём, напомнить у магазина, вернуть лишнее, вернуть в магазин",
                    en: "shopping list, shopping, buy materials, what to buy, bought, delivery, replacement, out of stock, shop together, remind me at the store, return leftovers", es: "lista de compras, comprar materiales, qué comprar, entrega, sustituto, agotado, comprar entre dos, devolver a la tienda", zh: "购物清单, 买材料, 买什么, 送货, 替代品, 缺货, 一起购物, 退货"),
        AppFunction(spot: .compareShops, section: .money, title: "Сравнить магазины", note: "где ваш список выйдет дешевле", clip: "bag", price: "atLaunch",
                    ru: "где дешевле, дешевле, цены в магазинах, сравнить цены в магазинах, сэкономить, экономия, выгоднее",
                    en: "compare shops, where is it cheaper, cheaper, store prices, save money", es: "dónde es más barato, más barato, precios en tiendas, ahorrar", zh: "哪里便宜, 更便宜, 商店价格, 省钱"),
        AppFunction(spot: .barcode, section: .money, title: "Штрихкод", note: "ваше ли это и сколько взять", clip: "box",
                    ru: "штрих код, сканер штрихкода, сканировать товар, код товара", en: "barcode, barcode scanner, scan a product", es: "código de barras, escanear producto", zh: "条形码, 扫描商品"),
        AppFunction(spot: .stores, section: .money, title: "Магазины рядом", note: "на карте, с маршрутом", clip: "bag",
                    ru: "магазин, строительный магазин, где купить, леруа, магазин плитки, магазин сантехники, на карте, маршрут",
                    en: "stores nearby, hardware store, where to buy, on the map", es: "tiendas cerca, ferretería, dónde comprar", zh: "附近商店, 建材店, 哪里买"),
        AppFunction(spot: .receipts, section: .money, title: "Чеки", note: "сумма сама попадёт в траты", clip: "receipt",
                    ru: "мои чеки, сохранённые чеки, список чеков", en: "my receipts, saved receipts", es: "mis tickets, recibos guardados", zh: "我的小票, 已保存的小票"),
        AppFunction(spot: .scanReceipt, section: .money, title: "Снять чек", note: "с QR бесплатно", clip: "receipt", showcase: "receipt", price: "receipt",
                    ru: "чек, фото чека, сканировать чек, кассовый чек, qr чека, чек в бюджет", en: "receipt, scan a receipt, receipt photo, qr receipt, invoice, bill", es: "tique, recibo, factura, escanear ticket, foto del ticket", zh: "小票, 扫描小票, 发票"),
        AppFunction(spot: .warranties, section: .money, title: "Гарантии", note: "сроки и чеки на технику и работы", clip: "archive",
                    ru: "гарантия, гарантийный срок, сломалось, ремонт по гарантии, чек на гарантию, сервисный центр",
                    en: "warranty, guarantee, broken, warranty repair", es: "garantía, se rompió, reparación en garantía", zh: "保修, 质保, 坏了, 维修"),
        AppFunction(spot: .contributions, section: .money, title: "Кто сколько внёс", note: "если платите вдвоём", clip: "crew",
                    ru: "кто сколько заплатил, поровну, разделить расходы, общий бюджет, жена заплатила, муж заплатил, вклад",
                    en: "who paid, split the costs, split evenly, shared budget", es: "quién pagó, dividir gastos, a partes iguales", zh: "谁付的, 平摊, 分摊费用"),
        AppFunction(spot: .payments, section: .money, title: "Платежи", note: "кому, сколько и когда", clip: "pay",
                    ru: "платёж, оплата, оплаты, оплатить, заплатить, оплата мастеру, оплата бригаде, заплатить бригаде, аванс, график платежей, платежи по договору, рассчитаться, долг мастеру, сколько должен мастеру",
                    en: "payment, pay, pay the crew, pay the contractor, advance, payment schedule, how much do I owe", es: "pago, pagar, pagar al profesional, anticipo, calendario de pagos, cuánto debo", zh: "付款, 支付, 给师傅付款, 预付款, 付款计划, 欠师傅多少钱"),
        AppFunction(spot: .spending, section: .money, title: "На что ушло", note: "статьи, траты и остаток", clip: "passport",
                    ru: "траты, трата, расходы, потрачено, сколько потратил, записать трату, добавить трату, бюджет, мой бюджет, перерасход, остаток, осталось, сколько осталось денег, статьи",
                    en: "spending, expenses, spent, add an expense, budget, over budget, balance", es: "gastos, gastado, añadir gasto, presupuesto máximo, saldo", zh: "支出, 花费, 记一笔, 预算上限, 超支"),
        AppFunction(spot: .quoteCheck, section: .money, title: "Проверить смету мастера", note: "где завышено и что забыли", clip: "quotecheck",
                    showcase: "quoteCheck", price: "quoteCheck",
                    ru: "проверка сметы, проверить смету, смета подрядчика, смета бригады, смета от мастера, завышена, переплата, не обманывают ли, дорого ли, сверить цены",
                    en: "check a quote, contractor quote, is it overpriced, check the estimate, overpaying", es: "revisar presupuesto, presupuesto del contratista, sobreprecio", zh: "检查报价, 承包商报价, 是否报高价"),
        AppFunction(spot: .comparePrices, section: .money, title: "Сравнить цены мастеров", note: "разошлём и сведём в таблицу", clip: "crew",
                    ru: "тендер, тендеры, сравнить цены, сравнить бригады, предложения мастеров, выбрать подрядчика, выбрать бригаду, запросить цены",
                    en: "tender, tenders, compare prices, compare contractors, choose a contractor, request quotes", es: "licitación, comparar precios, comparar profesionales, pedir ofertas", zh: "招标, 比价, 比较承包商, 询价"),
        AppFunction(spot: .calculators, section: .money, title: "Калькуляторы", note: "плитка, краска, бетон", clip: "calc", showcase: "calculators",
                    ru: "калькулятор, расчёт, расчёты, посчитать, рассчитать, сколько нужно, расход", en: "calculator, calculate, how much is needed", es: "calculadora, calcular, cuánto hace falta", zh: "计算器, 计算, 需要多少"),
        AppFunction(spot: .countPhoto, section: .money, title: "Посчитать штуки", note: "по фото: трубы, доски, арматура", clip: "count", showcase: "count", price: "count",
                    ru: "счёт по фото, счёт штук, посчитать трубы, посчитать доски, посчитать арматуру, сколько штук, сколько в пачке, сверить с накладной, накладная на трубы, вес труб",
                    en: "count from photo, count pipes, count boards, count rebar, how many pieces, check against the delivery note, pipe weight", es: "contar por foto, contar tubos, contar tablas, cuántas piezas, comprobar con el albarán, peso de los tubos", zh: "照片计数, 数管子, 数木板, 多少根, 核对送货单, 管子重量"),
        AppFunction(spot: .priceSources, section: .money, title: "Откуда цены", note: "город, источники и дата", clip: "docs",
                    ru: "источники цен, цены города, цены моего города, откуда берутся цены, рынок, обновить цены, прайс города",
                    en: "price sources, where prices come from, city prices, update prices", es: "fuentes de precios, precios de la ciudad", zh: "价格来源, 城市价格"),
        AppFunction(spot: .myCalculations, section: .money, title: "Мои расчёты", note: "всё, что вы посчитали", clip: "archive",
                    ru: "сохранённые расчёты, история расчётов, прошлые расчёты, недавние", en: "saved calculations, calculation history, recent", es: "cálculos guardados, historial de cálculos", zh: "已保存的计算, 计算历史"),
        AppFunction(spot: .priceList, section: .money, title: "Прайс работ", note: "расценки и ваши цены", clip: "roller",
                    ru: "прайс, расценки, цены на работы, свои цены, стоимость работ, сколько берут мастера", en: "price list, labour rates, own prices, work prices", es: "lista de precios, tarifas, precios propios", zh: "价目表, 人工价格, 自定义价格"),
        AppFunction(spot: .proposal, section: .money, title: "Предложение заказчику", note: "ссылка с ценой и подписью или PDF", clip: "send",
                    ru: "кп, коммерческое предложение, предложение клиенту, оферта, смета для заказчика, счёт заказчику, три цены, ссылка заказчику, открыл ли заказчик", en: "proposal, commercial offer, quote for a client, three prices, link for the client, has the client opened it", es: "oferta comercial, propuesta al cliente, tres precios, enlace al cliente", zh: "商业报价, 给客户的报价, 三档报价, 客户链接"),
    ]

    // MARK: Работы

    private static let works: [AppFunction] = [
        AppFunction(spot: .tabWorks, section: .works, title: "Вкладка «Мастера»", note: "кто работает и что ждёт вас", clip: "cal", listed: false,
                    ru: "мастера, работы, работа, ремонт идёт, сегодня на объекте, ждёт вас, кто сегодня работает", en: "work, works, jobs, today on site, waiting for you", es: "trabajos, obra, hoy en obra", zh: "施工, 今天在工地"),
        AppFunction(spot: .schedule, section: .works, title: "График", note: "сроки и порядок работ", clip: "cal",
                    ru: "график работ, план работ, сроки, сроки ремонта, календарь, расписание, порядок работ, сколько займёт ремонт, когда закончат, сколько сохнет, сушка, можно ли класть плитку, дождь, погода на неделю, перенести работу, кто на объекте",
                    en: "work schedule, timeline, deadlines, calendar, how long will it take, drying time, how long does it dry, rain, weather, move a job", es: "calendario de obra, plazos, cuánto durará, cuánto seca, secado, lluvia, tiempo de la semana, mover un trabajo", zh: "施工进度, 工期, 日历, 要多久, 多久能干, 干燥, 下雨, 一周天气, 调整工期"),
        AppFunction(spot: .inbox, section: .works, title: "Сообщения", note: "что ждёт вас и что прислали мастера", clip: "crew",
                    ru: "новости, ждут вас, что прислал мастер, прислали мастера, входящие, что нового", en: "messages, news, inbox, what's new, waiting for you",
                    es: "mensajes, novedades, bandeja de entrada", zh: "消息, 动态, 收件箱, 师傅发来的"),
        AppFunction(spot: .remarks, section: .works, title: "Замечания", note: "что исправить: фото, место и срок", clip: "remarks",
                    ru: "замечание, снять замечание, дефект, дефекты, недочёты, недоделки, что исправить, исправить, брак, косяк, трещина, скол, царапина, переделать, плохо сделали, претензия, найти метки камерой, сравнить фото",
                    en: "remark, defect, defects, crack, scratch, snag list, what to fix, bad work, find the marks, compare photos", es: "defecto, defectos, grieta, arañazo, qué corregir, mal hecho, comparar fotos", zh: "缺陷, 裂缝, 划痕, 需要整改, 返工, 找标记, 对比照片"),
        AppFunction(spot: .newRemark(), section: .works, title: "Снять замечание", note: "камера, комната и текст голосом", clip: "remarks", listed: false,
                    ru: "новое замечание, добавить замечание, записать замечание, сфотографировать дефект, снять дефект",
                    en: "new issue, add an issue, photograph a defect, new remark", es: "nueva observación, añadir observación, fotografiar un defecto", zh: "新问题, 添加问题, 拍缺陷"),
        AppFunction(spot: .acceptance, section: .works, title: "Приёмка", note: "проверьте работу и подпишите акт", clip: "shield",
                    showcase: "acceptance",
                    ru: "приёмка работ, принять работу, принять ремонт, принять квартиру, новостройка, застройщик, квартира от застройщика, проверить работу, проверить качество, подписать акт, акт, акт приёмки, акт выполненных работ, строительные нормы, сп, снип, чек лист, чек листы, чеклист, найти брак камерой, проверить по шагам, удержать до исправления",
                    en: "acceptance, accept the work, check the work, sign the act, sign off, acceptance certificate, building standards, checklist, find defects with the camera, step by step, hold back payment", es: "aceptar la obra, revisar el trabajo, firmar el acta, acta de recepción, normas, lista de control, buscar defectos con la cámara, retener el pago", zh: "验收工程, 检查质量, 签验收单, 验收单, 签字, 签名, 建筑规范, 检查清单, 用相机找缺陷, 扣留款项"),
        AppFunction(spot: .comparePlan, section: .works, title: "Сравнить с планом", note: "где стены ушли от проекта", clip: "scan", showcase: "lidarAcceptance",
                    needsPro: true,
                    ru: "сверка, сверить с планом, сравнить с проектом, отклонения от проекта, скан после ремонта, приёмка по скану, план поверх комнаты, построили не так",
                    en: "compare with the plan, as built, deviations, scan after renovation, plan over the room, built wrong", es: "comparar con el plano, desviaciones, escaneo tras la reforma, plano sobre la habitación, mal construido", zh: "与平面图对比, 偏差, 装修后扫描, 平面图叠加, 建错了"),
        AppFunction(spot: .wallLens, section: .works, title: "Что внутри стены", note: "лупа по вашему фото до отделки", clip: "photo",
                    ru: "заглянуть в стену, лупа, что в стене, где провод, где труба, фото до отделки, просверлить стену, сверлить стену, дрель, лупа на стене",
                    en: "inside the wall, look into the wall, where is the pipe, where is the cable, drill the wall, drill", es: "dentro de la pared, dónde está el tubo, cables, taladrar la pared, taladro", zh: "墙内, 管道在哪, 电线在哪, 墙上打孔, 电钻"),
        AppFunction(spot: .level, section: .works, title: "Ровность стен", note: "рейкой или камерой", clip: "screed",
                    ru: "ровность, ровность пола, уровень пола, проверить стены, кривые стены, неровный пол, перепад, завал, вертикаль, отклонение",
                    en: "flatness, uneven floor, crooked walls, floor level", es: "planitud, suelo irregular, paredes torcidas, nivel del suelo", zh: "平整度, 地面不平, 墙歪, 地面水平"),
        AppFunction(spot: .checklists, section: .works, title: "Что проверять по ходу ремонта", note: "до старта и во время работ", clip: "quotecheck",
                    ru: "чек листы контроля, контроль, что проверить, перед стартом, проверять работу", en: "what to check, inspection checklists, before the start", es: "qué comprobar, listas de control", zh: "检查清单, 检查什么"),
        AppFunction(spot: .reports, section: .works, title: "Отчёты", note: "что сделали за день", clip: "photo",
                    ru: "отчёт, отчёт за день, отчёт мастера, фотоотчёт, что сделали сегодня", en: "report, daily report, photo report", es: "informe, informe diario, informe con fotos", zh: "日报, 照片报告"),
        AppFunction(spot: .team, section: .works, title: "Команда", note: "мастера, семья и доступ", clip: "team",
                    ru: "бригада, прораб, рабочие, участники, семья, муж, жена, доступ, ссылка мастеру, роли, мои мастера",
                    en: "crew, foreman, members, family, access, link for the contractor", es: "cuadrilla, miembros, familia, acceso, enlace para el profesional", zh: "施工队, 工头, 成员, 家人, 权限"),
        AppFunction(spot: .tasks, section: .works, title: "Задачи", note: "дела и кто отвечает", clip: "hammer",
                    ru: "задача, дела, список дел, поручить, поставить задачу, новая задача, напомнить, напоминание, что сделать, показать место на стене, сказать задачу",
                    en: "task, to do, to do list, assign, new task, reminder, show the spot on the wall, say a task", es: "tarea, pendientes, asignar, nueva tarea, recordatorio, señalar el sitio en la pared, dictar una tarea", zh: "待办, 新任务, 分配, 提醒, 在墙上指位置, 说出任务"),
        AppFunction(spot: .findMaster, section: .works, title: "Найти мастера", note: "контакты и вызов", clip: "crew",
                    ru: "мастер, мастера, найти бригаду, вызвать мастера, позвонить мастеру, телефон мастера, мои мастера, рабочие, строители, контакты, электрик, сантехник, плиточник, маляр, штукатур, отделочник, ремонтная бригада, муж на час, показать мастеру по видео, видеозвонок мастеру, что сломалось",
                    en: "find a contractor, find a craftsman, tradesperson, call a master, contacts, electrician, plumber, tiler, painter, plasterer, handyman, show the room on video, video call, something broke",
                    es: "buscar profesional, llamar, contactos, electricista, fontanero, alicatador, pintor, mostrar por vídeo, videollamada, qué se rompió", zh: "找施工队, 电工, 水管工, 瓦工, 油漆工, 联系人, 视频给师傅看, 视频通话, 东西坏了"),
        AppFunction(spot: .invite, section: .works, title: "Пригласить", note: "близкого, подрядчика или мастера", clip: "team",
                    ru: "пригласить жену, пригласить мужа, пригласить мастера, позвать мастера, дать доступ, открыть доступ, совместный доступ, код приглашения, поделиться объектом, ссылка для мастера, подключить семью",
                    en: "invite a contractor, invite family, give access, share access, share the project, link for the crew, connect family", es: "invitar a un profesional, invitar a la familia, dar acceso, compartir obra, enlace para el profesional, añadir a la familia", zh: "邀请师傅, 邀请家人, 共享权限, 共享项目, 给师傅的链接"),
        AppFunction(spot: .contracts, section: .works, title: "Договор с мастером", note: "сроки, цена и платежи по этапам", clip: "docs",
                    ru: "договор, договор подряда, договор на ремонт, договор с бригадой, контракт, соглашение, расписка, составить договор, подписать договор, проверить чужой договор, проверить договор мастера, опасные пункты, неустойка, мастер просрочил, продлить срок",
                    en: "contract, agreement, renovation contract, draw up a contract, sign a contract, check a contract, risky clauses, penalty, late contractor, extend the deadline", es: "contrato, contrato de reforma, acuerdo, firmar contrato, revisar un contrato, cláusulas peligrosas, penalización, retraso, ampliar el plazo", zh: "合同, 装修合同, 协议, 签合同, 签字, 检查合同, 风险条款, 违约金, 师傅逾期, 延长工期"),
        AppFunction(spot: .whoSees, section: .works, title: "Кто видит объект", note: "люди и ссылки, закрыть доступ", clip: "team",
                    ru: "закрыть доступ, убрать доступ, кто имеет доступ, у кого доступ, удалить участника, отозвать ссылку, мои ссылки, кто что делал, доступ на время",
                    en: "who has access, remove access, stop sharing, revoke link, shared links, who did what, temporary access", es: "quién tiene acceso, quitar acceso, dejar de compartir, anular enlace, quién hizo qué, acceso temporal", zh: "谁有权限, 取消权限, 停止共享, 撤销链接, 谁做了什么, 临时权限"),
    ]

    // MARK: Ещё

    private static let more: [AppFunction] = [
        AppFunction(spot: .objectMap, section: .more, title: "Вся квартира", note: "все комнаты на одном макете", clip: "apartment", showcase: "apartment",
                    ru: "квартира целиком, весь дом, макет объекта, макет, макет квартиры, общий план, план квартиры, площадь квартиры, план 2d, квартира в 3d, этажи, комнаты на макете",
                    en: "whole apartment, whole house, whole flat, full plan, flat area, model, 2d plan", es: "piso completo, toda la casa, plano completo, maqueta, plano 2d", zh: "整套房, 整栋房子, 整体平面图, 模型, 二维平面"),
        AppFunction(spot: .allRooms, section: .more, title: "Все комнаты", note: "найти, перенести, объединить", clip: "template",
                    ru: "список комнат, комнаты, сканы и планы, мои комнаты, мои сканы, перенести комнату, удалить комнату, переименовать комнату, разделить комнаты", en: "rooms, list of rooms, scans and plans, my scans, move a room", es: "habitaciones, lista de habitaciones, escaneos y planos", zh: "房间, 房间列表, 扫描和平面图"),
        AppFunction(spot: .files, section: .more, title: "Фото и файлы", note: "всё снятое и сохранённое", clip: "photo",
                    ru: "фото, фотографии, файлы, добавить фото, галерея, снимки, фото объекта, альбом, фото работ, скрытые работы, трубы в стене, фото до и после",
                    en: "photos, files, add a photo, gallery, progress photos, hidden works", es: "fotos, archivos, añadir foto, galería, fotos de obra, trabajos ocultos", zh: "照片, 文件, 添加照片, 相册, 施工照片, 隐蔽工程"),
        AppFunction(spot: .documents, section: .more, title: "Документы", note: "акты, сметы, договоры, чертежи", clip: "docs",
                    ru: "документ, договоры, акты, бумаги, pdf, акт скрытых работ, мои документы", en: "documents, contracts, papers, pdf", es: "documentos, contratos, pdf", zh: "文件资料, 合同, pdf"),
        AppFunction(spot: .passport, section: .more, title: "Паспорт объекта", note: "адрес, площадь, погода и копия", clip: "passport",
                    ru: "паспорт, данные объекта, адрес объекта, адрес, этаж, гарантия, гарантии, погода, отчёт по объекту, копия объекта, резервная копия объекта",
                    en: "project profile, address, floor, warranty, weather, object report, backup", es: "ficha, dirección, planta, garantía, tiempo, copia de seguridad", zh: "地址, 楼层, 保修, 天气, 项目报告, 备份"),
        AppFunction(spot: .wallSticker, section: .more, title: "Наклейка на щиток", note: "код: что внутри стен", clip: "template",
                    ru: "наклейка на щит, код на щиток, qr код, что внутри стен, наклейка для мастера, что в стенах",
                    en: "panel sticker, qr code, what is inside the walls", es: "pegatina del cuadro, código qr, qué hay en las paredes", zh: "配电箱贴纸, 二维码, 墙内有什么"),
        AppFunction(spot: .diary, section: .more, title: "Дневник", note: "договорённости с датой", clip: "remarks",
                    ru: "журнал, журнал решений, заметка, заметки, договорённости, что решили",
                    en: "journal, decisions, notes, agreements", es: "notas, decisiones, acuerdos", zh: "笔记, 决定, 约定"),
        AppFunction(spot: .send, section: .more, title: "Отправить", note: "мастеру, заказчику или себе", clip: "send",
                    ru: "отправить файлы, отправить мастеру, отправить жене, отправить семье, поделиться, экспорт, выгрузить, выгрузка, скачать, распечатать, печать, сохранить pdf, отправить смету, 3d модель ссылкой, модель в браузере, показать в 3d",
                    en: "send files, share, export, download, print, link for the contractor, save as pdf, 3d model link, view in browser", es: "enviar archivos, compartir, exportar, descargar, imprimir, enlace, modelo 3d por enlace, ver en el navegador", zh: "发送文件, 分享, 导出, 下载, 打印, 链接, 3D模型链接, 在浏览器中查看"),
        AppFunction(spot: .cad, section: .more, title: "Для программ (CAD)", note: "DXF, IFC и 3D‑модель", clip: "studio", price: "atLaunch",
                    ru: "cad, dxf, dwg, ifc, step, usdz, автокад, архикад, ревит, скетчап, блендер, файл для проектировщика, 3d файл",
                    en: "cad, dxf, dwg, ifc, step, usdz, autocad, archicad, revit, sketchup, blender", es: "cad, dxf, dwg, ifc, step, autocad, archicad, revit, sketchup", zh: "cad, dxf, dwg, ifc, step, autocad, revit, sketchup"),
        AppFunction(spot: .objects, section: .more, title: "Мои объекты", note: "переключить, назвать, в архив", clip: "house",
                    ru: "объект, объекты, мой объект, проекты, другая квартира, другой объект, переключить объект, сменить объект, переименовать, удалить объект, дублировать, сделать копию, дача, без объекта",
                    en: "projects, switch project, rename, delete project, duplicate, objects", es: "proyectos, obras, cambiar, renombrar, eliminar proyecto, duplicar", zh: "项目, 切换, 重命名, 删除项目"),
        AppFunction(spot: .newObject, section: .more, title: "Новый объект", note: "квартира, дом или помещение", clip: "house", listed: false,
                    ru: "создать объект, создать проект, добавить объект, ещё один объект, новая квартира, новый дом, новый проект, начать новый ремонт",
                    en: "create a project, add a project, new flat, new house", es: "crear proyecto, nueva obra, nueva vivienda, nueva casa", zh: "创建项目, 新房子, 新公寓"),
        AppFunction(spot: .archive, section: .more, title: "Архив", note: "убранные объекты: вернуть или удалить", clip: "archive", listed: false,
                    ru: "архив объектов, вернуть из архива, вернуть объект, старые объекты, законченные объекты",
                    en: "archived projects, restore a project, old projects", es: "proyectos archivados, recuperar proyecto", zh: "已归档的项目, 恢复项目"),
        AppFunction(spot: .space, section: .more, title: "Место на iPhone", note: "чем занято и что можно убрать", listed: false,
                    ru: "мало места, память телефона, освободить место, очистить кэш, кэш, сколько занимает приложение",
                    en: "storage, free up space, clear cache, phone memory", es: "almacenamiento, liberar espacio, borrar caché",
                    zh: "存储空间, 清理缓存, 释放空间"),
        AppFunction(spot: .trash, section: .more, title: "Удалённое", note: "объекты, которые можно вернуть", clip: "archive", listed: false,
                    ru: "корзина, удалённые объекты, вернуть удалённое, восстановить объект, удалил объект",
                    en: "trash, bin, recently deleted, deleted projects, restore a deleted project", es: "papelera, eliminados, recuperar obra eliminada",
                    zh: "回收站, 最近删除, 恢复已删除的项目"),
        AppFunction(spot: .joinByCode, section: .more, title: "Открыть по коду", note: "если вас пригласили", clip: "team",
                    ru: "код, ввести код, код объекта, пригласили, меня пригласили, присоединиться, войти по коду, чужой объект", en: "code, enter code, invited, join", es: "código, introducir código, me han invitado, unirse", zh: "代码, 输入代码, 受邀, 加入"),
        AppFunction(spot: .repairPath, section: .more, title: "Путь ремонта", note: "шесть этапов и где вы сейчас", clip: "roller", showcase: "project",
                    ru: "этап, этапы, этапы ремонта, путь, порядок ремонта, что дальше, готовность, с чего начать ремонт, план ремонта",
                    en: "stages, renovation stages, what is next, progress, where to start", es: "etapas, etapas de la reforma, qué sigue, por dónde empezar", zh: "阶段, 装修阶段, 下一步, 从哪里开始"),
        AppFunction(spot: .nika, section: .more, title: "Ника", note: "спросить или попросить голосом", clip: "nika", showcase: "helper", price: "helper",
                    ru: "помощник, голосовой помощник, спросить, спросить нику, голос, поговорить, ии, искусственный интеллект, сказать голосом, микрофон",
                    en: "assistant, voice assistant, ask, voice, talk, ai", es: "asistente, asistente de voz, preguntar, voz, ia", zh: "助手, 语音助手, 提问, 语音"),
        AppFunction(spot: .morning, section: .more, title: "Утро за 30 секунд", note: "что сегодня, сколько платить, что решить", clip: "voice",
                    ru: "утро, доброе утро, сводка, сводка дня, план на день, что сегодня, дела на сегодня",
                    en: "morning, morning brief, daily summary, what is today, plan for today", es: "buenos días, resumen del día, plan de hoy",
                    zh: "早安, 每日摘要, 今日计划"),
        AppFunction(spot: .handsFree, section: .works, title: "Руки заняты", note: "шаги вслух, листаете голосом", clip: "hammer",
                    ru: "без рук, руки заняты, пошагово, как положить плитку, как затереть швы, как покрасить стену, как поклеить обои, наливной пол, потекла вода, протечка, таймер",
                    en: "hands free, step by step, how to lay tiles, how to grout, how to paint a wall, wallpaper, self levelling floor, water leak, timer",
                    es: "manos libres, paso a paso, cómo colocar azulejos, cómo pintar, papel pintado, fuga de agua",
                    zh: "免提, 一步一步, 贴瓷砖, 刷墙, 贴壁纸, 漏水"),
        AppFunction(spot: .nikaLog, section: .more, title: "Что сделала Ника", note: "записи по вашей просьбе, можно отменить", listed: false,
                    ru: "журнал ники, что сделал ии, отменить запись ники, история помощника",
                    en: "assistant history, what the assistant did, undo the assistant", es: "historial del asistente", zh: "助手记录"),
        AppFunction(spot: .nikaHome, section: .more, title: "Что умеет Ника", note: "утро, без рук, голос и память", listed: false,
                    ru: "страница ники, возможности ники, настройки ники", en: "assistant features, about the assistant", es: "funciones del asistente", zh: "助手功能"),
        AppFunction(spot: .support, section: .more, title: "Написать нам", note: "отвечает человек", clip: "voice",
                    ru: "поддержка, оператор, написать оператору, написать нам, связаться, чат, не работает, ошибка, жалоба, вернуть деньги, возврат, живой человек, служба поддержки",
                    en: "support, operator, chat, not working, error, refund, complaint", es: "soporte, operador, contactar, no funciona, error, reembolso", zh: "客服, 人工, 联系我们, 不工作, 错误, 退款"),
        AppFunction(spot: .help, section: .more, title: "Помощь и видеоуроки", note: "как пользоваться", clip: "magic",
                    ru: "помощь, инструкция, инструкции, как пользоваться, видеоуроки, обучение, частые вопросы, вопрос, подсказки, как это работает",
                    en: "help, instructions, how to use, tutorials, faq, how it works", es: "ayuda, instrucciones, cómo usar, tutoriales, preguntas frecuentes", zh: "帮助, 说明, 如何使用, 教程, 常见问题"),
        AppFunction(spot: .example, section: .more, title: "Пример: Дом в соснах", note: "готовый объект, можно всё нажимать", clip: "facadesite",
                    ru: "пример, демо, образец, дом в соснах, посмотреть пример, попробовать", en: "example, demo, sample, pine house, try it", es: "ejemplo, demo, muestra, casa en los pinos", zh: "示例, 演示, 松林之家"),
        AppFunction(spot: .siri, section: .more, title: "Siri и виджеты", note: "траты и задачи голосом", clip: "voice", showcase: "siri",
                    ru: "сири, виджет, виджеты, быстрые команды, экран блокировки, привет сири", en: "siri, widget, widgets, shortcuts, lock screen", es: "siri, widget, widgets, atajos, pantalla bloqueada", zh: "siri, 小组件, 快捷指令, 锁屏"),
        AppFunction(spot: .profile, section: .more, title: "Профиль", note: "имя, реквизиты и настройки", listed: false,
                    ru: "аккаунт, личный кабинет, учётная запись, мой профиль, простой вид, крупные кнопки", en: "account, my account, my profile, simple view, large buttons", es: "cuenta, mi cuenta, mi perfil, vista sencilla, botones grandes", zh: "账户, 我的账户, 个人资料, 简洁模式, 大按钮"),
        AppFunction(spot: .profileFace, section: .more, title: "Ваше фото", note: "картинка профиля", listed: false,
                    ru: "аватар, аватарка, фото профиля, сменить фото, моё фото, поставить фото, картинка профиля", en: "avatar, profile photo, profile picture, change photo, my photo",
                    es: "avatar, foto de perfil, cambiar foto, mi foto", zh: "头像, 个人照片, 更换头像, 我的照片"),
        AppFunction(spot: .requisites, section: .more, title: "Имя и реквизиты", note: "для смет, актов и предложений", listed: false,
                    ru: "моё имя, реквизиты, компания, логотип, инн, печать, подпись", en: "my name, company details, logo", es: "mi nombre, datos de empresa, logotipo", zh: "我的名字, 公司信息, 标志"),
        AppFunction(spot: .credits, section: .more, title: "Кредиты", note: "остаток, пакеты и все цены", listed: false,
                    ru: "кредит, баланс, пополнить, пополнить баланс, купить кредиты, пакеты, подписка, тариф, тарифы, цены функций, восстановить покупки, оплата приложения, купить подписку",
                    en: "credits, balance, top up, buy credits, subscription, plans, pricing, restore purchases", es: "créditos, saldo, recargar, comprar créditos, suscripción, tarifas, restaurar compras", zh: "点数, 余额, 充值, 购买点数, 订阅, 套餐, 恢复购买"),
        AppFunction(spot: .creditsHistory, section: .more, title: "На что ушли кредиты", note: "списания, возвраты и покупки", listed: false,
                    ru: "история кредитов, списания, списали кредиты, куда делись кредиты, вернули кредиты, оплаченные, удалённые, идёт и готово",
                    en: "credit history, charges, where did my credits go, credits refunded", es: "historial de créditos, cargos, créditos devueltos", zh: "积分记录, 点数记录, 扣费, 退还"),
        AppFunction(spot: .settings, section: .more, title: "Настройки", note: "город, единицы, оформление, голос", listed: false,
                    ru: "настройка, единицы, метры, футы, оформление, тема, тёмная тема, крупный текст, шрифт, язык, разрешения",
                    en: "settings, units, metres, feet, theme, dark mode, large text, language, permissions", es: "ajustes, unidades, metros, pies, tema, modo oscuro, texto grande, idioma, permisos", zh: "设置, 单位, 米, 英尺, 主题, 深色模式, 大字体, 语言, 权限"),
        AppFunction(spot: .city, section: .more, title: "Город", note: "от него зависят цены", listed: false,
                    ru: "сменить город, выбрать город, мой город, регион", en: "change city, choose a city, region, location", es: "cambiar ciudad, elegir ciudad, región", zh: "更换城市, 选择城市, 地区"),
        AppFunction(spot: .nikaSettings, section: .more, title: "Голос Ники", note: "каким голосом говорит и что помнит", clip: "nika", listed: false,
                    ru: "сменить голос, выбрать голос, женский голос, мужской голос, выключить голос, память ники, имя помощника",
                    en: "change the voice, assistant voice, assistant memory", es: "cambiar la voz, voz del asistente, memoria del asistente", zh: "更换声音, 助手声音, 助手记忆"),
        AppFunction(spot: .notifications, section: .more, title: "Уведомления", note: "о чём напоминать", listed: false,
                    ru: "уведомление, напоминания, пуш, пуши, выключить уведомления", en: "notifications, reminders, push", es: "notificaciones, recordatorios, avisos", zh: "通知, 提醒, 推送"),
        AppFunction(spot: .myFiles, section: .more, title: "Мои файлы", note: "рендеры, ролики и проверки", clip: "archive", listed: false,
                    ru: "сохранённое, сохранённые, скачанное, мои рендеры, мои ролики, оплаченные файлы, история файлов", en: "my files, saved, downloads, my renders, my videos", es: "mis archivos, guardado, descargas, mis renders", zh: "我的文件, 已保存, 下载"),
        AppFunction(spot: .account, section: .more, title: "Аккаунт", note: "вход, номер и почта", listed: false,
                    ru: "войти, вход, регистрация, выйти из аккаунта, пароль, номер телефона, другой телефон, новый телефон",
                    en: "sign in, log in, sign up, log out, sign out, new phone", es: "iniciar sesión, entrar, registrarse, cerrar sesión, teléfono nuevo", zh: "登录, 注册, 退出登录, 新手机"),
        AppFunction(spot: .privacy, section: .more, title: "Данные и аккаунт", note: "согласие, копия и удаление", listed: false,
                    ru: "удалить данные, удалить аккаунт, конфиденциальность, выгрузить данные, безопасность",
                    en: "delete data, delete account, privacy, export my data", es: "eliminar datos, eliminar cuenta, privacidad, exportar mis datos", zh: "删除数据, 删除账户, 隐私, 导出数据"),
        AppFunction(spot: .aiConsent, section: .more, title: "Согласие на ИИ", note: "что видит ИИ и как его выключить", listed: false,
                    ru: "выключить ии, отключить ии, запретить ии, согласие, персональные данные", en: "turn off ai, disable ai, consent, personal data", es: "desactivar ia, consentimiento, datos personales", zh: "关闭 ai, 同意, 个人数据"),
        AppFunction(spot: .about, section: .more, title: "О приложении", note: "версия и документы", listed: false,
                    ru: "версия, о программе, оценить приложение, поставить оценку, отправить другу, пригласить друга, политика, лицензия, условия", en: "about, version, rate the app, tell a friend, terms, licence, license", es: "acerca de, versión, valorar la app, recomendar a un amigo, condiciones, licencia", zh: "关于, 版本, 评分, 推荐给朋友, 条款, 许可"),
        AppFunction(spot: .allFunctions, section: .more, title: "Все функции", note: "с ценами и роликами", listed: false,
                    ru: "что умеет, что умеет приложение, возможности, каталог функций, список функций, что можно", en: "all features, what can it do, features, catalogue", es: "todas las funciones, qué puede hacer", zh: "全部功能, 能做什么"),
        AppFunction(spot: .tabObjects, section: .more, title: "Вкладка «Объекты»", note: "всё начатое: продолжить с того же места", listed: false,
                    ru: "объекты, продолжить, начатое, где я остановился, мои комнаты, незаконченное, готовое", en: "projects, continue, unfinished, my rooms, resume", es: "proyectos, continuar, sin terminar, mis habitaciones", zh: "项目, 继续, 未完成, 我的房间"),
        AppFunction(spot: .tabHome, section: .more, title: "Вкладка «Главная»", note: "дом с окнами: за каждым — функция", listed: false,
                    ru: "главная, домой, начало, на главную, стартовый экран", en: "home, main screen, start", es: "inicio, pantalla principal", zh: "主页, 首页"),
    ]
}
