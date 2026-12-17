import SwiftUI
import SceneKit
import AVFoundation
import CoreMotion
import ImageIO
import CoreImage

// MARK: - Живая витрина: функции приложения лентой на весь экран — живой результат, «зачем», «Попробовать»,
// «Как это работает» (видео‑инструкции Veo). Гибрид «шаги + витрина»: у каждого из 4 шагов проекта — своя лента.
// Видео, фото и панорама — с сервера, кэшируются на iPhone.

/// Медиа витрины: ролики Veo (H.264, 720p), превью‑кадры, фото и панорама. Скачиваются один раз в Caches;
/// картинки уменьшаются под экран (ImageIO) и держатся в NSCache — память не растёт от листания.
enum ShowcaseMedia {
    static let base = URL(string: "https://ai.45-157-118-220.sslip.io/demo-uHqwLHvJBfzL/showcase/")!

    static var folder: URL {
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Showcase", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func local(_ name: String) -> URL? {
        // Кадры и ролик «Дома в соснах» лежат в самом приложении — работают без сети.
        // Обложка кино‑тура — первый кадр гостиной‑кухни.
        let file = name == "demo-walk.jpg" ? "demo-apt-2.jpg" : name
        if file.hasPrefix("demo-"),
           let bundled = Bundle.main.url(forResource: (file as NSString).deletingPathExtension, withExtension: (file as NSString).pathExtension) {
            return bundled
        }
        let url = folder.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Файл с iPhone, если уже скачан; иначе — потоком с сервера.
    static func url(_ name: String) -> URL { local(name) ?? base.appendingPathComponent(name) }

    /// Скачать заранее (тихо, в фоне): следующая карточка откроется мгновенно и без сети.
    static func prefetch(_ names: [String]) {
        let missing = names.filter { local($0) == nil }
        guard !missing.isEmpty else { return }
        Task.detached(priority: .utility) {
            for name in missing { _ = await download(name) }
        }
    }

    /// Файл на iPhone: уже скачанный или скачать сейчас.
    @discardableResult static func download(_ name: String) async -> URL? {
        if let url = local(name) { return url }
        guard let (tmp, response) = try? await URLSession.shared.download(from: base.appendingPathComponent(name)),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        if local(name) == nil { try? FileManager.default.moveItem(at: tmp, to: folder.appendingPathComponent(name)) }
        return local(name)
    }

    private static let images: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 96 * 1024 * 1024
        return cache
    }()

    /// Уже скачанная картинка, уменьшенная до `maxPixel` по длинной стороне.
    static func cachedImage(_ name: String, maxPixel: Int = 1600) -> UIImage? {
        // «asset:Имя» — картинка из каталога приложения (например, рендер «Дом в соснах»), без сети.
        if name.hasPrefix(assetPrefix) { return UIImage(named: String(name.dropFirst(assetPrefix.count))) }
        let key = "\(name)@\(maxPixel)" as NSString
        if let image = images.object(forKey: key) { return image }
        guard let url = local(name), let image = downsample(url, maxPixel: maxPixel) else { return nil }
        images.setObject(image, forKey: key, cost: Int(image.size.width * image.size.height) * 4)
        return image
    }

    static let assetPrefix = "asset:"

    static func image(_ name: String, maxPixel: Int = 1600) async -> UIImage? {
        if let image = cachedImage(name, maxPixel: maxPixel) { return image }
        if name.hasPrefix(assetPrefix) { return nil }
        guard await download(name) != nil else { return nil }
        return cachedImage(name, maxPixel: maxPixel)
    }

    /// Размытая копия — фон под рендером (считается один раз, а не на каждом кадре).
    static func blurred(_ image: UIImage, radius: Double = 14) -> UIImage? {
        guard let input = CIImage(image: image) else { return nil }
        let small = input.transformed(by: CGAffineTransform(scaleX: 0.25, y: 0.25))
        let output = small.clampedToExtent().applyingGaussianBlur(sigma: radius).cropped(to: small.extent)
        guard let cg = CIContext().createCGImage(output, from: small.extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    private static func downsample(_ url: URL, maxPixel: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: maxPixel]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}

/// Шаги проекта — основа интерфейса: Обмер → Дизайн → Смета → Проект.
enum ShowcaseStep: String, CaseIterable, Identifiable, Hashable {
    case measure, design, smeta, object
    var id: String { rawValue }
    var number: Int { (Self.allCases.firstIndex(of: self) ?? 0) + 1 }
    var title: String {
        switch self {
        case .measure: return "Обмер"
        case .design: return "Дизайн"
        case .smeta: return "Смета"
        case .object: return "Проект"
        }
    }
    var lead: String {
        switch self {
        case .measure: return "Точные размеры — камерой iPhone"
        case .design: return "Увидеть ремонт до начала работ"
        case .smeta: return "Сколько стоит — по ценам города"
        case .object: return "Бюджет, закупка, приёмка"
        }
    }
    /// Живой фон карточки шага (ролик Veo).
    var video: String {
        switch self {
        case .measure: return "v-scan-room"
        case .design: return "demo-walk"
        case .smeta: return "v-blueprints"
        case .object: return "v-acceptance"
        }
    }
    var items: [ShowcaseItem] { ShowcaseItem.all.filter { $0.step == self } }
}

struct ShowcaseItem: Identifiable, Hashable {
    /// `pines` — реалистичный рендер демо‑проекта «Дом в соснах» (вшит в приложение).
    enum Visual: Hashable { case video(String), photo(String), beforeAfter, pano, house3D, studio3D, pines }
    enum Filter: String, CaseIterable, Identifiable {
        case all, repair, house, smeta, check
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: return "Всё"
            case .repair: return "Ремонт"
            case .house: return "Дом"
            case .smeta: return "Смета"
            case .check: return "Проверка"
            }
        }
    }
    let id: String
    let step: ShowcaseStep
    /// Название функции («Скан комнаты»); над заголовком карточки — им же, прописными.
    let name: String
    let title: String
    let why: String
    let visual: Visual
    let filter: Filter
    let tryTitle: String
    /// Видео‑инструкция (вертикальный ролик Veo) и три шага «как это работает».
    let howto: String
    let steps: [String]
    var tag: String? = nil

    var kicker: String { name.tr.uppercased() }

    /// Превью для списка «Все функции».
    var poster: String {
        switch visual {
        case .video(let file), .photo(let file): return file + ".jpg"
        case .beforeAfter: return "finish-demo-after.jpg"
        case .pano: return "pano-thumb.jpg"
        case .studio3D: return "studio-select.jpg"
        case .house3D, .pines: return ShowcaseMedia.assetPrefix + "DemoPinesHero"
        }
    }

    /// Что нужно карточке в ленте — подкачивается заранее, пока смотрят предыдущую.
    var files: [String] {
        switch visual {
        case .video(let file): return [file + ".jpg", file + ".mp4"]
        case .photo(let file): return [file + ".jpg"]
        case .pano: return ["pano-living.jpg"]
        case .beforeAfter, .studio3D, .house3D, .pines: return []
        }
    }

    static let all: [ShowcaseItem] = [
        // 1. Обмер
        ShowcaseItem(id: "scan", step: .measure, name: "Скан комнаты", title: "Точный план комнаты — за минуту",
                     why: "Стены, окна и двери с размерами — основа дизайна, сметы и чертежей", visual: .video("v-scan-room"), filter: .repair,
                     tryTitle: "Сканировать комнату", howto: "v-scan-room",
                     steps: ["Обойдите комнату с iPhone Pro", "Окна и двери найдутся сами", "Проверьте план — размер можно поправить"], tag: "iPhone Pro"),
        ShowcaseItem(id: "photoRoom", step: .measure, name: "Размеры по фото", title: "Нет iPhone Pro? Размеры по фото",
                     why: "Комната по нескольким фото — дальше материалы, цены и визуализация", visual: .photo("scan-room"), filter: .repair,
                     tryTitle: "Снять комнату", howto: "v-scan-room",
                     steps: ["Снимите комнату с углов", "ИИ найдёт стены и проёмы", "Поправьте размер одной стены"]),
        ShowcaseItem(id: "house", step: .measure, name: "Макет дома снаружи", title: "Дом в 3D — с размерами стен и крыши",
                     why: "Площади фасадов и кровли для сметы — без рулетки и лестниц", visual: .house3D, filter: .house,
                     tryTitle: "Обойти дом", howto: "v-house-walk",
                     steps: ["Обойдите дом в 4–8 м от стен", "Второй круг — крыша и фронтоны", "Через 2 минуты — 3D‑макет и площади"]),
        ShowcaseItem(id: "ar", step: .measure, name: "AR‑рулетка", title: "Длины и площади — камерой",
                     why: "Измерить комнату, проём или участок без рулетки", visual: .photo("tape"), filter: .repair,
                     tryTitle: "Открыть рулетку", howto: "v-scan-room",
                     steps: ["Поведите телефоном по полу", "Ставьте точки «+»", "Размер — сразу в калькулятор"], tag: "бесплатно"),
        ShowcaseItem(id: "photoScan", step: .measure, name: "Скан предметов и участка", title: "3D‑копия предмета, кучи или двора",
                     why: "Объём кучи песка и цена вывоза, замеры двора пальцем, мебель и техника в 3D", visual: .photo("gravel"), filter: .house,
                     tryTitle: "Снять в 3D", howto: "v-house-walk",
                     steps: ["Обойдите предмет со всех сторон", "Модель соберётся на iPhone", "Замеры пальцем, объём и вывоз"], tag: "бесплатно"),
        ShowcaseItem(id: "parcel", step: .measure, name: "Участок по ЕГРН", title: "Можно ли строить дом",
                     why: "Площадь, категория земли и вид использования — из выписки", visual: .pines, filter: .house,
                     tryTitle: "Проверить участок", howto: "v-blueprints",
                     steps: ["Загрузите выписку ЕГРН", "Проверим категорию и вид использования", "Площадь и границы — в проект"]),
        ShowcaseItem(id: "apartment", step: .measure, name: "Квартира целиком", title: "Все комнаты — одним планом",
                     why: "Общий план с площадями и чертежи на всю квартиру", visual: .photo("apartment-plan"), filter: .repair,
                     tryTitle: "Мои планы", howto: "v-scan-room",
                     steps: ["Сканируйте комнаты по очереди", "Они встанут на свои места", "План PDF и DXF на всю квартиру"]),
        ShowcaseItem(id: "houseRooms", step: .measure, name: "Дом из комнат", title: "Сканы комнат — в один дом",
                     why: "Комнаты встают по стенам и дверям, этажи — друг над другом, снаружи — фасад и крыша", visual: .pines, filter: .house,
                     tryTitle: "Собрать дом", howto: "v-house-walk",
                     steps: ["Отсканируйте комнаты", "Соберите дом — автоматически или пальцем", "Фасад и крыша — в студии весь дом"]),
        // 2. Дизайн
        ShowcaseItem(id: "design", step: .design, name: "Дизайн по фото", title: "Комната в новом стиле — за минуту",
                     why: "Увидеть ремонт до начала работ и выбрать отделку без ошибок", visual: .beforeAfter, filter: .repair,
                     tryTitle: "Снять комнату", howto: "v-design-photo",
                     steps: ["Снимите комнату или выберите фото", "Выберите стиль или напишите, что поменять", "Стены и окна — на своих местах, уточняйте словами"], tag: "хит"),
        ShowcaseItem(id: "roomDesign", step: .design, name: "Дизайн по скану", title: "Дизайн‑проект комнаты",
                     why: "Стиль, фотореалистичные рендеры, чертежи и смета — по вашему плану", visual: .video("w3-bedroom"), filter: .repair,
                     tryTitle: "Выбрать комнату", howto: "v-design-photo",
                     steps: ["Скан или план комнаты", "Стиль и назначение", "Рендеры, PDF‑презентация, чертежи"]),
        ShowcaseItem(id: "studio", step: .design, name: "3D‑студия", title: "Мебель и отделка — как в профи‑программе",
                     why: "Двигать мебель пальцем, менять пол и стены, мерить — и сразу рендер этого вида", visual: .studio3D, filter: .repair,
                     tryTitle: "Открыть 3D‑студию", howto: "v-design-photo",
                     steps: ["Вся квартира в 3D по вашему скану", "Мебель, стены, отделка, свет и замер", "Рендер этого вида — одной кнопкой"], tag: "новое"),
        ShowcaseItem(id: "live360", step: .design, name: "Фото 360°", title: "Ходите по рендеру, как по своей квартире",
                     why: "Проверить планировку и свет до покупки мебели. Наклоняйте телефон — смотрите вокруг", visual: .pano, filter: .repair,
                     tryTitle: "Открыть прогулку", howto: "v-scan-room",
                     steps: ["Отсканируйте комнаты iPhone Pro", "Выберите дизайн комнаты", "ИИ рисует 360° точно по 3D — гуляйте"], tag: "новое"),
        ShowcaseItem(id: "walk", step: .design, name: "Видеоролик прогулки", title: "Ваш будущий ремонт — как в кино",
                     why: "Ролик по дому с новым дизайном — для семьи, Reels и объявления", visual: .video("demo-walk"), filter: .repair,
                     tryTitle: "Смотреть пример", howto: "v-scan-room",
                     steps: ["Скан и дизайн всех комнат", "Камера пролетит через двери", "Видео 4K — в галерею и соцсети"]),
        ShowcaseItem(id: "reel", step: .design, name: "Видео для клиента", title: "Ролик для Reels — в один тап",
                     why: "Рендеры, прогулка, голос за кадром, субтитры и смета — клиенту в мессенджер", visual: .pines, filter: .repair,
                     tryTitle: "Создать видео", howto: "v-house-walk",
                     steps: ["Выберите кадры и формат", "Голос и субтитры — сами", "Готовое видео — клиенту и в соцсети"]),
        ShowcaseItem(id: "finish", step: .design, name: "Примерка отделки", title: "Краска, пол и потолок — на фото вашей комнаты",
                     why: "Было → стало, со светом и тенями как в жизни", visual: .beforeAfter, filter: .repair,
                     tryTitle: "Примерить отделку", howto: "v-design-photo",
                     steps: ["Фото комнаты", "Выберите цвет стен и пол", "Было → стало за секунды"]),
        ShowcaseItem(id: "facade", step: .design, name: "Фасад и участок", title: "Дом снаружи — как после стройки",
                     why: "Фасад, кровля, забор и ландшафт — по фото участка или описанию", visual: .video("h1-house"), filter: .house,
                     tryTitle: "Визуализировать дом", howto: "v-house-walk",
                     steps: ["Фото дома или участка", "Стиль и что поменять", "Фотореализм, уточняйте словами"]),
        ShowcaseItem(id: "materials", step: .design, name: "Свои материалы", title: "Ваша плитка и ваш диван — в рендере",
                     why: "Фото товара или 3D‑файл — ИИ поставит именно его, в реальном размере", visual: .photo("texture-tile-white"), filter: .repair,
                     tryTitle: "Мои материалы", howto: "v-design-photo",
                     steps: ["Фото товара или файл USDZ/GLB", "Встанет в реальном размере", "Рендер нарисует именно его"]),
        // 3. Смета
        ShowcaseItem(id: "docs", step: .smeta, name: "Смета по документам", title: "Чертежи → точная смета с ценами города",
                     why: "Знать бюджет до разговора с подрядчиком", visual: .video("v-blueprints"), filter: .smeta,
                     tryTitle: "Загрузить чертежи", howto: "v-blueprints",
                     steps: ["Загрузите PDF, Excel или фото листов", "ИИ‑сметчики считают объёмы и цены", "PDF и Excel со ссылками на источники"], tag: "профи"),
        ShowcaseItem(id: "houseEstimate", step: .smeta, name: "Смета дома", title: "Дом под ключ — по реальным ценам",
                     why: "Фундамент, стены, кровля, фасад и утепление — разделами и закупкой", visual: .video("h2-house"), filter: .house,
                     tryTitle: "Посчитать дом", howto: "v-house-walk",
                     steps: ["Размеры и этажи (до 8 м)", "Стены, кровля, фасад, утепление", "Смета разделами и закупка"]),
        ShowcaseItem(id: "fullEstimate", step: .smeta, name: "Типовая смета", title: "Нет документов — смета по площади",
                     why: "Быстро понять порядок цифр для дома, навеса или ангара", visual: .photo("blueprints"), filter: .smeta,
                     tryTitle: "Посчитать по площади", howto: "v-blueprints",
                     steps: ["Тип объекта", "Площадь и этажность", "Отключите лишние разделы"]),
        ShowcaseItem(id: "metal", step: .smeta, name: "Металлоконструкции", title: "Навес, ангар, каркас — по размерам",
                     why: "Металл, работа и монтаж — с ценами вашего города", visual: .photo("rebar"), filter: .house,
                     tryTitle: "Посчитать каркас", howto: "v-rebar",
                     steps: ["Размеры и тип", "Стены и кровля", "Металл, работа, монтаж"]),
        ShowcaseItem(id: "market", step: .smeta, name: "Цены дизайн‑проекта", title: "Сколько стоит этот дизайн",
                     why: "Материалы и работы по ценам магазинов и мастеров вашего города", visual: .video("w2-kitchen"), filter: .smeta,
                     tryTitle: "Узнать цену", howto: "v-blueprints",
                     steps: ["Берём материалы концепции", "Цены со ссылками на товары", "Вилка: недорого — дорого"]),
        ShowcaseItem(id: "calculators", step: .smeta, name: "Калькуляторы", title: "Бетон, плитка, кладка — с запасом",
                     why: "Сколько материала нужно и сколько он стоит — за минуту", visual: .photo("site"), filter: .smeta,
                     tryTitle: "Открыть калькуляторы", howto: "v-rebar",
                     steps: ["Найдите калькулятор", "Размеры — можно из AR‑рулетки", "Количество, упаковки, стоимость"], tag: "бесплатно"),
        ShowcaseItem(id: "roomMaterials", step: .smeta, name: "Материалы комнаты", title: "Сколько купить плитки, клея и краски",
                     why: "Точно на эту комнату, с запасом и картинкой с этой отделкой", visual: .photo("texture-tile-white"), filter: .smeta,
                     tryTitle: "Выбрать комнату", howto: "v-design-photo",
                     steps: ["Выберите отделку", "Посчитаем с запасом 10 %", "Картинка комнаты с этой отделкой"]),
        ShowcaseItem(id: "count", step: .smeta, name: "Счёт по фото", title: "Сколько в пачке — по одному фото",
                     why: "Арматура, трубы, доски — ИИ считает торцы за секунды", visual: .video("v-rebar"), filter: .smeta,
                     tryTitle: "Посчитать по фото", howto: "v-rebar",
                     steps: ["Снимите пачку с торца", "ИИ отметит каждую штуку", "Поправьте касанием, если нужно"]),
        ShowcaseItem(id: "purchase", step: .smeta, name: "Закупка", title: "Список покупок со сканером",
                     why: "Из сметы — по мешкам и коробкам, в магазине — сканер штрихкодов", visual: .photo("texture-oak"), filter: .smeta,
                     tryTitle: "Открыть список покупок", howto: "v-blueprints",
                     steps: ["Материалы из сметы — одним списком", "В магазине — сканер штрихкодов", "Куплено → сразу в траты объекта"], tag: "новое"),
        // 4. Объект
        ShowcaseItem(id: "project", step: .object, name: "Мой объект", title: "Ремонт под контролем — в одном месте",
                     why: "Этапы, бюджет план/факт, задачи и журнал — вместе с семьёй или прорабом", visual: .photo("couple"), filter: .check,
                     tryTitle: "Открыть объект", howto: "v-acceptance",
                     steps: ["Создайте объект", "Впишите бюджет — увидите перерасход", "Пригласите супруга или прораба по коду"]),
        ShowcaseItem(id: "receipt", step: .object, name: "Чек → в бюджет", title: "Фото чека — и трата записана",
                     why: "Сумма сама попадёт в траты объекта, перерасход виден сразу", visual: .photo("receipt"), filter: .check,
                     tryTitle: "Сфотографировать чек", howto: "v-blueprints",
                     steps: ["Сфотографируйте чек", "Сумма попадёт в траты", "Перерасход виден сразу"]),
        ShowcaseItem(id: "quoteCheck", step: .object, name: "Проверка сметы", title: "Не переплатить подрядчику",
                     why: "Сверим каждую строку с ценами города — покажем переплату и забытое", visual: .photo("estimate-paper"), filter: .check,
                     tryTitle: "Проверить смету", howto: "v-blueprints",
                     steps: ["Фото сметы подрядчика", "Сверим строки с ценами города", "Переплата и пропуски — списком"]),
        ShowcaseItem(id: "acceptance", step: .object, name: "Приёмка без приёмщика", title: "Проверьте ремонт сами — по нормам СП",
                     why: "Ровность стен, дефекты по фото и акт осмотра — без переплат", visual: .video("v-acceptance"), filter: .check,
                     tryTitle: "Начать приёмку", howto: "v-acceptance",
                     steps: ["iPhone Pro меряет ровность по СП", "ИИ находит дефекты на фото", "Акт осмотра — PDF для подрядчика"]),
        ShowcaseItem(id: "lidarAcceptance", step: .object, name: "Приёмка по LiDAR", title: "Сверьте готовую комнату с проектом",
                     why: "Повторный скан покажет, где стены, проёмы и колонны ушли от проекта, — с миллиметрами и актом", visual: .video("v-scan-room"), filter: .check,
                     tryTitle: "Начать сверку", howto: "v-acceptance",
                     steps: ["Отсканируйте готовую комнату", "Сравним с проектом по СП", "Карта отклонений и акт PDF"]),
        ShowcaseItem(id: "siri", step: .object, name: "Siri и виджеты", title: "«Привет, Siri, добавь трату»",
                     why: "Траты, задачи и бюджет голосом без открытия приложения; виджет с быстрыми действиями", visual: .pines, filter: .check,
                     tryTitle: "Настроить Siri", howto: "v-acceptance",
                     steps: ["Скажите Siri команду", "Трата или задача — в объект", "Виджет: голос, скан, смета в одно касание"]),
        ShowcaseItem(id: "helper", step: .object, name: "Голосовой помощник", title: "Скажите — и готово",
                     why: "«Убери ковёр», «добавь стену», «потратил 20 тысяч на плитку» — помощник делает это в приложении и отвечает живым голосом", visual: .photo("couple"), filter: .check,
                     tryTitle: "Поговорить с помощником", howto: "v-acceptance",
                     steps: ["Одно касание по шару", "Скажите, что сделать", "Готово — и ответ голосом"]),
        // В конце списка: палитры плиток считаются по порядку — новые функции не перекрашивают прежние.
        ShowcaseItem(id: "engineering", step: .design, name: "Инженерные сети", title: "Проводка, трубы и щиток — по нормам",
                     why: "Электрика и проводка, розетки и щиток, трубы воды и канализации, отопление и вентиляция — по всему объекту и по нормам ПУЭ и СП; чертежи PDF и DXF",
                     visual: .photo("apartment-plan"), filter: .repair,
                     tryTitle: "Открыть схему", howto: "v-blueprints",
                     steps: ["Комнаты, мебель и сантехника — из ваших сканов", "Трассы, группы щита и уклоны — по нормам",
                             "Чертежи PDF и DXF — электрику и сантехнику"], tag: "новое"),
    ]
}

struct LiveShowcaseView: View {
    @Environment(\.dismiss) private var dismiss
    var start: String? = nil
    /// Витрина одного шага (гибрид): только его функции, переключатель шагов внизу, «Списком» — его функции списком.
    var step: ShowcaseStep? = nil
    /// Запись для показа: лента листается сама и один раз открывает «Как это работает».
    var autoplay = false
    /// Функции, которые сейчас откроют пример, а не своё (нет своих комнат с дизайном): на странице — метка «Пример».
    var demoItems: Set<String> = []
    var onTry: (ShowcaseItem) -> Void = { _ in }
    @State private var filter: ShowcaseItem.Filter = .all
    @State private var shownStep: ShowcaseStep?
    @State private var current: String?
    @State private var howto: ShowcaseItem?
    @State private var showList = false
    @State private var started = false

    private var items: [ShowcaseItem] {
        if let shownStep { return shownStep.items }
        return filter == .all ? ShowcaseItem.all : ShowcaseItem.all.filter { $0.filter == filter }
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color(red: 0.05, green: 0.07, blue: 0.08).ignoresSafeArea()
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        ShowcasePage(item: item, active: current == item.id && howto == nil && !showList, number: index + 1, count: items.count,
                                     bottomInset: shownStep == nil ? 44 : 128, isDemo: demoItems.contains(item.id),
                                     onTry: { tryItem(item) }, onHow: { howto = item })
                            .containerRelativeFrame([.horizontal, .vertical])
                            .id(item.id)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $current)
            .ignoresSafeArea()
            if shownStep != nil { stepTop } else { topBar }
            dots
            if let shownStep { stepNav(shownStep) }
        }
        .sensoryFeedback(.selection, trigger: current)
        .onAppear {
            guard !started else { return }
            started = true
            shownStep = step
            let list = step?.items ?? ShowcaseItem.all
            current = start.flatMap { id in list.first { $0.id == id }?.id } ?? list.first?.id
            prefetch(after: current)
        }
        .onChange(of: filter) { _, _ in withAnimation(.snappy) { current = items.first?.id } }
        .onChange(of: shownStep) { old, _ in
            guard old != nil else { return }
            withAnimation(.snappy) { current = items.first?.id }
        }
        .onChange(of: current) { _, id in prefetch(after: id) }
        .fullScreenCover(item: $howto) { item in
            ShowcaseHowto(item: item) { howto = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { tryItem(item) } }
        }
        .sheet(isPresented: $showList) {
            NavigationStack {
                AllFeaturesView(only: shownStep, onOpen: { item in
                    showList = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { tryItem(item) }
                }, onWatch: { item in
                    showList = false
                    withAnimation(.snappy) { current = item.id }
                })
            }
        }
        .task(id: autoplay) { await runDemo() }
    }

    /// Эта карточка и две следующие — заранее, чтобы листалось без ожидания.
    private func prefetch(after id: String?) {
        let list = items
        let index = list.firstIndex { $0.id == id } ?? 0
        ShowcaseMedia.prefetch(list.dropFirst(index).prefix(3).flatMap(\.files))
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            closeButton
            ScrollView(.horizontal, showsIndicators: false) {
                PillSegmented(selection: $filter, segments: ShowcaseItem.Filter.allCases.map { PillSegment($0.title, value: $0, icon: $0.icon) })
            }
            .scrollClipDisabled()
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
    }

    private var closeButton: some View {
        CircleGlassButton("xmark", label: "Закрыть", size: 40) { Haptics.tap(); dismiss() }
    }

    /// Витрина шага: полоски «функция N из M», какой это шаг и «Списком».
    private var stepTop: some View {
        let now = items.firstIndex { $0.id == current } ?? 0
        return VStack(spacing: 10) {
            HStack(spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, _ in
                    Capsule().fill(index == now ? AnyShapeStyle(Theme.mint) : AnyShapeStyle(Color.white.opacity(index < now ? 0.85 : 0.3)))
                        .frame(height: 3)
                }
            }
            .animation(.snappy, value: now)
            HStack(spacing: 8) {
                closeButton
                if let shownStep {
                    HStack(spacing: 8) {
                        Text("\(shownStep.number)").font(.caption.weight(.heavy)).foregroundStyle(Theme.onAccent)
                            .frame(width: 26, height: 26).background(Theme.accentGradient, in: Circle())
                            .contentTransition(.numericText())
                        Text(String(format: "Шаг %lld · %@".tr, shownStep.number, shownStep.title.tr)).font(.footnote.weight(.bold)).foregroundStyle(Theme.ink)
                    }
                    .padding(.leading, 6).padding(.trailing, 12).padding(.vertical, 6)
                    .glassSurface(in: Capsule())
                }
                Spacer()
                Button { Haptics.tap(); showList = true } label: {
                    Label("Списком", systemImage: "list.bullet").font(.footnote.weight(.bold)).foregroundStyle(Theme.ink)
                        .padding(.horizontal, 12).padding(.vertical, 9).glassSurface(in: Capsule(), interactive: true)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 4)
    }

    /// Переключатель шагов внизу: Обмер · Дизайн · Смета · Объект.
    private func stepNav(_ selected: ShowcaseStep) -> some View {
        VStack {
            Spacer()
            HStack {
                ForEach(ShowcaseStep.allCases) { item in
                    Button { Haptics.tap(); withAnimation(.snappy) { shownStep = item } } label: {
                        VStack(spacing: 4) {
                            GradientIconTile(item.icon, palette: item == selected ? item.palette : .slate, size: 34, selected: item == selected)
                                .scaleEffect(item == selected ? 1.08 : 0.92)
                                .opacity(item == selected ? 1 : 0.7)
                            Text(item.title.tr).font(.caption2.weight(.bold)).foregroundStyle(item == selected ? Theme.ink : Theme.muted)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(format: "Шаг %lld · %@".tr, item.number, item.title.tr))
                }
            }
            .padding(.vertical, 10)
            .glassSurface(in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .animation(.spring(response: 0.4, dampingFraction: 0.8), value: selected)
            .padding(.horizontal, 12)
            .padding(.bottom, 6)
        }
    }

    private var dots: some View {
        HStack {
            Spacer()
            VStack(spacing: 6) {
                ForEach(items) { item in
                    Capsule().fill(item.id == current ? AnyShapeStyle(Theme.mint) : AnyShapeStyle(Color.white.opacity(0.35)))
                        .frame(width: 5, height: item.id == current ? 30 : 14)
                }
            }
            .animation(.snappy, value: current)
            .padding(.trailing, 12)
        }
        .frame(maxHeight: .infinity)
        .allowsHitTesting(false)
        .opacity(shownStep == nil && items.count <= 12 ? 1 : 0)
    }

    private func tryItem(_ item: ShowcaseItem) {
        Haptics.tap()
        onTry(item)
    }

    /// Демонстрация (запись для показа). Лента шага: по шагам — первые функции каждого и переключатель внизу;
    /// общая лента: по карточкам по очереди, на третьей — «Как это работает».
    private func runDemo() async {
        guard autoplay else { return }
        try? await Task.sleep(nanoseconds: 4_500_000_000)
        if shownStep != nil {
            for step in ShowcaseStep.allCases {
                if step != shownStep {
                    withAnimation(.snappy) { shownStep = step }
                    try? await Task.sleep(nanoseconds: 4_200_000_000)
                }
                for item in step.items.prefix(3).dropFirst() {
                    withAnimation(.easeInOut(duration: 0.7)) { current = item.id }
                    try? await Task.sleep(nanoseconds: 4_200_000_000)
                }
            }
            return
        }
        let list = items
        for (index, item) in list.enumerated().dropFirst() {
            if index == 3, list.count > 2 {
                howto = list[2]
                try? await Task.sleep(nanoseconds: 7_000_000_000)
                howto = nil
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            withAnimation(.easeInOut(duration: 0.7)) { current = item.id }
            try? await Task.sleep(nanoseconds: 4_600_000_000)
        }
    }
}

/// Одна функция на весь экран: живой результат, «зачем», «Попробовать», «Как это работает».
struct ShowcasePage: View {
    let item: ShowcaseItem
    let active: Bool
    let number: Int
    let count: Int
    var bottomInset: CGFloat = 44
    /// Кнопка откроет пример, а не своё: метка «Пример» и строка, что рендер будет по своей комнате.
    var isDemo = false
    var onTry: () -> Void
    var onHow: () -> Void

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            visual
            LinearGradient(stops: [.init(color: .black.opacity(0.55), location: 0), .init(color: .clear, location: 0.24),
                                   .init(color: .clear, location: 0.42), .init(color: Color(red: 0.02, green: 0.06, blue: 0.05).opacity(0.92), location: 0.86)],
                           startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    GradientIconTile(item.symbol, palette: item.palette, size: 34)
                    Text(String(format: "%lld ИЗ %lld · %@".tr, number, count, item.kicker))
                        .font(.caption.weight(.heavy)).tracking(1.4).foregroundStyle(.white.opacity(0.85)).lineLimit(1).minimumScaleFactor(0.75)
                    if let tag = item.tag {
                        Text(tag.tr.uppercased()).font(.system(size: 10, weight: .heavy)).tracking(0.8).foregroundStyle(Theme.onAccent)
                            .padding(.horizontal, 7).padding(.vertical, 3).background(Theme.accentGradient, in: Capsule())
                            .fixedSize()
                    }
                    if isDemo { DemoBadge() }
                }
                Text(item.title.tr).font(.system(size: 32, weight: .heavy, design: .default)).tracking(-0.9).foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Зачем:").font(.subheadline.weight(.bold)).foregroundStyle(Theme.mint)
                    Text(item.why.tr).font(.subheadline).foregroundStyle(.white.opacity(0.92)).fixedSize(horizontal: false, vertical: true)
                }
                if isDemo {
                    Label("Это пример: отсканируйте свою комнату — рендер будет по ней", systemImage: "info.circle.fill")
                        .font(.footnote.weight(.semibold)).foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .glassSurface(in: RoundedRectangle(cornerRadius: 14, style: .continuous), tone: .dark)
                }
                HStack(spacing: 10) {
                    Button(action: onTry) {
                        HStack(spacing: 8) {
                            Text(item.tryTitle.tr).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                            Image(systemName: "arrow.right").font(.subheadline.weight(.bold))
                        }
                        .foregroundStyle(Theme.onAccent)
                        .frame(maxWidth: .infinity).frame(height: 54)
                        .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous).strokeBorder(.white.opacity(0.25), lineWidth: 1))
                        .shadow(color: Theme.accent.opacity(0.45), radius: 14, y: 6)
                    }
                    .buttonStyle(PremiumPressStyle())
                    Button(action: onHow) {
                        HStack(spacing: 8) {
                            Image(systemName: "play.fill").font(.caption.weight(.bold)).foregroundStyle(.white)
                                .frame(width: 26, height: 26).background(Theme.accentGradient, in: Circle())
                            Text("Как это").font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
                        }
                        .padding(.horizontal, 14).frame(height: 54)
                        .glassSurface(in: RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous), interactive: true)
                    }
                    .buttonStyle(PremiumPressStyle())
                }
                .padding(.top, 6)
            }
            .padding(.horizontal, 20)
            .padding(.trailing, 18)
            .padding(.bottom, bottomInset)
        }
        .clipped()
    }

    @ViewBuilder private var visual: some View {
        switch item.visual {
        case .video(let name): ShowcaseVideo(name: name, active: active)
        case .photo(let name): ShowcasePhoto(name: name, active: active)
        case .beforeAfter: BeforeAfterWipe(paused: !active)
        case .pano: ShowcasePanoCard(active: active)
        case .house3D, .pines: PinesHeroVisual(paused: !active)
        case .studio3D: ShowcaseStudio(active: active)
        }
    }
}

/// Ролик Veo на весь экран: превью сразу, видео — когда карточка на экране.
struct ShowcaseVideo: View {
    let name: String
    let active: Bool
    @StateObject private var video: CineVideoModel
    @State private var poster: UIImage?

    init(name: String, active: Bool) {
        self.name = name
        self.active = active
        _video = StateObject(wrappedValue: CineVideoModel(url: ShowcaseMedia.url(name + ".mp4")))
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let poster { Image(uiImage: poster).resizable().scaledToFill().frame(width: geo.size.width, height: geo.size.height).clipped() }
                CineVideoLayer(player: video.player)
            }
        }
        .task { poster = await ShowcaseMedia.image(name + ".jpg") }
        .onAppear { if active { video.play() } }
        .onChange(of: active) { _, on in if on { video.play() } else { video.pause() } }
        .onDisappear { video.pause() }
    }
}

/// Фото на весь экран с медленным «наездом камеры» (Кен Бёрнс), пока карточка на экране.
struct ShowcasePhoto: View {
    let name: String
    let active: Bool
    @State private var image: UIImage?
    @State private var zoom = false

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color(red: 0.08, green: 0.1, blue: 0.09)
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .scaleEffect(zoom ? 1.14 : 1.0, anchor: UnitPoint(x: 0.45, y: 0.42))
                        .transition(.opacity)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .task(id: name) {
            let loaded = await ShowcaseMedia.image(name + ".jpg")
            withAnimation(.easeOut(duration: 0.35)) { image = loaded }
        }
        .onAppear { if active { startZoom() } }
        .onChange(of: active) { _, on in if on { startZoom() } else { zoom = false } }
    }

    private func startZoom() {
        withAnimation(.easeInOut(duration: 14).repeatForever(autoreverses: true)) { zoom = true }
    }
}

/// Панорама 360° с подсказкой: наклоняйте телефон или ведите пальцем.
struct ShowcasePanoCard: View {
    let active: Bool
    @State private var touched = false

    var body: some View {
        GeometryReader { geo in
            ShowcasePanorama(active: active) { touched = true }
                .overlay(alignment: .top) {
                    ShowcaseDragHint(text: "Ведите пальцем или наклоните телефон", icon: "iphone.gen3", shown: !touched)
                        .padding(.top, geo.size.height * 0.15)
                }
        }
    }
}

/// Панорама 360°: наклоняйте телефон — смотрите вокруг; без гироскопа (симулятор) — медленно поворачивается сама.
struct ShowcasePanorama: UIViewRepresentable {
    let active: Bool
    var onTouch: () -> Void = {}

    final class Coordinator: NSObject, SCNSceneRendererDelegate, UIGestureRecognizerDelegate {
        let motion = CMMotionManager()
        let camera = SCNNode()
        var yaw: Double = 0
        var drag: Double = 0
        var last: TimeInterval = 0
        var active = true
        var onTouch: () -> Void = {}

        func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
            let dt = last == 0 ? 0 : min(0.1, time - last)
            last = time
            var pitch = 0.0
            if let m = motion.deviceMotion {
                // Куда смотрит задняя камера, в осях «Z — вверх». Направление поворота кватерниона проверяем по гравитации.
                let a = m.attitude.quaternion
                let q = simd_quatd(ix: a.x, iy: a.y, iz: a.z, r: a.w)
                let g = simd_double3(m.gravity.x, m.gravity.y, m.gravity.z)
                let down = simd_double3(0, 0, -1)
                let toWorld = simd_distance(q.act(g), down) < simd_distance(q.inverse.act(g), down) ? q : q.inverse
                let forward = toWorld.act(simd_double3(0, 0, -1))
                yaw = atan2(-forward.x, forward.y)
                pitch = asin(max(-1, min(1, forward.z)))
            } else if active {
                yaw += dt * 0.14
            }
            pitch = max(-1.3, min(1.3, pitch))
            camera.simdOrientation = simd_quatf(angle: Float(yaw + drag), axis: SIMD3<Float>(0, 1, 0)) * simd_quatf(angle: Float(pitch), axis: SIMD3<Float>(1, 0, 0))
        }

        @objc func pan(_ g: UIPanGestureRecognizer) {
            if g.state == .began { DispatchQueue.main.async { self.onTouch() } }
            let dx = g.translation(in: g.view).x
            g.setTranslation(.zero, in: g.view)
            drag += Double(dx) * 0.006
        }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool { HorizontalPan.Coordinator.sideways(g) }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other.view is UIScrollView
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = .black
        view.antialiasingMode = .multisampling2X
        view.rendersContinuously = true
        let scene = SCNScene()
        let sphere = SCNSphere(radius: 10)
        sphere.segmentCount = 96
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.cullMode = .front
        material.diffuse.wrapS = .repeat
        material.diffuse.contentsTransform = SCNMatrix4Mult(SCNMatrix4MakeScale(-1, 1, 1), SCNMatrix4MakeTranslation(1, 0, 0))
        material.diffuse.contents = UIColor(white: 0.1, alpha: 1)
        sphere.firstMaterial = material
        scene.rootNode.addChildNode(SCNNode(geometry: sphere))
        let camera = context.coordinator.camera
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = 72
        scene.rootNode.addChildNode(camera)
        view.scene = scene
        view.pointOfView = camera
        view.delegate = context.coordinator
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan(_:)))
        pan.delegate = context.coordinator
        view.addGestureRecognizer(pan)
        Task { @MainActor in
            if let image = await ShowcaseMedia.image("pano-living.jpg", maxPixel: 4096) { material.diffuse.contents = image }
        }
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        let c = context.coordinator
        c.active = active
        c.onTouch = onTouch
        if active, c.motion.isDeviceMotionAvailable, !c.motion.isDeviceMotionActive {
            c.motion.deviceMotionUpdateInterval = 1.0 / 60
            c.motion.startDeviceMotionUpdates(using: .xArbitraryZVertical)
        } else if !active, c.motion.isDeviceMotionActive {
            c.motion.stopDeviceMotionUpdates()
        }
        view.isPlaying = active
    }

    static func dismantleUIView(_ view: SCNView, coordinator: Coordinator) {
        coordinator.motion.stopDeviceMotionUpdates()
    }
}

/// Фотореалистичный дом, который крутится пальцем: облёт‑рендер (каждый кадр ролика — ключевой). Ведёте пальцем —
/// дом поворачивается следом, отпустили — докручивается по инерции; без касаний медленно покачивается сам.
struct ShowcaseHouseSpin: View {
    let active: Bool
    @StateObject private var spin = ShowcaseSpinModel(name: "house-spin")
    @State private var poster: UIImage?
    @State private var backdrop: UIImage?

    var body: some View {
        GeometryReader { geo in
            // Кадр облёта целиком (16:9): дом виден полностью при любом повороте; по центру свободного места над текстом.
            let width = geo.size.width
            let height = width * 9 / 16
            ZStack(alignment: .top) {
                Color(red: 0.33, green: 0.45, blue: 0.3)
                if let backdrop {
                    Image(uiImage: backdrop).resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height).clipped()
                        .overlay(Color.black.opacity(0.06))
                }
                ZStack {
                    if let poster { Image(uiImage: poster).resizable().scaledToFill() }
                    CineVideoLayer(player: spin.player)
                }
                .frame(width: width, height: height)
                .clipped()
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.08),
                                             .init(color: .black, location: 0.92), .init(color: .clear, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(ShowcaseSpinControls(dial: spin.dial, hint: "Крутите дом пальцем"))
                .overlay(HorizontalPan { state, dx, velocity in
                    spin.drag(state, dx: Double(dx / width), velocity: Double(velocity / width))
                })
                .padding(.top, max(geo.size.height * 0.12, geo.size.height * 0.35 - height / 2))
            }
        }
        .task {
            guard poster == nil, let image = await ShowcaseMedia.image("house-spin.jpg") else { return }
            poster = image
            backdrop = await Task.detached(priority: .userInitiated) { ShowcaseMedia.blurred(image) }.value
        }
        .onAppear { spin.set(active: active) }
        .onChange(of: active) { _, on in spin.set(active: on) }
        .onDisappear { spin.set(active: false) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Рендер дома — крутите пальцем влево и вправо")
    }
}

/// Облёт под пальцем: позиция 0…1 → кадр ролика (точная перемотка; следующая — когда закончилась предыдущая).
final class ShowcaseSpinModel: NSObject, ObservableObject {
    /// Что видно на экране (ползунок, подсказка) — отдельно, чтобы 60 обновлений в секунду не перерисовывали всю карточку.
    final class Dial: ObservableObject {
        @Published var position = 0.72
        @Published var touched = false
    }

    let player = AVPlayer()
    let dial = Dial()
    private let name: String
    private var position = 0.72
    private var duration = 5.4
    private var velocity = 0.0
    private var sway = -1.0
    private var dragging = false
    private var restUntil = Date.distantPast
    private var seeking = false
    private var again = false
    private var loading = false
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private static let sensitivity = 0.85

    init(name: String) {
        self.name = name
        super.init()
        player.isMuted = true
        player.actionAtItemEnd = .pause
    }

    func set(active: Bool) {
        if active {
            load()
            guard link == nil else { return }
            last = 0
            let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
            link.add(to: .main, forMode: .common)
            self.link = link
        } else {
            link?.invalidate()
            link = nil
        }
    }

    private func load() {
        guard player.currentItem == nil, !loading else { return }
        loading = true
        Task { @MainActor in
            // Ролик целиком на iPhone: перемотка по сети шла бы рывками.
            guard let url = await ShowcaseMedia.download(name + ".mp4") else { loading = false; return }
            let item = AVPlayerItem(url: url)
            player.replaceCurrentItem(with: item)
            if let time = try? await item.asset.load(.duration), time.seconds.isFinite, time.seconds > 0 { duration = time.seconds }
            loading = false
            show()
        }
    }

    /// Палец: сдвиг и скорость — в долях ширины кадра.
    func drag(_ state: UIGestureRecognizer.State, dx: Double, velocity: Double) {
        switch state {
        case .began:
            dragging = true
            self.velocity = 0
            if !dial.touched { dial.touched = true }
        case .changed:
            move(by: dx * Self.sensitivity)
        default:
            dragging = false
            self.velocity = velocity * Self.sensitivity
            restUntil = Date().addingTimeInterval(3.5)
        }
    }

    @objc private func tick(_ link: CADisplayLink) {
        let dt = last == 0 ? 0 : min(0.05, link.timestamp - last)
        last = link.timestamp
        guard !dragging, dt > 0 else { return }
        if abs(velocity) > 0.01 {
            move(by: velocity * dt)
            velocity *= pow(0.05, dt)
        } else if Date() > restUntil {
            // Без касаний — медленно покачивается между ракурсами: видно, что дом можно поворачивать.
            if position >= 0.97 { sway = -1 } else if position <= 0.3 { sway = 1 }
            move(by: sway * dt * 0.08)
        }
    }

    private func move(by delta: Double) {
        let next = min(1, max(0, position + delta))
        if next <= 0 || next >= 1 { velocity = 0 }
        guard abs(next - position) > 0.0004 else { return }
        position = next
        if abs(dial.position - next) > 0.004 { dial.position = next }
        show()
    }

    private func show() {
        guard player.currentItem != nil else { return }
        if seeking { again = true; return }
        seeking = true
        let seconds = min(duration - 0.06, max(0, position * duration))
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.seeking = false
                if self.again { self.again = false; self.show() }
            }
        }
    }
}

/// Подсказка сверху и ползунок поворота снизу — поверх рендера.
struct ShowcaseSpinControls: View {
    @ObservedObject var dial: ShowcaseSpinModel.Dial
    let hint: String

    var body: some View {
        VStack {
            ShowcaseDragHint(text: hint, shown: !dial.touched).padding(.top, 14)
            Spacer()
            HStack(spacing: 8) {
                Image(systemName: "arrow.left").font(.system(size: 10, weight: .bold))
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.35)).frame(height: 3)
                        Circle().fill(.white).frame(width: 12, height: 12).shadow(color: .black.opacity(0.3), radius: 2)
                            .offset(x: CGFloat(dial.position) * (geo.size.width - 12))
                    }
                    .frame(height: geo.size.height)
                }
                .frame(width: 104, height: 12)
                Image(systemName: "arrow.right").font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .glassSurface(in: Capsule(), tone: .dark)
            .padding(.bottom, 16)
        }
        .allowsHitTesting(false)
    }
}

/// «Это можно крутить»: рука ходит влево‑вправо, пока не попробовали.
struct ShowcaseDragHint: View {
    let text: String
    var icon = "hand.draw.fill"
    let shown: Bool
    @State private var swing = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.subheadline.weight(.semibold))
                .rotationEffect(.degrees(swing ? 12 : -12))
                .offset(x: swing ? 6 : -6)
            Text(text.tr).font(.footnote.weight(.bold)).lineLimit(1).minimumScaleFactor(0.8)
            Image(systemName: "arrow.left.and.right").font(.caption.weight(.bold)).opacity(0.85)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14).padding(.vertical, 9)
        .glassSurface(in: Capsule(), tone: .dark)
        .opacity(shown ? 1 : 0)
        .animation(.easeOut(duration: 0.4), value: shown)
        .onAppear { withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { swing = true } }
        .allowsHitTesting(false)
    }
}

/// Горизонтальное перетаскивание поверх карточки. Вертикальный свайп не перехватывает — лента листается как обычно.
struct HorizontalPan: UIViewRepresentable {
    var onPan: (UIGestureRecognizer.State, CGFloat, CGFloat) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPan: onPan) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan(_:)))
        pan.delegate = context.coordinator
        view.addGestureRecognizer(pan)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { context.coordinator.onPan = onPan }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onPan: (UIGestureRecognizer.State, CGFloat, CGFloat) -> Void
        init(onPan: @escaping (UIGestureRecognizer.State, CGFloat, CGFloat) -> Void) { self.onPan = onPan }

        @objc func pan(_ g: UIPanGestureRecognizer) {
            let dx = g.translation(in: g.view).x
            g.setTranslation(.zero, in: g.view)
            onPan(g.state, dx, g.velocity(in: g.view).x)
        }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool { Self.sideways(g) }

        /// Лента ждёт решения: палец пошёл вбок — крутим модель, вверх‑вниз — листаем ленту.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other.view is UIScrollView
        }

        static func sideways(_ g: UIGestureRecognizer) -> Bool {
            guard let pan = g as? UIPanGestureRecognizer else { return true }
            let v = pan.velocity(in: pan.view)
            return abs(v.x) > abs(v.y) * 1.2
        }
    }
}

/// Живая 3D‑студия: пример квартиры целиком — камера облетает её сама, пальцем можно повернуть.
struct ShowcaseStudio: View {
    let active: Bool
    @StateObject private var studio: ProStudioController
    @State private var pivot: SCNNode?
    @State private var touched = false

    @MainActor init(active: Bool) {
        self.active = active
        _studio = StateObject(wrappedValue: Self.makeStudio())
    }

    @MainActor private static func makeStudio() -> ProStudioController {
        let apartment = DemoContent.apartment()
        return ProStudioController(rooms: StudioRoom.rooms(apartment.rooms, focus: nil), title: apartment.name, twin: nil, twinIsSample: true)
    }

    var body: some View {
        GeometryReader { geo in
            ShowcaseSceneView(scene: studio.scene, camera: studio.camera, active: active)
                .onAppear {
                    guard pivot == nil, geo.size.width > 10 else { return }
                    studio.frameCamera(top: false, aspect: geo.size.width / geo.size.height)
                    let b = studio.bounds
                    pivot = ShowcaseOrbit.start(camera: studio.camera, in: studio.scene,
                                                around: SIMD3<Float>(Float(b.minX + b.maxX) / 2, 0, Float(b.minY + b.maxY) / 2), period: 60)
                }
                .overlay(alignment: .top) {
                    ShowcaseDragHint(text: "Крутите квартиру пальцем", shown: !touched).padding(.top, geo.size.height * 0.15)
                }
                .overlay(HorizontalPan { state, dx, _ in turn(state, dx: dx) })
        }
        .background(Lux.lightStage)
    }

    private func turn(_ state: UIGestureRecognizer.State, dx: CGFloat) {
        guard let pivot else { return }
        switch state {
        case .began:
            touched = true
            pivot.removeAction(forKey: ShowcaseOrbit.key)
        case .changed:
            pivot.eulerAngles.y -= Float(dx) * 0.009
        default:
            ShowcaseOrbit.resume(pivot, period: 60, after: 3)
        }
    }
}

/// Облёт: камера вешается на ось через середину модели, ось вращается сама (действие SceneKit).
enum ShowcaseOrbit {
    static let key = "orbit"

    @discardableResult static func start(camera: SCNNode, in scene: SCNScene, around center: SIMD3<Float>, period: TimeInterval) -> SCNNode {
        let pivot = SCNNode()
        pivot.simdPosition = center
        scene.rootNode.addChildNode(pivot)
        let world = camera.simdWorldTransform
        camera.removeFromParentNode()
        pivot.addChildNode(camera)
        camera.simdWorldTransform = world
        resume(pivot, period: period, after: 0)
        return pivot
    }

    static func resume(_ pivot: SCNNode, period: TimeInterval, after delay: TimeInterval) {
        let spin = SCNAction.repeatForever(.rotateBy(x: 0, y: .pi * 2, z: 0, duration: period))
        pivot.runAction(delay > 0 ? .sequence([.wait(duration: delay), spin]) : spin, forKey: key)
    }
}

/// SceneKit без своих жестов — для витрины (камеру ведёт витрина или палец через `HorizontalPan`).
struct ShowcaseSceneView: UIViewRepresentable {
    let scene: SCNScene
    let camera: SCNNode
    let active: Bool

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.scene = scene
        view.pointOfView = camera
        view.antialiasingMode = .multisampling4X
        view.backgroundColor = .clear
        view.allowsCameraControl = false
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        view.isPlaying = active
        view.rendersContinuously = active
    }
}

/// «Как это работает»: вертикальный ролик Veo, три шага по очереди, «Попробовать сейчас».
struct ShowcaseHowto: View {
    let item: ShowcaseItem
    var onTry: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var step = 0

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            ShowcaseVideo(name: item.howto, active: true).ignoresSafeArea()
            LinearGradient(stops: [.init(color: .black.opacity(0.55), location: 0), .init(color: .clear, location: 0.22),
                                   .init(color: .clear, location: 0.45), .init(color: .black.opacity(0.85), location: 1)],
                           startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    ForEach(0..<item.steps.count, id: \.self) { k in
                        Capsule().fill(k <= step ? Color.white : Color.white.opacity(0.3)).frame(height: 3)
                    }
                }
                HStack {
                    Text(String(format: "Как это работает · %@".tr, item.name.tr)).font(.footnote.weight(.bold)).foregroundStyle(.white).lineLimit(1)
                    Spacer()
                    CircleGlassButton("xmark", label: "Закрыть", size: 38, tone: .dark) { dismiss() }
                }
                .padding(.top, 8)
                Spacer()
                Text(String(format: "ШАГ %lld ИЗ %lld".tr, step + 1, item.steps.count)).font(.caption.weight(.heavy)).tracking(1.4).foregroundStyle(Theme.mint)
                    .contentTransition(.numericText())
                Text(item.steps[step].tr).font(.system(size: 30, weight: .heavy, design: .default)).tracking(-0.8).foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 6)
                    .id(step).transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
                Button { onTry() } label: {
                    Label("Попробовать сейчас", systemImage: "sparkles").font(.headline).foregroundStyle(Theme.onAccent)
                        .frame(maxWidth: .infinity).frame(height: 54)
                        .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
                        .shadow(color: Theme.accent.opacity(0.45), radius: 14, y: 6)
                }
                .buttonStyle(PremiumPressStyle())
                .padding(.top, 22)
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, 30)
        }
        .background(Color.black.ignoresSafeArea())
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(.snappy) { step = (step + 1) % item.steps.count } }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_200_000_000)
                withAnimation(.snappy) { step = (step + 1) % item.steps.count }
            }
        }
    }
}

// MARK: - Объёмные значки функций и шагов (для ленты, каталога и Главной)

extension ShowcaseStep {
    var icon: String {
        switch self {
        case .measure: return "viewfinder"
        case .design: return "paintbrush.pointed.fill"
        case .smeta: return "rublesign"
        case .object: return "checklist"
        }
    }
    var palette: IconPalette {
        switch self {
        case .measure: return .blue
        case .design: return .orange
        case .smeta: return .green
        case .object: return .violet
        }
    }
}

extension ShowcaseItem.Filter {
    var icon: String? {
        switch self {
        case .all: return "square.grid.2x2.fill"
        case .repair: return "paintroller.fill"
        case .house: return "house.fill"
        case .smeta: return "rublesign"
        case .check: return "checkmark.seal.fill"
        }
    }
}

extension ShowcaseItem {
    /// Значок функции на объёмной плитке.
    var symbol: String {
        switch id {
        case "scan": return "viewfinder"
        case "photoRoom": return "camera.aperture"
        case "house": return "house.fill"
        case "ar": return "ruler"
        case "photoScan": return "rotate.3d"
        case "parcel": return "map.fill"
        case "apartment": return "square.split.2x2"
        case "houseRooms": return "square.on.square.dashed"
        case "design": return "photo.artframe"
        case "roomDesign": return "wand.and.stars"
        case "studio": return "cube.fill"
        case "live360": return "view.3d"
        case "walk": return "figure.walk"
        case "reel": return "film.stack.fill"
        case "finish": return "paintroller.fill"
        case "facade": return "building.2.fill"
        case "materials": return "square.stack.3d.up.fill"
        case "docs": return "doc.text.magnifyingglass"
        case "houseEstimate": return "house.lodge.fill"
        case "fullEstimate": return "list.bullet.rectangle.fill"
        case "metal": return "square.3.layers.3d"
        case "market": return "cart.fill"
        case "calculators": return "function"
        case "roomMaterials": return "shippingbox.fill"
        case "count": return "number"
        case "purchase": return "bag.fill"
        case "project": return "folder.fill"
        case "receipt": return "receipt.fill"
        case "quoteCheck": return "checkmark.shield.fill"
        case "acceptance": return "checkmark.seal.fill"
        case "helper": return "waveform"
        case "siri": return "mic.badge.plus"
        case "engineering": return "bolt.horizontal.fill"
        default: return step.icon
        }
    }

    /// Палитра плитки: у каждой функции своя, соседние — разные.
    var palette: IconPalette {
        let index = ShowcaseItem.all.firstIndex { $0.id == id } ?? 0
        return IconPalette.cycle(index)
    }
}
