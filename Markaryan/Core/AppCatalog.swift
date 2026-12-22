import Foundation

// MARK: - Все функции приложения: один список
// Им пользуются «Все функции», поиск и «Дальше»: одна функция — одно имя, одно место и один раздел (вкладка).
// Экранов здесь нет: место (`AppSpot`) превращает в экран каркас (`AppNavigator`), цену — прайс, ролик — `shelf-<clip>`.
// Имена — по словарю приложения; на плитке то же слово, что в заголовке экрана за ней. Проверка — Tests/Search.

/// Вкладка страницы комнаты.
enum RoomPart: String, CaseIterable, Hashable, Sendable { case dims, design, estimate, works, photos }

/// Место приложения: всё, что открывают из поиска, «Всех функций» и «Дальше».
enum AppSpot: Hashable, Sendable {
    // Вкладки
    case tabHome, tabDesign, tabMoney, tabWorks
    // Обмер и комнаты
    case addRoom, scanRoom, planPhoto, roomBySize, drawRoom, outlineFloor, roomByPhotos, readyRoom, importRoom
    case houseOutside, houseFromRooms, wholeFlat, ruler, area, level, parcel
    // Дизайн
    case roomDesign, designPhoto, tryFinish, facade, pictures, materials, furniture, variants, ideas
    case studio, walk, movie, clientVideo, panorama, item3D, drawings, networks, openings, cad
    // Деньги
    case price, estimate, estimateDocs, houseEstimate, metalEstimate, designPrice, roomMaterials
    case shopping, barcode, stores, receipts, payments, spending, quoteCheck, comparePrices
    case calculators, countPhoto, priceSources, myCalculations, priceList, proposal
    // Работы
    case schedule, remarks, acceptance, comparePlan, reports, team, tasks, findMaster, diary, passport, checklists
    // Объект и профиль
    case objects, joinByCode, objectMap, repairPath, files, documents, send, example, allFunctions
    case nika, support, help, profile, credits, settings, notifications, myFiles, siri, privacy, about
    // Конкретное дело — из «Дальше» и из найденного
    case object(UUID)
    case room(UUID, RoomPart)
    case acceptRoom(UUID)
    case act(UUID)
    case remark(UUID)
    case report(UUID)
    case task(UUID)
    case work(UUID)
    case payment(UUID)
    case calculator(CalculationKind)

    /// Устойчивое имя: ключ строки списка и имя в журнале.
    var name: String {
        switch self {
        case .object(let id): return "object-\(id.uuidString)"
        case .room(let id, let part): return "room-\(id.uuidString)-\(part.rawValue)"
        case .acceptRoom(let id): return "accept-\(id.uuidString)"
        case .act(let id): return "act-\(id.uuidString)"
        case .remark(let id): return "remark-\(id.uuidString)"
        case .report(let id): return "report-\(id.uuidString)"
        case .task(let id): return "task-\(id.uuidString)"
        case .work(let id): return "work-\(id.uuidString)"
        case .payment(let id): return "payment-\(id.uuidString)"
        case .calculator(let kind): return "calculator-\(kind.rawValue)"
        default: return String(describing: self)
        }
    }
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
            case .works: return "Работы"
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
    /// Чья цена на метке: id витрины или «planPhoto»; nil — бесплатно.
    var price: String? = nil
    /// false — в «Всех функциях» не показываем (вкладки, настройки): находит только поиск.
    var listed = true
    /// Как это называют люди: фразы через запятую.
    let ru: String
    let en: String
    let es: String
    let zh: String

    var id: String { spot.name }
}

enum AppCatalog {
    /// Функции раздела — для «Всех функций».
    static func items(_ section: AppFunction.Section) -> [AppFunction] { all.filter { $0.section == section && $0.listed } }

    static func function(_ spot: AppSpot) -> AppFunction? { bySpot[spot] }

    private static let bySpot: [AppSpot: AppFunction] = Dictionary(all.map { ($0.spot, $0) }, uniquingKeysWith: { a, _ in a })

    /// Сюжеты ролика «Как это работает» (`HowToClip.steps`) по порядку: что открывает кнопка «Попробовать: …» под ним.
    static let howItWorks: [AppSpot] = [.scanRoom, .planPhoto, .drawRoom, .designPhoto, .studio, .walk, .houseOutside, .drawings]

    /// Порядок — как на полках вкладок: сначала частое.
    static let all: [AppFunction] = measure + design + money + works + more

    // MARK: Измерить

    private static let measure: [AppFunction] = [
        AppFunction(spot: .addRoom, section: .measure, title: "Добавить комнату", note: "камерой, по фото плана, размерами или рисунком",
                    clip: "scan", listed: false,
                    ru: "новая комната, ещё комната, добавить, начать, с чего начать, снять комнату",
                    en: "new room, add, start, get started", es: "nueva habitación, añadir, empezar", zh: "新房间, 添加, 开始"),
        AppFunction(spot: .scanRoom, section: .measure, title: "Скан комнаты", note: "камерой, 2 минуты", clip: "scan", showcase: "scan",
                    ru: "сканировать, отсканировать, скан, снять комнату, снять камерой, обмер, замер, обмерить квартиру, измерить комнату, план комнаты, лидар, датчик",
                    en: "scan, scan a room, lidar, measure a room, measure my flat, floor plan, survey",
                    es: "escanear, escanear habitación, lidar, medir habitación, medir el piso, plano",
                    zh: "扫描, 扫描房间, 测量房间, 量房, 平面图"),
        AppFunction(spot: .planPhoto, section: .measure, title: "План по фото", note: "с бумаги или картинки", clip: "planfoto", price: "planPhoto",
                    ru: "фото плана, план с фото, план бти, бти, план квартиры, сфотографировать план, загрузить план, план из pdf, распознать план, поэтажный план",
                    en: "photo of a plan, upload a floor plan, plan from pdf, blueprint photo",
                    es: "foto del plano, subir plano, plano desde pdf",
                    zh: "平面图照片, 上传平面图, 户型图"),
        AppFunction(spot: .roomBySize, section: .measure, title: "По размерам", note: "длина, ширина и высота", clip: "ruler",
                    ru: "ввести размеры, размеры вручную, вручную, комната по размерам, длина ширина высота, вписать размеры, без камеры, без лидара",
                    en: "enter dimensions, enter sizes, by hand, manual, length width height, without lidar",
                    es: "introducir medidas, a mano, manual, largo ancho alto, sin lidar",
                    zh: "输入尺寸, 手动, 长宽高"),
        AppFunction(spot: .drawRoom, section: .measure, title: "Нарисовать комнату", note: "пальцем на плане", clip: "draw",
                    ru: "нарисовать, нарисовать план, рисовать, начертить, начертить план, план пальцем, эскиз, планировка, план квартиры",
                    en: "draw, draw a plan, sketch, layout", es: "dibujar, dibujar plano, boceto, distribución", zh: "画图, 画平面图, 草图, 布局"),
        AppFunction(spot: .outlineFloor, section: .measure, title: "Обвести пол камерой", note: "подойдёт любой iPhone", clip: "photomeasure",
                    ru: "обвести пол, контур пола, обойти углы, обычный iphone, без лидара, без датчика, нет iphone pro",
                    en: "outline the floor, trace the floor, any iphone, without lidar, no iphone pro",
                    es: "contornear el suelo, trazar el suelo, cualquier iphone, sin lidar",
                    zh: "描出地面, 任何 iphone, 没有激光雷达"),
        AppFunction(spot: .roomByPhotos, section: .measure, title: "По фото комнаты", note: "размеры по нескольким снимкам", clip: "photomeasure",
                    showcase: "photoRoom", price: "photoRoom",
                    ru: "размеры по фото, комната по фото, обмер по фото, измерить по фото, без датчика",
                    en: "dimensions from photos, measure from photos, room from photos", es: "medidas por fotos, medir con fotos", zh: "照片测量, 按照片量尺寸"),
        AppFunction(spot: .readyRoom, section: .measure, title: "Готовая комната", note: "типовая, уже с мебелью", clip: "template",
                    ru: "готовые комнаты, шаблон, шаблоны, типовая планировка, типовая комната, кухня, спальня, гостиная, ванная, детская, санузел",
                    en: "ready room, template, typical layout, kitchen, bedroom, living room, bathroom",
                    es: "habitación lista, plantilla, cocina, dormitorio, salón, baño", zh: "现成房间, 模板, 厨房, 卧室, 客厅, 卫生间"),
        AppFunction(spot: .importRoom, section: .measure, title: "Из файла", note: "план в PDF, картинка или копия объекта", clip: "box",
                    ru: "загрузить файл, открыть файл, импорт, pdf, восстановить копию, восстановить объект",
                    en: "from a file, import, open file, pdf, restore backup", es: "desde archivo, importar, pdf, restaurar copia", zh: "从文件导入, 导入, 恢复备份"),
        AppFunction(spot: .houseOutside, section: .measure, title: "Дом снаружи", note: "макет с размерами стен и крыши", clip: "housescan",
                    showcase: "house", price: "house",
                    ru: "макет дома, скан дома, обойти дом, дом в 3d, 3d модель дома, крыша, площадь крыши, площадь фасада, дача, коттедж",
                    en: "house exterior, scan a house, walk around the house, house in 3d, roof area, cottage",
                    es: "casa por fuera, escanear casa, casa en 3d, superficie del tejado", zh: "房屋外观, 扫描房屋, 房屋三维, 屋顶面积"),
        AppFunction(spot: .houseFromRooms, section: .measure, title: "Дом из комнат", note: "комнаты и этажи — в один дом", clip: "house",
                    showcase: "houseRooms",
                    ru: "собрать дом, собрать комнаты, объединить комнаты, два этажа, второй этаж, этажи",
                    en: "assemble house, join rooms, two floors, second floor", es: "montar la casa, unir habitaciones, dos plantas", zh: "拼合房间, 两层, 二楼"),
        AppFunction(spot: .wholeFlat, section: .measure, title: "Квартира целиком", note: "все комнаты одним планом", clip: "apartment",
                    showcase: "apartment",
                    ru: "вся квартира, общий план, план квартиры, площадь квартиры, все комнаты",
                    en: "whole flat, whole apartment, full plan, all rooms, flat area", es: "piso completo, plano completo, todas las habitaciones", zh: "整套房, 整体平面图, 所有房间"),
        AppFunction(spot: .ruler, section: .measure, title: "Рулетка", note: "длина камерой", clip: "ruler", showcase: "ar",
                    ru: "измерить, замерить, померить, измерить длину, измерить стену, длина стены, расстояние, линейка, ar рулетка, метр",
                    en: "measure, measure length, distance, ar ruler, ruler", es: "medir, medir longitud, distancia, regla", zh: "测量, 测长度, 距离, 尺子"),
        AppFunction(spot: .area, section: .measure, title: "Площадь", note: "обвести пол или стену камерой", clip: "photomeasure",
                    ru: "площадь комнаты, площадь пола, площадь стены, квадратура, квадратные метры, сколько квадратов, измерить площадь",
                    en: "room area, floor area, wall area, square metres, square feet", es: "superficie, metros cuadrados, área del suelo", zh: "房间面积, 平方米"),
        AppFunction(spot: .level, section: .measure, title: "Уровень", note: "ровность стен: рейкой или камерой", clip: "shield",
                    ru: "ровность, ровность стен, ровность пола, кривые стены, неровный пол, перепад, завал, вертикаль, отклонение",
                    en: "level, flatness, uneven floor, crooked walls, level the floor", es: "nivel, planitud, suelo irregular, paredes torcidas", zh: "水平, 平整度, 地面不平, 墙歪"),
        AppFunction(spot: .parcel, section: .measure, title: "Участок", note: "границы и можно ли строить", clip: "facadesite", showcase: "parcel",
                    ru: "участок по егрн, егрн, кадастр, кадастровый номер, выписка, земля, границы участка, снт, можно ли строить",
                    en: "land plot, parcel, land registry, cadastre, can i build", es: "parcela, catastro, terreno, límites", zh: "地块, 地籍, 土地边界"),
    ]

    // MARK: Дизайн

    private static let design: [AppFunction] = [
        AppFunction(spot: .tabDesign, section: .design, title: "Дизайн", note: "как будет: комната в 3D, прогулка, материалы", clip: "dphoto", listed: false,
                    ru: "вкладка дизайн, дизайн интерьера, интерьер", en: "design tab, interior, interior design", es: "pestaña diseño, interior", zh: "设计标签, 室内设计"),
        AppFunction(spot: .roomDesign, section: .design, title: "Сделать дизайн", note: "стиль, мебель и материалы по вашему плану", clip: "magic",
                    showcase: "roomDesign", price: "roomDesign",
                    ru: "дизайн комнаты, дизайн квартиры, дизайн проект, дизайн по скану, подобрать стиль, выбрать стиль, расставить мебель, новый дизайн",
                    en: "design a room, room design, interior project, choose a style, arrange furniture", es: "diseñar habitación, proyecto de interior, elegir estilo", zh: "设计房间, 室内方案, 选择风格"),
        AppFunction(spot: .designPhoto, section: .design, title: "Дизайн по фото", note: "ваша комната в новом стиле", clip: "dphoto",
                    showcase: "design", price: "design",
                    ru: "комната в новом стиле, переделать комнату, как будет после ремонта, до и после, дизайн кухни, дизайн ванной, дизайн спальни, редизайн, стиль",
                    en: "restyle, redesign, new style, before and after, kitchen design, bathroom design", es: "rediseño, nuevo estilo, antes y después, diseño de cocina", zh: "改造, 新风格, 前后对比, 厨房设计"),
        AppFunction(spot: .tryFinish, section: .design, title: "Примерить отделку", note: "стены, пол и потолок на фото", clip: "finish", showcase: "finish",
                    ru: "примерка отделки, примерить обои, примерить плитку, примерить краску, материал на стене, плитка на моей стене, цвет стен, покрасить стены, поменять пол, цвет пола",
                    en: "try paint, try wallpaper, wall colour, wall color, floor colour, change the floor", es: "probar pintura, probar papel, color de paredes, cambiar suelo", zh: "试颜色, 墙面颜色, 换地板, 壁纸"),
        AppFunction(spot: .facade, section: .design, title: "Фасад дома", note: "дом и участок после стройки", clip: "facade", showcase: "facade", price: "facade",
                    ru: "фасад, фасад и участок, отделка фасада, цвет фасада, цвет забора, ландшафт, дом снаружи дизайн, внешний вид дома",
                    en: "facade, house front, facade colour, landscape, fence look", es: "fachada, color de fachada, paisaje, exterior", zh: "外立面, 房屋外观设计, 景观"),
        AppFunction(spot: .pictures, section: .design, title: "Готовые картинки", note: "все рендеры объекта", clip: "render",
                    ru: "рендер, рендеры, картинки, картинка, визуализация, визуализации, фотореализм, как будет, как станет, мои картинки",
                    en: "renders, render, pictures, visualisation, visualization, images", es: "renders, imágenes, visualización", zh: "渲染图, 图片, 效果图"),
        AppFunction(spot: .materials, section: .design, title: "Материалы", note: "ваша плитка, обои и мебель — в рендер", clip: "mats", showcase: "materials",
                    ru: "мои материалы, свои материалы, своя плитка, свои обои, текстура, каталог материалов, добавить материал, своя мебель, usdz, glb",
                    en: "my materials, own materials, texture, catalogue, catalog, own tiles", es: "mis materiales, textura, catálogo, azulejo propio", zh: "我的材料, 纹理, 材料目录"),
        AppFunction(spot: .furniture, section: .design, title: "Мебель", note: "каталог и подбор в магазинах", clip: "template",
                    ru: "диван, кровать, шкаф, стол, стул, кухонный гарнитур, купить мебель, где купить мебель, подобрать мебель, каталог мебели, встанет ли",
                    en: "sofa, bed, wardrobe, table, chair, buy furniture, will it fit", es: "sofá, cama, armario, mesa, silla, comprar muebles", zh: "沙发, 床, 衣柜, 桌子, 椅子, 买家具"),
        AppFunction(spot: .variants, section: .design, title: "Варианты", note: "сравнить дизайны комнат", clip: "variants",
                    ru: "варианты дизайна, сравнить варианты, сравнить дизайн, выбрать вариант, концепции",
                    en: "design options, compare designs, compare options, choose a variant", es: "comparar diseños, opciones de diseño, elegir variante", zh: "比较方案, 设计方案, 选择方案"),
        AppFunction(spot: .ideas, section: .design, title: "Идеи", note: "интерьеры и стили", clip: "magic",
                    ru: "идеи для ремонта, идеи для дома, вдохновение, примеры интерьеров, стили, скандинавский, лофт, современный, классика",
                    en: "inspiration, interiors, styles, scandinavian, loft, modern", es: "inspiración, interiores, estilos, escandinavo, loft", zh: "灵感, 室内风格, 北欧, 工业风, 现代"),
        AppFunction(spot: .studio, section: .design, title: "3D‑студия", note: "мебель, стены и отделка в 3D", clip: "studio", showcase: "studio",
                    ru: "студия, открыть в 3d, 3d, в 3d, комната в 3d, квартира в 3d, редактор, двигать мебель, перенести стену, планировщик, расставить мебель",
                    en: "3d studio, studio, open in 3d, editor, move furniture, move a wall, planner", es: "estudio 3d, abrir en 3d, editor, mover muebles", zh: "3d 工作室, 三维, 编辑器, 移动家具"),
        AppFunction(spot: .walk, section: .design, title: "Прогулка", note: "пройтись по дому как вживую", clip: "tour", showcase: "live360",
                    ru: "прогулка по дому, прогулка по квартире, пройтись, 3d тур, тур, виртуальный тур, фото 360, 360, внутри дома",
                    en: "walk, 3d tour, virtual tour, 360 photo, 360, walk through", es: "recorrido 3d, tour virtual, foto 360, paseo", zh: "三维漫游, 虚拟参观, 360 照片"),
        AppFunction(spot: .movie, section: .design, title: "Видеоролик прогулки", note: "фильм по дому с новым дизайном", clip: "reel", showcase: "walk", price: "walk",
                    ru: "видеоролик, видео, ролик, видео прогулки, фильм, снять видео, видео дома, показать семье",
                    en: "walkthrough video, video, film, movie of the house", es: "vídeo del recorrido, vídeo, película", zh: "漫游视频, 视频, 影片"),
        AppFunction(spot: .clientVideo, section: .design, title: "Видео для заказчика", note: "ролик с голосом и субтитрами", clip: "reel", showcase: "reel",
                    ru: "видео для клиента, ролик для клиента, рилс, reels, сторис, ролик для соцсетей, субтитры",
                    en: "client video, reels, stories, social media video, subtitles", es: "vídeo para el cliente, reels, redes sociales", zh: "客户视频, 短视频, 社交媒体"),
        AppFunction(spot: .panorama, section: .design, title: "Панорама", note: "снять комнату вокруг себя", clip: "tour",
                    ru: "панорама комнаты, снять вокруг, круговая съёмка, панорама 360, съёмка 360", en: "panorama of the room, shoot around, 360 capture", es: "panorámica de la habitación, foto alrededor", zh: "房间全景, 全景拍摄"),
        AppFunction(spot: .item3D, section: .design, title: "3D‑копия предмета", note: "мебель, куча песка, двор", clip: "photo3d", showcase: "photoScan",
                    ru: "предмет в 3d, скан предмета, скан участка, отсканировать мебель, 3d модель предмета, куча песка, объём кучи, двор, котлован",
                    en: "object in 3d, scan an object, 3d copy, pile volume, yard", es: "objeto en 3d, escanear objeto, copia 3d, volumen del montón", zh: "物体三维, 扫描物体, 沙堆体积"),
        AppFunction(spot: .drawings, section: .design, title: "Чертежи", note: "планы, развёртки и размеры для мастеров", clip: "draw",
                    ru: "чертёж, рабочие чертежи, чертежи для мастеров, развёртка, развёртки стен, план с размерами, альбом чертежей, листы а3, ар, проект дома, проект квартиры, экспликация",
                    en: "drawing, working drawings, elevations, plan with dimensions, a3 sheets", es: "plano, planos de obra, alzados, plano con medidas", zh: "图纸, 施工图, 立面图, 尺寸图"),
        AppFunction(spot: .networks, section: .design, title: "Электрика и трубы", note: "проводка, розетки, вода, отопление", clip: "calc", showcase: "engineering",
                    ru: "инженерные сети, сети, проводка, розетки, розетка, выключатель, щиток, щит, автомат, узо, кабель, трубы, вода, канализация, отопление, тёплый пол, вентиляция, сантехника, смеситель, унитаз, раковина, где сверлить, трассы, эом, вк, ов",
                    en: "wiring, electrics, electrical, sockets, outlets, switchboard, pipes, plumbing, water, sewage, heating, ventilation, faucet, where to drill",
                    es: "electricidad, cableado, enchufes, cuadro eléctrico, tuberías, fontanería, agua, calefacción, grifo, dónde taladrar",
                    zh: "水电, 电气, 布线, 插座, 配电箱, 水管, 给排水, 供暖, 通风, 水龙头, 哪里可以钻孔"),
        AppFunction(spot: .openings, section: .design, title: "Окна и двери", note: "типы, размеры и цены", clip: "blank",
                    ru: "окно, окна, дверь, двери, межкомнатные двери, входная дверь, пластиковые окна, подоконник, откосы окон, проёмы, замер окон",
                    en: "window, windows, door, doors, window sill, front door", es: "ventana, ventanas, puerta, puertas, alféizar", zh: "窗, 门, 窗台, 入户门"),
        AppFunction(spot: .cad, section: .design, title: "Для программ (CAD)", note: "DXF, IFC и 3D‑модель", clip: "send",
                    ru: "cad, dxf, dwg, ifc, step, usdz, автокад, архикад, ревит, скетчап, блендер, файл для проектировщика, 3d файл, раскрой, раскрой навеса, раскрой листов",
                    en: "cad, dxf, dwg, ifc, step, usdz, autocad, archicad, revit, sketchup, blender", es: "cad, dxf, dwg, ifc, step, autocad, archicad, revit, sketchup", zh: "cad, dxf, dwg, ifc, step, autocad, revit, sketchup"),
    ]

    // MARK: Деньги

    private static let money: [AppFunction] = [
        AppFunction(spot: .tabMoney, section: .money, title: "Деньги", note: "сколько потрачено и что платить", clip: "pay", listed: false,
                    ru: "вкладка деньги, финансы, расходы", en: "money tab, finances", es: "pestaña dinero, finanzas", zh: "财务标签, 资金"),
        AppFunction(spot: .price, section: .money, title: "Сколько стоит ремонт", note: "сумма «от и до» за две минуты", clip: "apartment", showcase: "fullEstimate",
                    ru: "сколько стоит, стоимость ремонта, стоимость, цена ремонта, цена, цена за метр, посчитать ремонт, посчитать стоимость, рассчитать ремонт, смета по площади, типовая смета, сколько денег нужно, ремонт квартиры цена, ремонт под ключ",
                    en: "how much does renovation cost, how much, renovation cost, repair cost, price per metre, cost calculator, rough estimate",
                    es: "cuánto cuesta la reforma, cuánto cuesta, coste de la reforma, precio por metro, presupuesto aproximado",
                    zh: "装修多少钱, 多少钱, 装修费用, 每平方米价格, 粗略预算"),
        AppFunction(spot: .estimate, section: .money, title: "Смета", note: "работы и материалы по комнатам", clip: "smeta",
                    ru: "смета квартиры, смета объекта, позиции сметы, работы и материалы, посчитать смету, составить смету, сделать смету, таблица сметы, расценки",
                    en: "estimate, bill of quantities, labour and materials, calculate the estimate, make an estimate", es: "presupuesto del piso, partidas, mano de obra y materiales, calcular presupuesto", zh: "工程量清单, 人工和材料, 计算预算"),
        AppFunction(spot: .estimateDocs, section: .money, title: "Смета по документам", note: "чертежи, задание или Excel", clip: "docs", showcase: "docs", price: "docs",
                    ru: "смета по чертежам, смета из pdf, смета из excel, тз, техническое задание, загрузить чертежи, посчитать по проекту, ведомость, объёмы работ",
                    en: "estimate from drawings, estimate from pdf, estimate from excel, upload drawings, specification", es: "presupuesto desde planos, desde pdf, desde excel, subir planos", zh: "按图纸做预算, 按 pdf 做预算, 上传图纸"),
        AppFunction(spot: .houseEstimate, section: .money, title: "Смета дома", note: "фундамент, стены, кровля и фасад", clip: "house", showcase: "houseEstimate",
                    ru: "построить дом, сколько стоит построить дом, стоимость дома, дом под ключ, строительство дома, фундамент дома, коробка дома",
                    en: "house estimate, build a house, cost to build a house, turnkey house", es: "construir una casa, coste de construir, casa llave en mano", zh: "建房预算, 建房子多少钱, 交钥匙房屋"),
        AppFunction(spot: .metalEstimate, section: .money, title: "Навес, ангар, забор", note: "металлоконструкции по размерам", clip: "metal", showcase: "metal",
                    ru: "навес, ангар, забор, склад, каркас, металлоконструкции, металл, навес для машины, сколько стоит забор, сколько стоит навес, ворота, калитка",
                    en: "canopy, carport, hangar, fence, metal frame, gate", es: "pérgola, hangar, valla, estructura metálica, portón", zh: "雨棚, 车棚, 厂房, 围栏, 钢结构"),
        AppFunction(spot: .roomMaterials, section: .money, title: "Материалы комнаты", note: "сколько купить плитки, клея и краски", clip: "tiles", showcase: "roomMaterials",
                    ru: "сколько купить, расход материалов, материалы на комнату, сколько плитки, сколько краски, сколько клея, посчитать материалы, расчёт материалов",
                    en: "how much to buy, materials for a room, how many tiles, how much paint, material quantities", es: "cuánto comprar, materiales para la habitación, cuántos azulejos, cuánta pintura", zh: "买多少, 房间材料, 多少瓷砖, 多少涂料"),
        AppFunction(spot: .designPrice, section: .money, title: "Цена этого дизайна", note: "по магазинам и мастерам города", clip: "smeta", showcase: "market", price: "market",
                    ru: "сколько стоит дизайн, сколько стоит этот дизайн, цены дизайн проекта, стоимость дизайна, рыночные цены, цены магазинов",
                    en: "price of this design, design cost, market prices", es: "precio de este diseño, precios de mercado", zh: "这个设计多少钱, 市场价格"),
        AppFunction(spot: .shopping, section: .money, title: "Закупка", note: "что купить и что уже куплено", clip: "cart", showcase: "purchase",
                    ru: "список покупок, список закупки, покупки, купить, купить материалы, краска, плитка, обои, сухие смеси, что купить, куплено, заказать материалы, доставка",
                    en: "shopping list, shopping, buy materials, what to buy, bought, delivery", es: "lista de compras, comprar materiales, qué comprar, entrega", zh: "购物清单, 买材料, 买什么, 送货"),
        AppFunction(spot: .barcode, section: .money, title: "Штрихкод", note: "отметить покупку в магазине", clip: "bag",
                    ru: "штрих код, сканер штрихкода, сканировать товар, код товара", en: "barcode, barcode scanner, scan a product", es: "código de barras, escanear producto", zh: "条形码, 扫描商品"),
        AppFunction(spot: .stores, section: .money, title: "Магазины рядом", note: "на карте, с маршрутом", clip: "bag",
                    ru: "магазин, строительный магазин, где купить, леруа, магазин плитки, магазин сантехники, на карте, маршрут",
                    en: "stores nearby, hardware store, where to buy, on the map", es: "tiendas cerca, ferretería, dónde comprar", zh: "附近商店, 建材店, 哪里买"),
        AppFunction(spot: .receipts, section: .money, title: "Чеки", note: "сумма сама попадёт в траты", clip: "receipt", showcase: "receipt", price: "receipt",
                    ru: "чек, фото чека, снять чек, сканировать чек, кассовый чек, qr чека, чек в бюджет", en: "receipt, scan a receipt, receipt photo, qr receipt", es: "tique, recibo, escanear ticket, foto del ticket", zh: "小票, 扫描小票, 发票"),
        AppFunction(spot: .payments, section: .money, title: "Платежи", note: "кому, сколько и когда", clip: "pay",
                    ru: "платёж, оплата, оплаты, оплатить, заплатить, оплата мастеру, оплата бригаде, заплатить бригаде, аванс, график платежей, платежи по договору, рассчитаться",
                    en: "payment, pay, pay the crew, pay the contractor, advance, payment schedule", es: "pago, pagar, pagar al profesional, anticipo, calendario de pagos", zh: "付款, 支付, 给师傅付款, 预付款, 付款计划"),
        AppFunction(spot: .spending, section: .money, title: "На что ушло", note: "статьи, траты и остаток", clip: "receipt",
                    ru: "траты, трата, расходы, потрачено, сколько потратил, записать трату, добавить трату, бюджет, мой бюджет, перерасход, остаток, статьи",
                    en: "spending, expenses, spent, add an expense, budget, over budget, balance", es: "gastos, gastado, añadir gasto, presupuesto máximo, saldo", zh: "支出, 花费, 记一笔, 预算上限, 超支"),
        AppFunction(spot: .quoteCheck, section: .money, title: "Проверить смету мастера", note: "где завышено и что забыли", clip: "quotecheck",
                    showcase: "quoteCheck", price: "quoteCheck",
                    ru: "проверка сметы, проверить смету, смета подрядчика, смета бригады, смета от мастера, завышена, переплата, не обманывают ли, дорого ли, сверить цены",
                    en: "check a quote, contractor quote, is it overpriced, check the estimate, overpaying", es: "revisar presupuesto, presupuesto del contratista, sobreprecio", zh: "检查报价, 承包商报价, 是否报高价"),
        AppFunction(spot: .comparePrices, section: .money, title: "Сравнить цены мастеров", note: "разошлём и сведём в таблицу", clip: "bag",
                    ru: "тендер, тендеры, сравнить цены, сравнить бригады, предложения мастеров, выбрать подрядчика, выбрать бригаду, запросить цены",
                    en: "tender, tenders, compare prices, compare contractors, choose a contractor, request quotes", es: "licitación, comparar precios, comparar profesionales, pedir ofertas", zh: "招标, 比价, 比较承包商, 询价"),
        AppFunction(spot: .calculators, section: .money, title: "Калькуляторы", note: "плитка, краска, бетон", clip: "calc", showcase: "calculators",
                    ru: "калькулятор, расчёт, расчёты, посчитать, рассчитать, сколько нужно, расход", en: "calculator, calculate, how much is needed", es: "calculadora, calcular, cuánto hace falta", zh: "计算器, 计算, 需要多少"),
        AppFunction(spot: .countPhoto, section: .money, title: "Посчитать штуки по фото", note: "трубы, доски, арматура", clip: "count", showcase: "count", price: "count",
                    ru: "счёт по фото, счёт штук, посчитать трубы, посчитать доски, посчитать арматуру, сколько штук, сколько в пачке",
                    en: "count from photo, count pipes, count boards, count rebar, how many pieces", es: "contar por foto, contar tubos, contar tablas, cuántas piezas", zh: "照片计数, 数管子, 数木板, 多少根"),
        AppFunction(spot: .priceSources, section: .money, title: "Откуда цены", note: "город, источники и дата", clip: "docs",
                    ru: "источники цен, цены города, цены моего города, откуда берутся цены, рынок, обновить цены, прайс города",
                    en: "price sources, where prices come from, city prices, update prices", es: "fuentes de precios, precios de la ciudad", zh: "价格来源, 城市价格"),
        AppFunction(spot: .myCalculations, section: .money, title: "Мои расчёты", note: "всё, что вы посчитали", clip: "archive",
                    ru: "сохранённые расчёты, история расчётов, прошлые расчёты, мои сметы, сохранённые сметы", en: "saved calculations, calculation history, my estimates", es: "cálculos guardados, historial de cálculos", zh: "已保存的计算, 计算历史"),
        AppFunction(spot: .priceList, section: .money, title: "Прайс работ", note: "расценки и ваши цены", clip: "smeta",
                    ru: "прайс, расценки, цены на работы, свои цены, стоимость работ, сколько берут мастера", en: "price list, labour rates, own prices, work prices", es: "lista de precios, tarifas, precios propios", zh: "价目表, 人工价格, 自定义价格"),
        AppFunction(spot: .proposal, section: .money, title: "Предложение заказчику", note: "смета с вашими реквизитами, PDF", clip: "send",
                    ru: "кп, коммерческое предложение, предложение клиенту, оферта, смета для заказчика, счёт заказчику", en: "proposal, commercial offer, quote for a client", es: "oferta comercial, propuesta al cliente", zh: "商业报价, 给客户的报价"),
    ]

    // MARK: Работы

    private static let works: [AppFunction] = [
        AppFunction(spot: .tabWorks, section: .works, title: "Работы", note: "кто и когда", clip: "cal", listed: false,
                    ru: "вкладка работы, ремонт идёт, сегодня на объекте, ждёт вас, кто сегодня работает", en: "works tab, today on site, waiting for you", es: "pestaña trabajos, hoy en obra", zh: "施工标签, 今天在工地"),
        AppFunction(spot: .schedule, section: .works, title: "График", note: "сроки и порядок работ", clip: "cal",
                    ru: "график работ, план работ, сроки, сроки ремонта, календарь, расписание, порядок работ, сколько займёт ремонт, когда закончат",
                    en: "work schedule, timeline, deadlines, calendar, how long will it take", es: "calendario de obra, plazos, cuánto durará", zh: "施工进度, 工期, 日历, 要多久"),
        AppFunction(spot: .remarks, section: .works, title: "Замечания", note: "что исправить: фото, место и срок", clip: "remarks",
                    ru: "замечание, дефект, дефекты, недочёты, недоделки, что исправить, исправить, брак, косяк, трещина, скол, царапина, переделать, плохо сделали",
                    en: "remark, defect, defects, crack, scratch, snag list, what to fix, bad work", es: "defecto, defectos, grieta, arañazo, qué corregir, mal hecho", zh: "缺陷, 裂缝, 划痕, 需要整改, 返工"),
        AppFunction(spot: .acceptance, section: .works, title: "Приёмка", note: "проверьте работу и подпишите акт", clip: "shield",
                    showcase: "acceptance", price: "acceptance",
                    ru: "приёмка работ, принять работу, принять ремонт, принять квартиру, проверить работу, проверить качество, подписать акт, акт, акт приёмки, акт выполненных работ, строительные нормы, сп, снип, чек лист, чек листы, чеклист, контроль, что проверить, перед стартом",
                    en: "acceptance, accept the work, check the work, sign the act, sign off, acceptance certificate, building standards, checklist, what to check", es: "aceptar la obra, revisar el trabajo, firmar el acta, acta de recepción, normas, lista de control, qué comprobar", zh: "验收工程, 检查质量, 签验收单, 验收单, 建筑规范, 检查清单, 检查什么"),
        AppFunction(spot: .comparePlan, section: .works, title: "Сверить с планом", note: "где стены ушли от проекта", clip: "scan", showcase: "lidarAcceptance",
                    ru: "сверка, сравнить с планом, сравнить с проектом, отклонения от проекта, скан после ремонта, приёмка по скану",
                    en: "compare with the plan, as built, deviations, scan after renovation", es: "comparar con el plano, desviaciones, escaneo tras la reforma", zh: "与平面图对比, 偏差, 装修后扫描"),
        AppFunction(spot: .reports, section: .works, title: "Отчёты", note: "что сделали за день", clip: "photo",
                    ru: "отчёт, отчёт за день, отчёт мастера, фотоотчёт, что сделали сегодня", en: "report, daily report, photo report", es: "informe, informe diario, informe con fotos", zh: "日报, 照片报告"),
        AppFunction(spot: .team, section: .works, title: "Команда", note: "мастера, семья и доступ", clip: "team",
                    ru: "бригада, прораб, участники, семья, муж, жена, доступ, дать доступ, совместный доступ, пригласить, позвать мастера, поделиться объектом, код приглашения, роли",
                    en: "crew, foreman, members, family, access, share access, invite, invite a contractor", es: "cuadrilla, miembros, familia, acceso, invitar, compartir obra", zh: "施工队, 工头, 成员, 家人, 权限, 邀请"),
        AppFunction(spot: .tasks, section: .works, title: "Задачи", note: "дела и кто отвечает", clip: "hammer",
                    ru: "задача, дела, список дел, поручить, поставить задачу, новая задача, напомнить, напоминание, что сделать",
                    en: "task, to do, to do list, assign, new task, reminder", es: "tarea, pendientes, asignar, nueva tarea, recordatorio", zh: "待办, 新任务, 分配, 提醒"),
        AppFunction(spot: .findMaster, section: .works, title: "Найти мастера", note: "контакты и вызов", clip: "crew",
                    ru: "мастер, мастера, найти бригаду, вызвать мастера, позвонить мастеру, телефон мастера, мои мастера, контакты, электрик, сантехник, плиточник, маляр, штукатур, отделочник, ремонтная бригада, муж на час",
                    en: "find a contractor, call a master, contacts, electrician, plumber, tiler, painter, plasterer, handyman",
                    es: "buscar profesional, llamar, contactos, electricista, fontanero, alicatador, pintor", zh: "找施工队, 电工, 水管工, 瓦工, 油漆工, 联系人"),
        AppFunction(spot: .diary, section: .works, title: "Дневник и фото", note: "что решили, трубы и провода до отделки", clip: "photo",
                    ru: "дневник, журнал, журнал решений, заметка, заметки, фото работ, фото дневник, скрытые работы, фото до и после, договорённости",
                    en: "diary, journal, decisions, notes, progress photos, hidden works", es: "diario, notas, decisiones, fotos de obra, trabajos ocultos", zh: "日志, 笔记, 决定, 施工照片, 隐蔽工程"),
        AppFunction(spot: .passport, section: .works, title: "Паспорт объекта", note: "адрес, площадь, погода и копия", clip: "passport",
                    ru: "паспорт, данные объекта, адрес объекта, адрес, этаж, гарантия, гарантии, погода, отчёт по объекту, копия объекта, резервная копия объекта",
                    en: "project profile, address, floor, warranty, weather, object report, backup", es: "ficha, dirección, planta, garantía, tiempo, copia de seguridad", zh: "地址, 楼层, 保修, 天气, 项目报告, 备份"),
    ]

    // MARK: Ещё

    private static let more: [AppFunction] = [
        AppFunction(spot: .files, section: .more, title: "Фото и файлы", note: "всё снятое и сохранённое", clip: "photo",
                    ru: "фото, фотографии, файлы, добавить фото, галерея, снимки, фото объекта, альбом", en: "photos, files, add a photo, gallery", es: "fotos, archivos, añadir foto, galería", zh: "照片, 文件, 添加照片, 相册"),
        AppFunction(spot: .documents, section: .more, title: "Документы", note: "акты, сметы, договоры, чертежи", clip: "docs",
                    ru: "документ, договор, договоры, акты, бумаги, pdf, акт скрытых работ, подряд", en: "documents, contract, contracts, papers, pdf", es: "documentos, contrato, contratos, pdf", zh: "合同, 文件资料, pdf"),
        AppFunction(spot: .send, section: .more, title: "Отправить файлы", note: "мастеру, заказчику или себе", clip: "send",
                    ru: "отправить, отправить мастеру, поделиться, экспорт, выгрузить, выгрузка, скачать, распечатать, печать, ссылка мастеру, сохранить pdf, отправить смету",
                    en: "send, share, export, download, print, link for the contractor, save as pdf", es: "enviar, compartir, exportar, descargar, imprimir, enlace", zh: "发送, 分享, 导出, 下载, 打印, 链接"),
        AppFunction(spot: .objects, section: .more, title: "Мои объекты", note: "переключить, назвать, в архив", clip: "house",
                    ru: "объект, объекты, мой объект, проекты, новый объект, другая квартира, переключить объект, переименовать, архив, удалить объект, дублировать, дача, без объекта",
                    en: "projects, new project, switch project, rename, archive, delete project, duplicate, objects", es: "proyectos, nuevo proyecto, obras, nueva obra, cambiar, renombrar, archivo, eliminar proyecto", zh: "项目, 新项目, 切换, 重命名, 归档, 删除项目"),
        AppFunction(spot: .joinByCode, section: .more, title: "Открыть по коду", note: "если вас пригласили", clip: "team",
                    ru: "код, ввести код, код объекта, пригласили, меня пригласили, присоединиться, войти по коду, чужой объект", en: "code, enter code, invited, join", es: "código, introducir código, me han invitado, unirse", zh: "代码, 输入代码, 受邀, 加入"),
        AppFunction(spot: .objectMap, section: .more, title: "Макет объекта", note: "вся квартира на одном макете", clip: "apartment",
                    ru: "макет, макет квартиры, макет во весь экран, план 2d, вся квартира в 3d, комнаты на макете", en: "model, flat model, 2d plan, whole flat in 3d", es: "maqueta, maqueta del piso, plano 2d", zh: "模型, 户型模型, 二维平面"),
        AppFunction(spot: .repairPath, section: .more, title: "Путь ремонта", note: "шесть этапов и где вы сейчас", clip: "roller", showcase: "project",
                    ru: "этап, этапы, этапы ремонта, путь, порядок ремонта, что дальше, готовность, с чего начать ремонт, план ремонта",
                    en: "stages, renovation stages, what is next, progress, where to start", es: "etapas, etapas de la reforma, qué sigue, por dónde empezar", zh: "阶段, 装修阶段, 下一步, 从哪里开始"),
        AppFunction(spot: .nika, section: .more, title: "Ника", note: "спросить или попросить голосом", clip: "nika", showcase: "helper",
                    ru: "помощник, голосовой помощник, спросить, спросить нику, голос, поговорить, ии, искусственный интеллект, сказать голосом, микрофон",
                    en: "assistant, voice assistant, ask, voice, talk, ai", es: "asistente, asistente de voz, preguntar, voz, ia", zh: "助手, 语音助手, 提问, 语音"),
        AppFunction(spot: .support, section: .more, title: "Написать нам", note: "отвечает человек", clip: "voice",
                    ru: "поддержка, оператор, написать оператору, написать нам, связаться, чат, не работает, ошибка, жалоба, вернуть деньги, возврат, живой человек, служба поддержки",
                    en: "support, operator, chat, not working, error, refund, complaint", es: "soporte, operador, contactar, no funciona, error, reembolso", zh: "客服, 人工, 联系我们, 不工作, 错误, 退款"),
        AppFunction(spot: .help, section: .more, title: "Помощь и видеоуроки", note: "как пользоваться", clip: "magic",
                    ru: "помощь, инструкция, инструкции, как пользоваться, видеоуроки, обучение, частые вопросы, вопрос, подсказки, как это работает",
                    en: "help, instructions, how to use, tutorials, faq, how it works", es: "ayuda, instrucciones, cómo usar, tutoriales, preguntas frecuentes", zh: "帮助, 说明, 如何使用, 教程, 常见问题"),
        AppFunction(spot: .example, section: .more, title: "Пример: Дом в соснах", note: "готовый объект, можно всё нажимать", clip: "house",
                    ru: "пример, демо, образец, дом в соснах, посмотреть пример, попробовать", en: "example, demo, sample, pine house, try it", es: "ejemplo, demo, muestra, casa en los pinos", zh: "示例, 演示, 松林之家"),
        AppFunction(spot: .siri, section: .more, title: "Siri и виджеты", note: "траты и задачи голосом", clip: "voice", showcase: "siri",
                    ru: "сири, виджет, виджеты, быстрые команды, экран блокировки, привет сири", en: "siri, widget, widgets, shortcuts, lock screen", es: "siri, widget, widgets, atajos, pantalla bloqueada", zh: "siri, 小组件, 快捷指令, 锁屏"),
        AppFunction(spot: .profile, section: .more, title: "Профиль", note: "имя, реквизиты и настройки", listed: false,
                    ru: "аккаунт, личный кабинет, моё имя, реквизиты, компания, логотип, инн, учётная запись", en: "account, my name, company details, logo", es: "cuenta, mi nombre, datos de empresa, logotipo", zh: "账户, 我的名字, 公司信息, 标志"),
        AppFunction(spot: .credits, section: .more, title: "Кредиты", note: "остаток, пакеты и все цены", listed: false,
                    ru: "кредит, баланс, пополнить, пополнить баланс, купить кредиты, пакеты, подписка, тариф, тарифы, цены функций, история кредитов, на что ушли кредиты, восстановить покупки, оплата приложения, оплаченные",
                    en: "credits, balance, top up, buy credits, subscription, plans, pricing, restore purchases", es: "créditos, saldo, recargar, comprar créditos, suscripción, tarifas, restaurar compras", zh: "点数, 余额, 充值, 购买点数, 订阅, 套餐, 恢复购买"),
        AppFunction(spot: .settings, section: .more, title: "Настройки", note: "город, единицы, оформление, голос", listed: false,
                    ru: "настройка, город, сменить город, выбрать город, единицы, метры, футы, оформление, тема, тёмная тема, крупный текст, шрифт, язык, голос ники",
                    en: "settings, city, units, metres, feet, theme, dark mode, large text, language", es: "ajustes, ciudad, unidades, metros, pies, tema, modo oscuro, texto grande, idioma", zh: "设置, 城市, 单位, 米, 英尺, 主题, 深色模式, 大字体, 语言"),
        AppFunction(spot: .notifications, section: .more, title: "Уведомления", note: "о чём напоминать", listed: false,
                    ru: "уведомление, напоминания, пуш, пуши, выключить уведомления", en: "notifications, reminders, push", es: "notificaciones, recordatorios, avisos", zh: "通知, 提醒, 推送"),
        AppFunction(spot: .myFiles, section: .more, title: "Мои файлы", note: "рендеры, ролики и проверки", clip: "archive", listed: false,
                    ru: "сохранённое, сохранённые, скачанное, мои рендеры, мои ролики, оплаченные файлы, история файлов", en: "my files, saved, downloads, my renders, my videos", es: "mis archivos, guardado, descargas, mis renders", zh: "我的文件, 已保存, 下载"),
        AppFunction(spot: .privacy, section: .more, title: "Данные и аккаунт", note: "согласие, копия и удаление", listed: false,
                    ru: "удалить данные, удалить аккаунт, конфиденциальность, персональные данные, согласие, выключить ии, отключить ии, безопасность",
                    en: "delete data, delete account, privacy, consent, turn off ai", es: "eliminar datos, eliminar cuenta, privacidad, consentimiento, desactivar ia", zh: "删除数据, 删除账户, 隐私, 同意, 关闭 ai"),
        AppFunction(spot: .about, section: .more, title: "О приложении", note: "версия и документы", listed: false,
                    ru: "версия, о программе, политика, лицензия, условия", en: "about, version, terms, licence, license", es: "acerca de, versión, condiciones, licencia", zh: "关于, 版本, 条款, 许可"),
        AppFunction(spot: .allFunctions, section: .more, title: "Все функции", note: "с ценами и роликами", listed: false,
                    ru: "что умеет, что умеет приложение, возможности, каталог функций, список функций, что можно", en: "all features, what can it do, features, catalogue", es: "todas las funciones, qué puede hacer", zh: "全部功能, 能做什么"),
        AppFunction(spot: .tabHome, section: .more, title: "Дом", note: "ваш объект и что дальше", listed: false,
                    ru: "главная, домой, начало, на главную, стартовый экран", en: "home, main screen, start", es: "inicio, pantalla principal", zh: "主页, 首页"),
    ]
}
