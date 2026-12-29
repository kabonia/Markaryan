import SwiftUI

// MARK: - «Как работает»: что делает функция и как ею пользоваться — открывается только кнопкой, сама не всплывает

enum FeatureIntro: String, CaseIterable, Identifiable {
    case home, estimates, docEstimate, fullEstimate, calculators, calculator, design, photoDesign, facade, ar, photoCount, project, billing, marketEstimate, houseScan
    case acceptance, quoteCheck, receipt, photoRoom
    case roomScan, roomMaterials, purchase, houseEstimate, metalEstimate, houseResult, parcel, apartment, support
    case photoScan, walkthrough
    case roomStudio, proStudio, houseTwin
    var id: String { rawValue }

    var icon: String {
        switch self {
        case .home: "house.fill"
        case .estimates: "doc.text.fill"
        case .docEstimate: "doc.text.magnifyingglass"
        case .fullEstimate: "house"
        case .calculators, .calculator: "function"
        case .design: "cube.transparent"
        case .photoDesign: "camera.aperture"
        case .facade: "building.2"
        case .ar: "ruler"
        case .photoCount: "square.stack.3d.up"
        case .project: "folder.fill"
        case .billing: "creditcard.fill"
        case .marketEstimate: "chart.bar.doc.horizontal"
        case .houseScan: "house.lodge"
        case .acceptance: "checkmark.seal.fill"
        case .quoteCheck: "checkmark.shield.fill"
        case .receipt: "doc.text.viewfinder"
        case .photoRoom: "camera.aperture"
        case .roomScan: "camera.metering.matrix"
        case .roomMaterials: "shippingbox.fill"
        case .purchase: "cart.fill"
        case .houseEstimate: "house.fill"
        case .metalEstimate: "square.3.layers.3d"
        case .houseResult: "house.lodge.fill"
        case .parcel: "map.fill"
        case .apartment: "building.fill"
        case .support: "bubble.left.and.bubble.right.fill"
        case .photoScan: "rotate.3d"
        case .walkthrough: "figure.walk"
        case .roomStudio: "paintpalette.fill"
        case .proStudio: "cube.fill"
        case .houseTwin: "house.circle.fill"
        }
    }

    /// Заголовок на языке приложения.
    var localizedTitle: String { title.tr }

    /// Ключ перевода заголовка — имя экрана, то же, что на его плитке.
    var title: String {
        switch self {
        case .home: "Как всё устроено"
        case .estimates: "Смета"
        case .docEstimate: "Смета по документам"
        case .fullEstimate: "Сколько стоит ремонт"
        case .calculators: "Калькуляторы"
        case .calculator: "Как считать калькулятором"
        case .design: "Дизайн комнаты"
        case .photoDesign: "Дизайн по фото"
        case .facade: "Фасад дома"
        case .ar: "Рулетка"
        case .photoCount: "Посчитать штуки"
        case .project: "Мой объект"
        case .billing: "Кредиты"
        case .marketEstimate: "Цена этого дизайна"
        case .houseScan: "Дом снаружи"
        case .acceptance: "Приёмка"
        case .quoteCheck: "Проверить смету мастера"
        case .receipt: "Снять чек"
        case .photoRoom: "Размеры по фото"
        case .roomScan: "Скан комнаты"
        case .roomMaterials: "Сколько купить"
        case .purchase: "Закупка"
        case .houseEstimate: "Смета дома"
        case .metalEstimate: "Навес, ангар, забор"
        case .houseResult: "Дом снаружи"
        case .parcel: "Участок"
        case .apartment: "Вся квартира"
        case .support: "Помощь и видеоуроки"
        case .photoScan: "Предмет в 3D"
        case .walkthrough: "Прогулка"
        case .roomStudio: "Студия комнаты"
        case .proStudio: "3D‑студия"
        case .houseTwin: "Дом снаружи"
        }
    }

    var summary: String {
        switch self {
        case .home: "Ремонт и стройка в одном месте: обмер камерой, дизайн, смета, закупка и работы."
        case .estimates: "Все способы узнать стоимость работ и материалов: по документам, по площади или по сохранённым расчётам."
        case .docEstimate: "Профессиональная смета по вашим документам: объёмы работ, материалы с нормами расхода и цены вашего города со ссылками на источники."
        case .fullEstimate: "Смета дома или металлоконструкций по параметрам: размеры, материалы и реальные цены вашего города — когда документов ещё нет."
        case .calculators: "Сколько материала нужно и сколько он стоит: бетон, плитка, кладка, кровля, штукатурка и другое."
        case .calculator: "Введите размеры — калькулятор посчитает количество с запасом, упаковки и стоимость."
        case .design: "Снимите комнату камерой или сфотографируйте — получите план, варианты дизайна, рендеры, чертежи и смету."
        case .photoDesign: "Сфотографируйте комнату, кухню или санузел — ИИ покажет её в новом стиле или изменит только то, что вы напишете."
        case .facade: "Покажем ваш дом с новым фасадом, крышей и участком: по фото или по вашей 3D‑модели."
        case .ar: "Длина, площадь пола и стены камерой iPhone."
        case .photoCount: "Сфотографируйте торцы арматуры, труб, досок или бруса — ИИ посчитает штуки в пачке."
        case .project: "Всё о вашем объекте: этапы, сколько потрачено из бюджета, задачи, фото скрытых работ и договорённости."
        case .billing: "Кредит — не заём: это монета, которой платят только за работу ИИ. Калькуляторы, скан и рулетка — бесплатно."
        case .marketEstimate: "Сколько стоит этот дизайн по ценам магазинов и мастеров вашего города: материалы и работы, от и до."
        case .houseScan: "Обойдите дом с камерой — получите макет с размерами стен, окон и крыши."
        case .acceptance: "Проверьте ремонт или новостройку сами: iPhone Pro меряет ровность по строительным нормам, ИИ находит замечания на фото, в конце — акт приёмки."
        case .quoteCheck: "Сфотографируйте смету мастера — сверим каждую строку с ценами города и покажем, где переплата и что забыли."
        case .receipt: "Сфотографируйте чек — сумма сама попадёт в траты объекта, перерасход виден сразу."
        case .photoRoom: "Нет iPhone Pro — размеры комнаты по фото, дальше материалы, цены и рендер."
        case .roomScan: "Обойдите комнату с iPhone — получите план со стенами, окнами и дверями за две минуты."
        case .roomMaterials: "Сколько купить плитки, клея, штукатурки и краски для этой комнаты — с ценами и картинкой с этой отделкой."
        case .purchase: "Все материалы объекта одним списком: одинаковое сложено, цены со ссылками, отметки «куплено»."
        case .houseEstimate: "Смета частного дома по размерам — от фундамента до крыши, по ценам вашего города."
        case .metalEstimate: "Смета навеса, ангара или каркаса из металла по размерам — металл, работа и монтаж."
        case .houseResult: "Готовый макет дома: размеры, отделка и рендер, солнце, материалы, чертежи и смета."
        case .parcel: "Границы, дом и забор на одном чертеже: где поставить дом и сколько метров до соседей."
        case .apartment: "Все комнаты квартиры вместе: общий план, площади и чертежи на всю квартиру."
        case .support: "Ника ответит сразу. Не помогло — напишите оператору: ответ придёт сюда."
        case .walkthrough: "Пройдитесь по своему дому или квартире с новым дизайном: по комнатам, а у дома — и во двор."
        case .roomStudio: "Расставьте мебель, поменяйте отделку и получите рендер комнаты — всё на одном экране."
        case .proStudio: "Комната, квартира или дом целиком в 3D: внутри, снаружи и на плане. Мебель, стены, окна, отделка, свет и замеры — как в профессиональной программе."
        case .houseTwin: "Готовый макет дома: размеры, отделка и рендер, солнце, материалы, чертежи и смета."
        case .photoScan: "3D‑копия предмета, кучи или двора: измерить, посчитать кубометры, примерить в комнате. Собирается прямо на iPhone, бесплатно."
        }
    }

    var steps: [String] {
        switch self {
        case .home: AppTour.steps.map(\.line) // те же фразы, что в экскурсии «Что где»
        case .estimates: ["«Сколько стоит ремонт» — квартира, дом, навес или по документам.", "Сумма сразу и бесплатно; документы читает ИИ — цена до запуска.", "Сохранённое — в «Моих сметах»."]
        case .docEstimate: ["Загрузите PDF, Excel, Word или фото листов — файл сразу видно на экране.", "Скажите голосом или напишите, что нужно: «только материалы», «кухню не считай».", "Проверьте «Вижу в файле» и «Сделаю так» — это бесплатно.", "«Начать расчёт» — цена на кнопке. Готовая смета будет в «Моих сметах», пришлём уведомление."]
        case .fullEstimate: ["Выберите, что считаем: квартира, дом, навес или по документам.", "Впишите размеры — сумма появится сразу.", "Снимите галочку с того, что не нужно, — итог пересчитается."]
        case .calculators: ["Выберите, что считаем, — или найдите поиском.", "Размеры комнаты возьмём из обмера одной кнопкой.", "Итог внизу экрана обновляется сразу."]
        case .calculator: ["Возьмите размеры из обмера или впишите свои.", "Запас и упаковка уже подставлены — поменять можно в «Уточнить».", "Итог — внизу: сохраните, отправьте или добавьте в закупку."]
        case .design: ["«Добавить комнату» — камерой, по фото плана, размерами или рисунком.", "Проверьте план: стены, окна, двери — их можно поправить.", "«Сделать дизайн» — выберите стиль и напишите пожелания.", "Готовые варианты лежат на вкладке «Дизайн» в комнате: рендеры, 3D, прогулка и цена.", "Можно добавить свои материалы и товары — плитку, сантехнику, фасад — ИИ поставит именно их."]
        case .photoDesign: ["Сфотографируйте помещение или возьмите фото из галереи.", "Выберите, что на фото, и стиль. Можно написать пожелания.", "Нажмите «Сделать» — картинка будет примерно через минуту. Её можно поправить словами."]
        case .facade: ["Возьмите дом: фото, 3D‑модель или словами.", "Выберите стиль и что изменить.", "Нажмите «Сделать» — сравните, как сейчас и как станет."]
        case .ar: ["Наведите крестик на начало и отметьте точку, потом — на конец. К углу и краю он прилипает сам.", "Меряйте подряд: все размеры останутся на одном фото — отправьте его мастеру.", "«Назвать»: скажите «ниша под шкаф, в спальню» — размер запишется в комнату. Или спросите: «Влезет шкаф 180?»", "«Площадь» → «Стена»: два нижних угла и верх. Окна вычтутся, краска посчитается.", "Перед закупкой проверьте обычной рулеткой."]
        case .photoCount: ["Снимите пачку строго с торца, при хорошем свете.", "Выберите, что считать, — ИИ отметит каждую штуку.", "Касанием добавьте или уберите метку, если ИИ ошибся."]
        case .project: ["Выберите объект вверху или создайте новый — всё дальше сохранится в нём.", "«Бюджет»: впишите свой лимит — увидите, укладывается ли смета и где перерасход.", "«Путь объекта» показывает, что сделано: обмер, материалы, смета, дизайн, закупка, приёмка, работы.", "Скажите голосом: «Потратил 20 тысяч на плитку» или «Задача купить клей».", "Задачи, фото и журнал решений хранятся на этом iPhone."]
        case .billing: ["Цена работы видна до запуска — на самой кнопке.", "ИИ не справился — кредиты возвращаются сами. Вышло дешевле — вернём разницу.", "Пополнить — на этом экране, через App Store. Купленные кредиты не сгорают."]
        case .houseScan: [
            "Первый круг — в 3–6 м от стен, камера на стены. Кольцо внизу показывает, что уже снято.",
            "Второй круг — подальше, камера на крышу. Подсказка скажет, если что‑то пропущено.",
            "Третий — телефон к земле, в 2–3 м от стен: рельеф, деревья и машины.",
            "«Готово» — и по желанию впишите длину одной стены по рулетке: сверим масштаб.",
            "Обычно 1–3 минуты — и макет готов. Экран можно закрыть: пришлём уведомление, а макет ляжет к вашему объекту.",
        ]
        case .marketEstimate: ["Цены ищем по материалам и площадям выбранного дизайна.", "У каждой цены — пример товара и ссылки.", "Готовая цена открывается снова бесплатно."]
        case .acceptance: ["Впишите комнату и выберите, что проверяете: стену, пол или потолок.", "Встаньте в метре, держите телефон неподвижно и нажмите «Измерить» — появится цветная карта.", "Зелёное — в норме, красное — горб, синее — яма. Цифры в мм рядом с нормой.", "Снимите подозрительные места — ИИ отметит дефекты на фото.", "«Акт осмотра» — PDF для застройщика или бригады; замечания станут задачами."]
        case .quoteCheck: ["Сфотографируйте смету подрядчика или загрузите PDF — до 4 страниц.", "Нажмите «Проверить смету» — ИИ перепишет строки и найдёт цены города.", "Красное — завышено, зелёное — в рынке; сверху — сумма переплаты.", "«Возможно, забыли» — что спросить у подрядчика. «Отправить разбор» — для торга."]
        case .receipt: ["Нажмите «Снять чек» и сфотографируйте его целиком.", "С QR‑кодом — бесплатно: сумму и дату возьмём из кода. Без него чек прочитает ИИ.", "Выберите, куда записать, и нажмите «Добавить в „Потрачено“»: сумма появится в этой статье."]
        case .photoRoom: ["Снимите комнату из угла, чтобы были видны пол, потолок и дверь: по двери поймём масштаб.", "«Оценить размеры» — числа встанут прямо на фото. Зелёным — чему верить, жёлтым — что проверить.", "Измерьте одно жёлтое место — остальные размеры подтянутся сами.", "«Создать комнату» — откроется её страница: размеры, дизайн и смета."]
        case .roomScan: ["Включите свет, нажмите «Начать скан комнаты» и медленно идите вдоль стен — в 1–1,5 м от них, телефон на уровне груди.", "Идите за жёлтой стрелкой: она ведёт к месту, которое ещё не снято, а само место мигает.", "Когда всё снято, появится «Комната снята» и iPhone дважды толкнёт в руку. Нажмите «Готово».", "Скажите, что это за комната, проверьте места с «?» и сохраните: откроется её страница — размеры, дизайн, смета."]
        case .roomMaterials: ["Выберите тип помещения — работы подставятся сами.", "Включите нужные работы и формат плитки — материалы посчитаются сразу.", "«Цены в вашем городе» — у каждой позиции ссылка на магазин.", "«Показать комнату с этой отделкой» — картинка и шторка «до / после».", "«Отправить» — список с ценами; «В бюджет объекта» — сумма в план."]
        case .purchase: ["Материалы приходят из комнат с открытым расчётом и из расчётов, добавленных в объект.", "Кружок слева — товар куплен, тележка справа — он в корзине. Коснитесь строки — цена, где купить, удалить.", "Расплатились — «Оплатил»: сумма запишется в «Потрачено» по чеку или по ценам списка.", "«Заявка в магазин» — отправим магазину список, цены он назовёт сам."]
        case .houseEstimate: ["Впишите длину, ширину и этажи, выберите стены и отделку.", "Фундамент, крыша, фасад и инженерия — обычные; поменять можно ниже.", "«Посчитать» — бесплатно. Смета сохранится в «Моих сметах».", "В готовой смете снимайте галочки и вписывайте свои цены."]
        case .metalEstimate: ["Выберите навес, ангар или забор.", "Впишите размеры и покрытие.", "«Посчитать» — бесплатно: металл, работа и доставка."]
        case .houseResult: ["Макет крутится пальцем и всегда виден сверху — меняйте фасад, крышу и рамы и сразу смотрите.", "«Отделка и рендер» — картинка этого ракурса, три ракурса или дом в 360°. Цена — на кнопке.", "«Солнце» и «Вокруг дома» — тени по часам, рельеф, деревья и свои предметы.", "«Материалы», «Чертежи» и «Посчитать» — по размерам этого дома, вписывать их не нужно."]
        case .parcel: ["Отметьте углы на карте, впишите стороны или возьмите границы из выписки.", "Поставьте дом и другие постройки — двигайте их пальцем.", "Красным покажем, что стоит слишком близко к соседу или улице."]
        case .apartment: ["Отсканируйте комнаты по очереди — они соберутся в квартиру.", "Поправьте расположение комнат, если нужно.", "Откройте общий план и чертежи на всю квартиру."]
        case .walkthrough: ["Сначала камера идёт сама. Коснитесь экрана — и идите сами.", "Ведите пальцем — смотреть, джойстик слева — идти. Дважды коснитесь пола — перейти туда.", "«План» слева вверху — нажмите и выберите любое место. У дома внизу — быстрые переходы: в дом, к двери, на террасу, к фасаду, во двор.", "«Виды прогулки» — ходить по 3D, фото 360° или видеоролик: чем отличаются, сколько стоят и сколько ждать. Там же день и вечер.", "«Фото и видео» — отправить ссылкой, снять ролик и фото. Ходить по 3D бесплатно; что рисует ИИ — цена видна заранее."]
        case .roomStudio: ["«3D» — двигайте мебель пальцем: предмет — тянуть, пустое место — крутить вид.", "«2D» — точная расстановка сверху, с размерами.", "«Рендер» — ИИ рисует комнату как фото; цена видна до нажатия. Коснитесь места на картинке — заменим только его.", "Внизу — добавить предмет, отделка, прогулка. Всё сохраняется само."]
        case .proStudio: ["Сверху — как смотреть: «План» — чертёж, «3D» — макет, «Внутри» — как будто вы в комнате. Название открывает другие комнаты и этажи.", "Внизу — мебель, отделка, свет, дизайн от ИИ и фото. Коснитесь предмета в списке — он встанет в комнату.", "Нажмите на предмет в комнате: цвет и размер, замена, поворот, копия. Цена сразу попадёт в смету.", "«Рентген» покажет провода и трубы, «Прогулка» проведёт по комнатам. Всё сохраняется само."]
        case .houseTwin: ["Макет крутится пальцем и всегда виден сверху — меняйте фасад, крышу и рамы и сразу смотрите.", "«Отделка и рендер» — картинка этого ракурса, три ракурса или дом в 360°. Цена — на кнопке.", "«Солнце» и «Вокруг дома» — тени по часам, рельеф, деревья и свои предметы.", "«Материалы», «Чертежи» и «Посчитать» — по размерам этого дома, вписывать их не нужно."]
        case .photoScan: ["Выберите, что снимаете: предмет, куча или яма, двор. Место как есть — «Быстрый скан».", "Медленно обходите по кругу. Кольцо внизу показывает, что уже снято.", "Ещё круг выше или ниже — модель точнее. Затем «Собрать модель»: 2–10 минут.", "«Замер» — коснитесь двух точек. «Объём» — коснитесь кучи: кубометры, тонны и машины.", "Готовую модель можно примерить у себя, поставить в комнату и отправить ссылкой."]
        case .support: ["Спросите своими словами — ответ сразу, днём и ночью.", "Ниже — видеоуроки, инструкции и частые вопросы.", "«Написать оператору» — вопрос и переписка уйдут вместе, можно приложить снимок экрана. Ответ придёт сюда.", "Функция сломалась по нашей вине — вернём кредиты."]
        }
    }

    var tip: String? {
        switch self {
        case .docEstimate: "Чем полнее документы — планы с размерами, разрезы, спецификации, ведомости проёмов и отделки, — тем точнее смета."
        case .design: "Ника подскажет на любом шаге: просто спросите."
        case .ar: "Камера ошибается на несколько сантиметров: перед закупкой и разметкой проверьте рулеткой."
        case .houseScan: "Лучше днём, в пасмурную погоду: резкие тени мешают. Съёмка — на iPhone Pro, начиная с 12 Pro."
        case .walkthrough: "Снимите все комнаты одним сканом («Следующая комната») — тогда прогулка пройдёт через двери по всему дому, а входная дверь выведет на улицу."
        case .photoScan: "Лучше всего — ровный дневной свет без резких теней. Блестящее, прозрачное и однотонное (стекло, зеркало, белая стена) снимается хуже."
        default: nil
        }
    }

    private var key: String { "intro.hidden.\(rawValue)" }
    private var seenKey: String { "intro.seen.\(rawValue)" }
    /// «Больше не показывать» из прежних версий — тоже «уже видели».
    var hidden: Bool { UserDefaults.standard.bool(forKey: key) }
    /// Памятку уже видели (открыли кнопкой или прочитали карточку «Как это работает»): карточка на экране дальше свёрнута.
    var seen: Bool { hidden || UserDefaults.standard.bool(forKey: seenKey) }
    func markSeen() { UserDefaults.standard.set(true, forKey: seenKey) }
    /// Открытые в этом запуске памятки (ведёт экран съёмки дома).
    static var seenThisLaunch: Set<String> = []
    /// Памятка на экране прямо сейчас: подсказка над шаром не тратит показ под ней.
    static var presenting = false

    /// Сама памятка не открывается нигде: человек пришёл по делу, а лист закрывал ему экран. Экраны, которые ещё спрашивают
    /// разрешения, получают «нет»; открывает её кнопка «Как работает».
    var mayAutoShow: Bool { false }

    /// «Показать подсказки заново»: карточки «Как это работает», подсказки студий, прогулки, скана, чертежей и уровня — как в первый раз.
    @MainActor static func resetAll() {
        let defaults = UserDefaults.standard
        for intro in allCases {
            defaults.removeObject(forKey: intro.key)
            defaults.removeObject(forKey: intro.seenKey)
            defaults.removeObject(forKey: "guide.expanded.\(intro.rawValue)")
        }
        for key in ["coach.proStudio", "coach.studio2", "coach.room3d", "studio.cameraHint.count", "studio.hint.roomMenu",
                    "liveStudio.hint", "walk.joystickUsed", "scanGuideSeen", "shoot.explained.item", "shoot.explained.heap",
                    "shoot.explained.yard", "sketch.coachSeen", "hint.drawings.pinch", "level.cameraTipSeen", "level.unitsTipSeen"] {
            defaults.removeObject(forKey: key)
        }
        StudioCatalogMemory.shared.forgetHint()
        seenThisLaunch = []
    }
}

struct FeatureIntroSheet: View {
    let intro: FeatureIntro
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Слайд листает человек — касанием или кнопкой: читают с разной скоростью, а по времени текст убегал.
    @State private var index = 0
    @State private var showText = false

    /// Слайды: шаги + совет в конце.
    private var slides: [String] { intro.steps + (intro.tip.map { [$0] } ?? []) }
    private var isLast: Bool { index >= slides.count - 1 }

    var body: some View {
        VStack(spacing: 0) {
            video
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(intro.localizedTitle).font(.system(size: 28, weight: .heavy, design: .default)).tracking(-0.8).foregroundStyle(Theme.ink)
                    Text(intro.summary.tr).font(.subheadline.weight(.medium)).foregroundStyle(Theme.captionInk)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        StatusTag(String(format: "Шагов: %lld".tr, intro.steps.count), kind: .accent, icon: "list.number")
                        if intro.tip != nil { StatusTag("Есть совет", kind: .info, icon: "lightbulb.fill") }
                    }
                    DisclosureGroup(isExpanded: $showText) {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(Array(intro.steps.enumerated()), id: \.offset) { i, step in
                                Button { jump(i) } label: {
                                    HStack(alignment: .top, spacing: 10) {
                                        Text("\(i + 1)").font(.footnote.weight(.bold)).foregroundStyle(i == index ? Theme.onAccent : Theme.onHero)
                                            .frame(width: 22, height: 22).background(i == index ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Theme.heroGradient), in: MaketPlate())
                                        Text(step.tr).font(.footnote).foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
                                        Spacer(minLength: 0)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.top, 8)
                    } label: { Text("Все шаги текстом").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink) }
                    .tint(Theme.orange)
                    .padding(14)
                    .softCard(radius: 18)
                }
                .padding(.horizontal, 22).padding(.top, 18)
            }
            actions
        }
        .screenBackground()
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(32)
        .onAppear {
            intro.markSeen()
            FeatureIntro.presenting = true
        }
        .onDisappear { FeatureIntro.presenting = false }
    }

    // MARK: Ролик

    private var video: some View {
        ZStack {
            stage
            LinearGradient(stops: [.init(color: Theme.heroShade.opacity(0.55), location: 0), .init(color: .clear, location: 0.2),
                                   .init(color: .clear, location: 0.42), .init(color: Theme.heroShade, location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 0) {
                // Полоски, как в «историях».
                HStack(spacing: 4) {
                    ForEach(slides.indices, id: \.self) { i in
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                MaketPlate().fill(.white.opacity(0.3))
                                MaketPlate().fill(.white).frame(width: i <= index ? g.size.width : 0)
                            }
                        }
                        .frame(height: 3)
                    }
                }
                .padding(.top, 16)
                HStack {
                    Label(intro.localizedTitle, systemImage: intro.icon).font(.footnote.weight(.bold)).foregroundStyle(.white).lineLimit(1)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .glassSurface(in: MaketPlate(), tone: .photo)
                    Spacer()
                }
                .padding(.top, 10)
                Spacer()
                // Значок шага — живой.
                GradientIconTile(IntroIcon.symbol(for: slides[index], fallback: intro.icon), palette: IconPalette.cycle(index), size: 64)
                    .symbolEffect(.bounce, value: index)
                    .padding(.bottom, 14)
                Text(index < intro.steps.count ? String(format: "Шаг %lld из %lld".tr, index + 1, intro.steps.count) : "Совет".tr)
                    .font(.footnote.weight(.heavy)).foregroundStyle(Theme.mint)
                Text(slides[index].tr).font(.system(.title3, design: .rounded, weight: .semibold)).foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 4)
                    .id(index).transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
                if slides.count > 1 {
                    Button { jump(isLast ? 0 : index + 1) } label: {
                        Label(isLast ? "Смотреть снова" : "Дальше", systemImage: isLast ? "arrow.counterclockwise" : "arrow.right").font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14).frame(minHeight: 44).foregroundStyle(.white)
                            .glassSurface(in: MaketPlate(), tone: .photo)
                    }
                    .padding(.top, 10)
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 22)
            // Касание справа — дальше, слева — назад. Низ с кнопкой не накрываем: иначе касание уходило в «назад».
            HStack(spacing: 0) {
                Color.clear.contentShape(Rectangle()).onTapGesture { jump(max(0, index - 1)) }
                Color.clear.contentShape(Rectangle()).onTapGesture { jump(min(slides.count - 1, index + 1)) }
            }
            .padding(.top, 70).padding(.bottom, 80)
            .accessibilityHidden(true)
        }
        .frame(height: 440)
        .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: 30, bottomTrailingRadius: 30, style: .continuous))
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: index)
        .accessibilityElement(children: .contain)
    }

    /// Картинка ролика: дом и прогулка — реалистичный «Дом в соснах», остальное — живая светлая иллюстрация.
    @ViewBuilder private var stage: some View {
        switch intro {
        case .walkthrough, .design, .roomScan, .roomMaterials, .apartment, .houseScan, .houseResult, .houseTwin, .proStudio, .roomStudio:
            PinesHeroVisual(paused: reduceMotion)
        default:
            FeatureScene(kind: intro.scene, paused: reduceMotion)
        }
    }

    private func jump(_ i: Int) {
        index = i
        Haptics.tap()
    }

    private var actions: some View {
        VStack(spacing: 6) {
            PrimaryButton(title: "Понятно, начнём", icon: "arrow.right") { dismiss() }
            Text("Открыть ещё раз — кнопка «Как работает» вверху экрана").font(.footnote).foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center).frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 24).padding(.top, 10).padding(.bottom, 8)
    }
}

/// Значок шага — по словам в тексте.
private enum IntroIcon {
    static func symbol(for text: String, fallback: String) -> String {
        let t = text.lowercased()
        let map: [(String, [String])] = [
            ("camera.fill", ["сним", "фото", "сфотограф"]), ("ruler", ["измер", "рулетк", "размер", "длин"]),
            ("doc.fill", ["pdf", "документ", "акт", "смет"]), ("sparkles", ["ии ", "ии.", "ии,", "сгенер", "нарису"]),
            ("hand.tap.fill", ["нажмите", "коснитесь", "выберите", "касанием"]), ("square.and.arrow.up", ["отправ", "поделит"]),
            ("checkmark.seal.fill", ["норм", "провер"]), ("cart.fill", ["купить", "закупк"]), ("lightbulb.fill", ["лучше", "совет", "днём", "точн"]),
            ("figure.walk", ["обойдите", "идите", "круг"]), ("iphone.gen3.radiowaves.left.and.right", ["поводите", "наведите", "телефон"]),
        ]
        return map.first { _, words in words.contains { t.contains($0) } }?.0 ?? fallback
    }
}

private struct OpenIntroKey: EnvironmentKey { static let defaultValue: (() -> Void)? = nil }

extension EnvironmentValues {
    /// Открыть памятку этого экрана; nil — памятки нет.
    var openIntro: (() -> Void)? {
        get { self[OpenIntroKey.self] }
        set { self[OpenIntroKey.self] = newValue }
    }
}

private struct FeatureIntroModifier: ViewModifier {
    let intro: FeatureIntro
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            // У экрана со своей шапкой системной полосы нет: памятка — строкой в его «Ещё» (`MaketTopBar`).
            .environment(\.openIntro, { shown = true })
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    // Подписанная кнопка, а не безымянный «?»: сразу видно, что за ней памятка по экрану.
                    Button { shown = true } label: {
                        Label("Как работает", systemImage: "questionmark.circle").labelStyle(.titleAndIcon)
                    }
                    .accessibilityLabel(Text("Как пользоваться"))
                }
            }
            .sheet(isPresented: $shown) { FeatureIntroSheet(intro: intro) }
    }
}

extension View {
    /// Памятка «как пользоваться» — кнопкой «Как работает» вверху экрана; сама не открывается. `auto` осталось от прежних
    /// вызовов и ничего не меняет.
    func featureIntro(_ intro: FeatureIntro, auto: Bool = false) -> some View { modifier(FeatureIntroModifier(intro: intro)) }
}

/// Памятка «как пользоваться» прямо на экране функции: шаги по порядку, совет и ролик.
/// Свёрнута в одну строку, когда человек её уже прочитал; раскрывается касанием.
struct FeatureGuideCard: View {
    let intro: FeatureIntro
    @State private var expanded: Bool
    @State private var showVideo = false

    init(_ intro: FeatureIntro) {
        self.intro = intro
        // Свёрнута в одну строку: главная кнопка экрана видна сразу. Раскрыли — так и останется.
        _expanded = State(initialValue: UserDefaults.standard.object(forKey: "guide.expanded.\(intro.rawValue)") as? Bool ?? false)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) { expanded.toggle() }
                UserDefaults.standard.set(expanded, forKey: "guide.expanded.\(intro.rawValue)")
                Haptics.tap()
            } label: {
                HStack(spacing: 12) {
                    GradientIconTile("list.number", palette: .teal, size: 36)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Как это работает").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                        // Свёрнутой — коротко и целиком: оборванная на полуслове строка ничего не объясняет.
                        Text((expanded ? intro.summary : "по шагам и на примере").tr).font(.footnote).multilineTextAlignment(.leading).foregroundStyle(Theme.muted)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.down").font(.caption.weight(.bold)).foregroundStyle(Theme.muted)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
                .padding(14).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(expanded ? "Свернуть" : "Развернуть")

            if expanded {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(intro.steps.enumerated()), id: \.offset) { i, step in
                        HStack(alignment: .top, spacing: 12) {
                            VStack(spacing: 0) {
                                Text("\(i + 1)").font(.footnote.weight(.bold)).foregroundStyle(Theme.onAccent)
                                    .frame(width: 24, height: 24).background(Theme.accentGradient, in: MaketPlate())
                                if i < intro.steps.count - 1 {
                                    Rectangle().fill(Theme.accentTint).frame(width: 2).frame(maxHeight: .infinity)
                                }
                            }
                            .frame(width: 34)
                            Text(step.tr).font(.subheadline).foregroundStyle(Theme.ink)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.top, 2).padding(.bottom, i < intro.steps.count - 1 ? 14 : 0)
                            Spacer(minLength: 0)
                        }
                    }
                    if let tip = intro.tip {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: "lightbulb.fill").font(.caption).foregroundStyle(Theme.pick).frame(width: 34)
                            Text(tip.tr).font(.footnote).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(.top, 14)
                    }
                    Button { showVideo = true } label: {
                        Label("Показать на примере", systemImage: "play.circle.fill").font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.accent).padding(.leading, 46).padding(.top, 14)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14).padding(.bottom, 16)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .softCard(radius: Theme.Radius.card)
        .sheet(isPresented: $showVideo) { FeatureIntroSheet(intro: intro) }
        // Карточка на экране — то же, что памятка: лист поверх неё уже не всплывает.
        .onAppear { intro.markSeen() }
    }
}
