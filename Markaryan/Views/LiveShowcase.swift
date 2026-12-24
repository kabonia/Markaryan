import SwiftUI
import SceneKit
import AVFoundation
import CoreMotion
import ImageIO

// MARK: - Ролики функций: настоящий результат, три шага и «Попробовать»
// Порядок, имена и подписи — Core/AppCatalog. Видео, фото и панорама — с сервера, хранятся на iPhone.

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

    private static func downsample(_ url: URL, maxPixel: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: maxPixel]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}

struct ShowcaseItem: Identifiable, Hashable {
    /// `clip` — ролик полки из каталога: чужой дом в соснах вместо самой функции не показываем.
    enum Visual: Hashable { case video(String), photo(String), beforeAfter, pano, house3D, studio3D, clip(String) }
    let id: String
    /// Название функции — то же, что в каталоге.
    let name: String
    let title: String
    let why: String
    let visual: Visual
    let tryTitle: String
    /// Видео‑инструкция (вертикальный ролик Veo) и три шага «как это работает».
    let howto: String
    let steps: [String]

    /// Что нужно карточке в ленте — подкачивается заранее, пока смотрят предыдущую.
    var files: [String] {
        switch visual {
        case .video(let file): return [file + ".jpg", file + ".mp4"]
        case .photo(let file): return [file + ".jpg"]
        case .pano: return ["pano-living.jpg"]
        case .beforeAfter, .studio3D, .house3D, .clip: return []
        }
    }

    static let all: [ShowcaseItem] = [
        // 1. Обмер
        ShowcaseItem(id: "scan", name: "Скан комнаты", title: "Точный план комнаты — за минуту",
                     why: "Стены, окна и двери с размерами — основа дизайна, сметы и чертежей", visual: .video("v-scan-room"),
                     tryTitle: "Сканировать комнату", howto: "v-scan-room",
                     steps: ["Обойдите комнату с iPhone Pro", "Окна и двери найдутся сами", "Проверьте план — размер можно поправить"]),
        ShowcaseItem(id: "photoRoom", name: "Размеры по фото", title: "Нет iPhone Pro? Размеры по фото",
                     why: "Комната по нескольким фото — дальше материалы, цены и рендер", visual: .photo("scan-room"),
                     tryTitle: "Снять комнату", howto: "v-scan-room",
                     steps: ["Снимите комнату с углов", "ИИ прикинет длину, ширину и высоту", "Поправьте цифры — и комната готова"]),
        ShowcaseItem(id: "house", name: "Дом снаружи", title: "Дом в 3D — с размерами стен и крыши",
                     why: "Площади фасадов и кровли для сметы — без рулетки и лестниц", visual: .house3D,
                     tryTitle: "Обойти дом", howto: "v-house-walk",
                     steps: ["Обойдите дом в 4–8 м от стен", "Второй круг — крыша и фронтоны", "Через 2 минуты — 3D‑макет и площади"]),
        ShowcaseItem(id: "ar", name: "Рулетка", title: "Длина и площадь пола — камерой",
                     why: "Измерить комнату, проём или участок без рулетки", visual: .photo("tape"),
                     tryTitle: "Открыть рулетку", howto: "v-scan-room",
                     steps: ["Поведите телефоном по полу", "Ставьте точки «+»", "Размер — сразу в калькулятор"]),
        ShowcaseItem(id: "photoScan", name: "Предмет в 3D", title: "3D‑копия предмета, кучи или двора",
                     why: "Объём кучи песка и цена вывоза, замеры двора пальцем, мебель и техника в 3D", visual: .photo("gravel"),
                     tryTitle: "Снять в 3D", howto: "v-house-walk",
                     steps: ["Обойдите предмет со всех сторон", "Модель соберётся на iPhone", "Замеры пальцем, объём и вывоз"]),
        ShowcaseItem(id: "parcel", name: "Участок", title: "Можно ли строить дом",
                     why: "Границы, дом и забор на одном чертеже", visual: .clip("facadesite"),
                     tryTitle: "Проверить участок", howto: "v-blueprints",
                     steps: ["Отметьте углы на карте или впишите стороны", "Поставьте дом пальцем", "Покажем, где слишком близко"]),
        ShowcaseItem(id: "apartment", name: "Вся квартира", title: "Все комнаты — одним планом",
                     why: "Общий план с площадями и чертежи на всю квартиру", visual: .photo("apartment-plan"),
                     tryTitle: "Мои планы", howto: "v-scan-room",
                     steps: ["Сканируйте комнаты по очереди", "Они встанут на свои места", "План PDF и DXF на всю квартиру"]),
        ShowcaseItem(id: "houseRooms", name: "Дом из комнат", title: "Сканы комнат — в один дом",
                     why: "Комнаты встают по стенам и дверям, этажи — друг над другом, снаружи — фасад и крыша", visual: .clip("house"),
                     tryTitle: "Собрать дом", howto: "v-house-walk",
                     steps: ["Отсканируйте комнаты", "Соберите дом — автоматически или пальцем", "Фасад и крыша — в студии весь дом"]),
        // 2. Дизайн
        ShowcaseItem(id: "design", name: "Дизайн по фото", title: "Комната в новом стиле — за минуту",
                     why: "Увидеть ремонт до начала работ и выбрать отделку без ошибок", visual: .beforeAfter,
                     tryTitle: "Снять комнату", howto: "v-design-photo",
                     steps: ["Снимите комнату или выберите фото", "Выберите стиль или напишите, что поменять", "Стены и окна — на своих местах, уточняйте словами"]),
        ShowcaseItem(id: "roomDesign", name: "Сделать дизайн", title: "Дизайн‑проект комнаты",
                     why: "Стиль, рендеры, чертежи и смета — по вашему плану", visual: .video("w3-bedroom"),
                     tryTitle: "Выбрать комнату", howto: "v-design-photo",
                     steps: ["Скан или план комнаты", "Стиль и назначение", "Рендеры, PDF‑презентация, чертежи"]),
        ShowcaseItem(id: "studio", name: "3D‑студия", title: "Мебель и отделка — как в профи‑программе",
                     why: "Двигать мебель пальцем, менять пол и стены, мерить — и сразу рендер этого вида", visual: .studio3D,
                     tryTitle: "Открыть 3D‑студию", howto: "v-design-photo",
                     steps: ["Вся квартира в 3D по вашему скану", "Мебель, стены, отделка, свет и замер", "Рендер этого вида — одной кнопкой"]),
        ShowcaseItem(id: "live360", name: "Прогулка", title: "Ходите по рендеру, как по своей квартире",
                     why: "Проверить планировку и свет до покупки мебели. Ведите пальцем — смотрите вокруг", visual: .pano,
                     tryTitle: "Открыть прогулку", howto: "v-scan-room",
                     steps: ["Добавьте комнаты: камерой или по плану", "Выберите дизайн комнаты", "ИИ рисует 360° точно по 3D — гуляйте"]),
        ShowcaseItem(id: "walk", name: "Видеоролик", title: "Ваш будущий ремонт — как в кино",
                     why: "Ролик по дому с новым дизайном — для семьи, Reels и объявления", visual: .video("demo-walk"),
                     tryTitle: "Открыть видеоролик", howto: "v-scan-room",
                     steps: ["Скан и дизайн всех комнат", "Камера пролетит через двери", "Видео 4K — в галерею и соцсети"]),
        ShowcaseItem(id: "reel", name: "Видео для заказчика", title: "Ролик для Reels — в один тап",
                     why: "Рендеры, прогулка, голос за кадром, субтитры и смета — клиенту в мессенджер", visual: .clip("voice"),
                     tryTitle: "Создать видео", howto: "v-house-walk",
                     steps: ["Выберите рендеры и формат", "Голос и субтитры — сами", "Готовое видео — клиенту и в соцсети"]),
        ShowcaseItem(id: "finish", name: "Примерить отделку", title: "Краска, пол и потолок — на фото вашей комнаты",
                     why: "Было → стало, со светом и тенями как в жизни", visual: .beforeAfter,
                     tryTitle: "Примерить отделку", howto: "v-design-photo",
                     steps: ["Фото комнаты", "Выберите цвет стен и пол", "Было → стало за секунды"]),
        ShowcaseItem(id: "facade", name: "Фасад дома", title: "Дом снаружи — как после стройки",
                     why: "Фасад, кровля, забор и ландшафт — по фото участка или описанию", visual: .video("h1-house"),
                     tryTitle: "Визуализировать дом", howto: "v-house-walk",
                     steps: ["Фото дома или участка", "Стиль и что поменять", "Поправьте словами, если нужно"]),
        ShowcaseItem(id: "materials", name: "Материалы", title: "Ваша плитка, обои и пол — в рендере",
                     why: "Сфотографируйте образец — ИИ положит именно его, в реальном размере", visual: .photo("texture-tile-white"),
                     tryTitle: "Мои материалы", howto: "v-design-photo",
                     steps: ["Фото образца", "Размер одного куска", "Рендер нарисует именно его"]),
        // 3. Смета
        ShowcaseItem(id: "docs", name: "Смета по документам", title: "Чертежи → точная смета с ценами города",
                     why: "Знать бюджет до разговора с подрядчиком", visual: .video("v-blueprints"),
                     tryTitle: "Загрузить чертежи", howto: "v-blueprints",
                     steps: ["Загрузите PDF, Excel или фото листов", "ИИ‑сметчики считают объёмы и цены", "PDF и Excel со ссылками на источники"]),
        ShowcaseItem(id: "houseEstimate", name: "Смета дома", title: "Дом под ключ — по реальным ценам",
                     why: "Фундамент, стены, кровля, фасад и утепление — разделами и закупкой", visual: .video("h2-house"),
                     tryTitle: "Посчитать дом", howto: "v-house-walk",
                     steps: ["Размеры и этажи (до 8 м)", "Стены, кровля, фасад, утепление", "Смета разделами и закупка"]),
        ShowcaseItem(id: "fullEstimate", name: "Сколько стоит ремонт", title: "Нет документов — смета по площади",
                     why: "Быстро понять порядок цифр для дома, навеса или ангара", visual: .photo("blueprints"),
                     tryTitle: "Посчитать по площади", howto: "v-blueprints",
                     steps: ["Тип объекта", "Площадь и этажность", "Отключите лишние разделы"]),
        ShowcaseItem(id: "metal", name: "Навес, ангар, забор", title: "Навес, ангар, каркас — по размерам",
                     why: "Металл, работа и монтаж — с ценами вашего города", visual: .photo("rebar"),
                     tryTitle: "Посчитать каркас", howto: "v-rebar",
                     steps: ["Размеры и тип", "Стены и кровля", "Металл, работа, монтаж"]),
        ShowcaseItem(id: "market", name: "Цена этого дизайна", title: "Сколько стоит этот дизайн",
                     why: "Материалы и работы по ценам магазинов и мастеров вашего города", visual: .video("w2-kitchen"),
                     tryTitle: "Узнать цену", howto: "v-blueprints",
                     steps: ["Берём материалы выбранного дизайна", "Цены со ссылками на товары", "Сумма от и до"]),
        ShowcaseItem(id: "calculators", name: "Калькуляторы", title: "Бетон, плитка, кладка — с запасом",
                     why: "Сколько материала нужно и сколько он стоит — за минуту", visual: .photo("site"),
                     tryTitle: "Открыть калькуляторы", howto: "v-rebar",
                     steps: ["Выберите калькулятор", "Размеры — можно прямо из рулетки", "Количество, упаковки, стоимость"]),
        ShowcaseItem(id: "roomMaterials", name: "Сколько купить", title: "Сколько купить плитки, клея и краски",
                     why: "Точно на эту комнату, с запасом и картинкой с этой отделкой", visual: .photo("texture-tile-white"),
                     tryTitle: "Выбрать комнату", howto: "v-design-photo",
                     steps: ["Выберите отделку", "Посчитаем с запасом 10 %", "Картинка комнаты с этой отделкой"]),
        ShowcaseItem(id: "count", name: "Посчитать штуки", title: "Сколько в пачке — по одному фото",
                     why: "Арматура, трубы, доски — ИИ считает торцы за секунды", visual: .video("v-rebar"),
                     tryTitle: "Посчитать по фото", howto: "v-rebar",
                     steps: ["Снимите пачку с торца", "ИИ отметит каждую штуку", "Поправьте касанием, если нужно"]),
        ShowcaseItem(id: "purchase", name: "Закупка", title: "Список покупок со сканером",
                     why: "Из сметы — по мешкам и коробкам, в магазине — сканер штрихкодов", visual: .photo("texture-oak"),
                     tryTitle: "Открыть список покупок", howto: "v-blueprints",
                     steps: ["Материалы из сметы — одним списком", "В магазине — сканер штрихкодов", "Куплено → сразу в траты объекта"]),
        // 4. Объект
        ShowcaseItem(id: "project", name: "Путь ремонта", title: "Ремонт под контролем — в одном месте",
                     why: "Этапы, бюджет план/факт, задачи и журнал — вместе с семьёй или прорабом", visual: .photo("couple"),
                     tryTitle: "Открыть объект", howto: "v-acceptance",
                     steps: ["Создайте объект", "Впишите бюджет — увидите перерасход", "Пригласите супруга или прораба по коду"]),
        ShowcaseItem(id: "receipt", name: "Снять чек", title: "Фото чека — и трата записана",
                     why: "Сумма сама попадёт в траты объекта, перерасход виден сразу", visual: .photo("receipt"),
                     tryTitle: "Сфотографировать чек", howto: "v-blueprints",
                     steps: ["Сфотографируйте чек", "Сумма попадёт в траты", "Перерасход виден сразу"]),
        ShowcaseItem(id: "quoteCheck", name: "Проверить смету мастера", title: "Не переплатить подрядчику",
                     why: "Сверим каждую строку с ценами города — покажем переплату и забытое", visual: .photo("estimate-paper"),
                     tryTitle: "Проверить смету", howto: "v-blueprints",
                     steps: ["Фото сметы подрядчика", "Сверим строки с ценами города", "Переплата и пропуски — списком"]),
        ShowcaseItem(id: "acceptance", name: "Приёмка", title: "Проверьте ремонт сами — по нормам СП",
                     why: "Ровность стен, замечания по фото и акт приёмки", visual: .video("v-acceptance"),
                     tryTitle: "Начать приёмку", howto: "v-acceptance",
                     steps: ["Пройдите список проверок", "ИИ найдёт замечания на фото", "Подпишите акт и отправьте мастеру"]),
        ShowcaseItem(id: "lidarAcceptance", name: "Сравнить с планом", title: "Сверьте готовую комнату с проектом",
                     why: "Повторный скан покажет, где стены, проёмы и колонны ушли от проекта, — с миллиметрами и актом", visual: .video("v-scan-room"),
                     tryTitle: "Начать сверку", howto: "v-acceptance",
                     steps: ["Снимите готовую комнату", "Сравним с планом", "Покажем, где стены ушли, — и акт PDF"]),
        ShowcaseItem(id: "siri", name: "Siri и виджеты", title: "«Привет, Siri, добавь трату»",
                     why: "Траты, задачи и бюджет голосом без открытия приложения; виджет с быстрыми действиями", visual: .clip("voice"),
                     tryTitle: "Настроить Siri", howto: "v-acceptance",
                     steps: ["Скажите Siri команду", "Трата или задача — в объект", "Виджет: Ника, скан комнаты и смета в одно касание"]),
        ShowcaseItem(id: "helper", name: "Ника", title: "Скажите — и готово",
                     why: "«Убери ковёр», «добавь стену», «потратил 20 тысяч на плитку» — помощник делает это в приложении и отвечает живым голосом", visual: .photo("couple"),
                     tryTitle: "Поговорить с помощником", howto: "v-acceptance",
                     steps: ["Одно касание по шару", "Скажите, что сделать", "Готово — и ответ голосом"]),
        ShowcaseItem(id: "engineering", name: "Электрика и трубы", title: "Проводка, трубы и щиток — по нормам",
                     why: "Электрика и проводка, розетки и щиток, трубы воды и канализации, отопление и вентиляция — по всему объекту и по строительным нормам; чертежи PDF и DXF",
                     visual: .photo("apartment-plan"),
                     tryTitle: "Открыть схему", howto: "v-blueprints",
                     steps: ["Комнаты, мебель и сантехника — из ваших сканов", "Трассы, группы щита и уклоны — по нормам",
                             "Чертежи PDF и DXF — электрику и сантехнику"]),
    ]
}

/// «Смотреть все ролики»: примеры функций подряд. Доиграл — следующий сам; касание — пауза; листать можно пальцем и кнопками.
/// Порядок и слова — каталог (Core/AppCatalog, `ClipReel`). Это страница, а не лист: из функции «Назад» ведёт на тот же ролик.
struct LiveShowcaseView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openPlace) private var open
    @Environment(\.scenePhase) private var phase
    @State private var reel: ClipReel
    @State private var visible = false

    init(start: String? = nil) {
        let byHand = !ClipRules.autoplays(reduceMotion: UIAccessibility.isReduceMotionEnabled)
        _reel = State(initialValue: ClipReel(pro: RoomScanView.lidarAvailable, byHand: byHand, start: start))
    }

    private var item: ShowcaseItem? { ShowcaseItem.all.first { $0.id == reel.current.showcase } }
    private var running: Bool { visible && phase == .active && !reel.isPaused && !reel.byHand }

    var body: some View {
        let item = self.item
        ZStack {
            Theme.scene.ignoresSafeArea()
            if let item {
                ShowcasePage(item: item, active: running, spare: reel.current.clip).id(item.id).transition(.opacity)
                    .ignoresSafeArea()
            }
            touch
            VStack(spacing: 0) {
                top
                Spacer(minLength: 0)
                words(item)
            }
        }
        .environment(\.colorScheme, .dark)
        .toolbar(.hidden, for: .navigationBar)
        .hidesFloatingTabBar()
        .helperScreen("Все ролики")
        .onAppear { visible = true; prefetch() }
        .onDisappear { visible = false }
        // Свой счёт времени на каждый ролик; пауза или уход с экрана его останавливают.
        .task(id: "\(reel.index)-\(running)") {
            guard running else { return }
            try? await Task.sleep(for: .seconds(Self.length))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.4)) { reel.ended() }
        }
        .onChange(of: reel.index) { _, _ in prefetch() }
    }

    /// Ролики функций идут 8 секунд, фото и сцены показываем столько же.
    private static let length = 8.0

    /// Касание — пауза, смахнуть — соседний ролик.
    private var touch: some View {
        Color.clear.contentShape(Rectangle())
            .onTapGesture { Haptics.tap(); if !reel.byHand { reel.pause() } }
            .gesture(DragGesture(minimumDistance: 30).onEnded { value in
                let step = abs(value.translation.width) > abs(value.translation.height) ? value.translation.width : value.translation.height
                turn(back: step > 0)
            })
            .accessibilityHidden(true)
    }

    private var top: some View {
        HStack(spacing: 10) {
            CircleGlassButton("chevron.left", label: "Назад", tone: .dark) { dismiss() }
            Spacer(minLength: 0)
            Text(verbatim: reel.counter).font(.headline.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.onScene)
                .padding(.horizontal, 14).frame(minHeight: 40).background(Theme.photoTag, in: MaketPlate())
        }
        .padding(.horizontal, 16).padding(.top, 8)
    }

    private func words(_ item: ShowcaseItem?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(reel.current.title.tr).maketFont(30, .semibold, relativeTo: .title).tracking(-0.7)
                    .accessibilityAddTraits(.isHeader)
                Text(reel.current.note.tr).font(.headline).foregroundStyle(Theme.onScene.opacity(0.9))
            }
            if let item { steps(item) }
            controls
        }
        .foregroundStyle(Theme.onScene)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20).padding(.top, 60).padding(.bottom, 16)
        .background {
            LinearGradient(colors: [Color.clear, Theme.scene.opacity(0.92)], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.35)).ignoresSafeArea()
                .allowsHitTesting(false)
        }
    }

    /// Три шага функции: что делает человек и что получится.
    private func steps(_ item: ShowcaseItem) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(item.steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(verbatim: "\(index + 1)").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.onAccent)
                        .frame(width: 24, height: 24).background(Theme.fill, in: MaketPlate(limit: 7))
                    Text(step.tr).font(.subheadline.weight(.semibold))
                }
            }
        }
    }

    private var controls: some View {
        VStack(spacing: 10) {
            if reel.byHand {
                PrimaryButton(title: reel.isLast ? "Сначала" : "Дальше", icon: reel.isLast ? "arrow.counterclockwise" : "arrow.right") { turn(back: false) }
            }
            HStack(spacing: 10) {
                CircleGlassButton("backward.end.fill", label: "Предыдущий ролик", tone: .dark) { turn(back: true) }
                    .disabled(reel.index == 0).opacity(reel.index == 0 ? 0.4 : 1)
                MaketButton(title: "Попробовать", primary: !reel.byHand, fill: true) { open(reel.current.spot) }
                if !reel.byHand {
                    CircleGlassButton(reel.isPaused ? "play.fill" : "pause.fill", label: reel.isPaused ? "Играть" : "Пауза", tone: .dark) { reel.pause() }
                    CircleGlassButton("forward.end.fill", label: "Следующий ролик", tone: .dark) { turn(back: false) }
                }
            }
        }
    }

    private func turn(back: Bool) {
        Haptics.selection()
        withAnimation(.easeInOut(duration: 0.3)) { if back { reel.back() } else { reel.next() } }
    }

    /// Этот ролик и два следующих — заранее, чтобы листалось без ожидания.
    private func prefetch() {
        let next = reel.items.dropFirst(reel.index).prefix(3).compactMap { item in ShowcaseItem.all.first { $0.id == item.showcase } }
        ShowcaseMedia.prefetch(next.flatMap(\.files))
    }
}

/// Картинка ролика на весь экран: настоящий результат функции.
struct ShowcasePage: View {
    let item: ShowcaseItem
    let active: Bool
    /// Нет сети, а ролик ещё не скачан — вместо чёрного экрана ролик этой функции из самого приложения.
    var spare: String? = nil

    var body: some View {
        visual.clipped()
    }

    @ViewBuilder private var visual: some View {
        switch item.visual {
        case .video(let name): ShowcaseVideo(name: name, active: active, spare: spare)
        case .photo(let name): ShowcasePhoto(name: name, active: active, spare: spare)
        case .beforeAfter: BeforeAfterWipe(paused: !active)
        case .pano: ShowcasePanoCard(active: active)
        case .house3D: PinesHeroVisual(paused: !active)
        case .studio3D: ShowcaseStudio(active: active)
        case .clip(let name): ShowcaseClip(name: name, active: active)
        }
    }
}

/// Маленький ролик полки: не растягиваем на весь экран — в полный рост он мутный.
private struct ShowcaseClip: View {
    let name: String
    let active: Bool

    var body: some View {
        VStack {
            MaketShelfClipIcon(name: name, size: 260, playing: active, radius: 28).padding(.top, 130)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Ролик Veo на весь экран: превью сразу, видео — когда карточка на экране.
struct ShowcaseVideo: View {
    let name: String
    let active: Bool
    let spare: String?
    @StateObject private var video: CineVideoModel
    @State private var poster: UIImage?
    @State private var missing = false

    init(name: String, active: Bool, spare: String? = nil) {
        self.name = name
        self.active = active
        self.spare = spare
        _video = StateObject(wrappedValue: CineVideoModel(url: ShowcaseMedia.url(name + ".mp4")))
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let poster { Image(uiImage: poster).resizable().scaledToFill().frame(width: geo.size.width, height: geo.size.height).clipped() }
                CineVideoLayer(player: video.player)
                if missing, let spare { ShowcaseClip(name: spare, active: active) }
            }
        }
        .task {
            poster = await ShowcaseMedia.image(name + ".jpg")
            missing = poster == nil && !Task.isCancelled
        }
        .onAppear { if active { video.play() } }
        .onChange(of: active) { _, on in if on { video.play() } else { video.pause() } }
        .onDisappear { video.pause() }
    }
}

/// Фото на весь экран с медленным «наездом камеры» (Кен Бёрнс), пока карточка на экране.
struct ShowcasePhoto: View {
    let name: String
    let active: Bool
    var spare: String? = nil
    @State private var image: UIImage?
    @State private var missing = false
    @State private var zoom = false

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Theme.scene
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .scaleEffect(zoom ? 1.14 : 1.0, anchor: UnitPoint(x: 0.45, y: 0.42))
                        .transition(.opacity)
                } else if missing, let spare {
                    ShowcaseClip(name: spare, active: active)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .task(id: name) {
            let loaded = await ShowcaseMedia.image(name + ".jpg")
            missing = loaded == nil && !Task.isCancelled
            withAnimation(.easeOut(duration: 0.35)) { image = loaded }
        }
        .onAppear { if active { startZoom() } }
        .onChange(of: active) { _, on in if on { startZoom() } else { zoom = false } }
    }

    private func startZoom() {
        withAnimation(.easeInOut(duration: 14).repeatForever(autoreverses: true)) { zoom = true }
    }
}

/// Панорама 360° с подсказкой: наклоняйте телефон. Пальцем здесь листают ролики.
struct ShowcasePanoCard: View {
    let active: Bool

    var body: some View {
        GeometryReader { geo in
            ShowcasePanorama(active: active)
                .overlay(alignment: .top) {
                    Label("Наклоните телефон — смотрите вокруг", systemImage: "iphone.gen3")
                        .font(.footnote.weight(.semibold)).foregroundStyle(Theme.onScene)
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .glassSurface(in: MaketPlate(), tone: .dark)
                        .padding(.top, geo.size.height * 0.15)
                }
        }
    }
}

/// Панорама 360°: наклоняйте телефон — смотрите вокруг; без гироскопа (симулятор) — медленно поворачивается сама.
struct ShowcasePanorama: UIViewRepresentable {
    let active: Bool

    final class Coordinator: NSObject, SCNSceneRendererDelegate {
        let motion = CMMotionManager()
        let camera = SCNNode()
        var yaw: Double = 0
        var last: TimeInterval = 0
        var active = true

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
            camera.simdOrientation = simd_quatf(angle: Float(yaw), axis: SIMD3<Float>(0, 1, 0)) * simd_quatf(angle: Float(pitch), axis: SIMD3<Float>(1, 0, 0))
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
        Task { @MainActor in
            if let image = await ShowcaseMedia.image("pano-living.jpg", maxPixel: 4096) { material.diffuse.contents = image }
        }
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        let c = context.coordinator
        c.active = active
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

/// Живая 3D‑студия: пример квартиры целиком — камера облетает её сама.
struct ShowcaseStudio: View {
    let active: Bool
    @StateObject private var studio: ProStudioController
    @State private var pivot: SCNNode?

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
        }
        .background(Lux.lightStage)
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

/// SceneKit без своих жестов — для витрины (камеру ведёт витрина).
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
                        MaketPlate().fill(k <= step ? Color.white : Color.white.opacity(0.3)).frame(height: 3)
                    }
                }
                HStack {
                    Text(String(format: "Как это работает · %@".tr, item.name.tr)).font(.footnote.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                    Spacer()
                    CircleGlassButton("xmark", label: "Закрыть", tone: .dark) { dismiss() }
                }
                .padding(.top, 8)
                Spacer()
                Text(String(format: "Шаг %lld из %lld".tr, step + 1, item.steps.count)).font(.footnote.weight(.semibold)).foregroundStyle(Theme.mint)
                    .contentTransition(.numericText())
                Text(item.steps[step].tr).maketFont(30, .semibold, relativeTo: .title).tracking(-0.8).foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 6)
                    .id(step).transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
                Button { onTry() } label: {
                    Label("Попробовать сейчас", systemImage: "sparkles").font(.headline).foregroundStyle(Theme.onAccent)
                        .frame(maxWidth: .infinity).frame(height: 54)
                        .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
                        .shadow(color: Theme.cardShadow, radius: 14, y: 6)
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
