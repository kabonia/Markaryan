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
        case .facade: "Рендер дома снаружи: фасад, крыша, забор и участок — по фото или по описанию."
        case .ar: "Длина, площадь пола и стены камерой iPhone."
        case .photoCount: "Сфотографируйте торцы арматуры, труб, досок или бруса — ИИ посчитает штуки в пачке."
        case .project: "Всё о вашем объекте: этапы, сколько потрачено из бюджета, задачи, фото скрытых работ и договорённости."
        case .billing: "Кредит — не заём: это монета, которой платят только за работу ИИ. Калькуляторы, скан и рулетка — бесплатно."
        case .marketEstimate: "Сколько стоит этот дизайн по ценам магазинов и мастеров вашего города: материалы и работы, от и до."
        case .houseScan: "Обойдите дом с iPhone — получите 3D‑модель с точными размерами стен и крыши, площади кровли и фасадов для сметы."
        case .acceptance: "Проверьте ремонт или новостройку сами: iPhone Pro меряет ровность по строительным нормам, ИИ находит замечания на фото, в конце — акт приёмки."
        case .quoteCheck: "Сфотографируйте смету мастера — сверим каждую строку с ценами города и покажем, где переплата и что забыли."
        case .receipt: "Сфотографируйте чек — сумма сама попадёт в траты объекта, перерасход виден сразу."
        case .photoRoom: "Нет iPhone Pro — размеры комнаты по фото, дальше материалы, цены и рендер."
        case .roomScan: "Обойдите комнату с iPhone — получите план со стенами, окнами и дверями за две минуты."
        case .roomMaterials: "Сколько купить плитки, клея, штукатурки и краски для этой комнаты — с ценами и картинкой с этой отделкой."
        case .purchase: "Все материалы объекта одним списком: одинаковое сложено, цены со ссылками, отметки «куплено»."
        case .houseEstimate: "Полная смета частного дома по размерам и материалам — по реальным ценам вашего города."
        case .metalEstimate: "Смета навеса, ангара или каркаса из металла по размерам — металл, работа и монтаж."
        case .houseResult: "Готовый макет дома: размеры, крыша, окна, площади — и сразу смета, рендер и отправка."
        case .parcel: "Площадь, категория земли и вид использования — из выписки ЕГРН; проверим, можно ли строить жилой дом."
        case .apartment: "Все комнаты квартиры вместе: общий план, площади и чертежи на всю квартиру."
        case .support: "Ника ответит сразу. Не помогло — напишите оператору: ответ придёт сюда."
        case .walkthrough: "Пройдитесь по своему дому или квартире с новым дизайном: по комнатам, через входную дверь — на террасу, к фасаду и во двор. Маршрут подскажет каждый шаг, а «Фото 360°» оденет всё в фотокачество."
        case .roomStudio: "Расставьте мебель, поменяйте отделку и получите рендер комнаты — всё на одном экране."
        case .proStudio: "Комната, квартира или дом целиком в 3D: внутри, снаружи и на плане. Мебель, стены, окна, отделка, свет и замеры — как в профессиональной программе."
        case .houseTwin: "Макет вашего дома в 3D: список материалов, теплопотери, чертежи и фото 360° — по одному обходу."
        case .photoScan: "3D‑копия предмета, кучи или двора, как на фото. Собирается прямо на iPhone, бесплатно: размеры касанием, объём кучи и машины на вывоз, просмотр в AR, файлы для Unreal Engine и Blender. Комнаты снимайте в «Скане комнаты»."
        }
    }

    var steps: [String] {
        switch self {
        case .home: AppTour.steps.map(\.line) // те же фразы, что в экскурсии «Что где»
        case .estimates: ["Есть документы (чертежи, задание, Excel) — «Смета по документам».", "Документов нет — «Полная смета объекта»: дом или металлоконструкции по параметрам.", "Всё сохранённое — в «Мои расчёты»."]
        case .docEstimate: ["Нажмите «Новая смета» и загрузите PDF, Excel, фото листов или напишите список работ.", "Для каждого файла выберите тип: АР, КР, ТЗ, смета или другое.", "Проверьте город и начисления (НДС, доставка, непредвиденные) и нажмите «Рассчитать».", "Расчёт идёт 5–15 минут — можно свернуть приложение, придёт уведомление.", "Готовую смету откройте в «Мои сметы»: разделы, закупка материалов, основания, PDF и Excel."]
        case .fullEstimate: ["Выберите тип объекта.", "Укажите площадь, этажность и запас.", "Отключите ненужные разделы — итог пересчитается.", "Сохраните или отправьте PDF."]
        case .calculators: ["Найдите калькулятор поиском или в разделах.", "Введите размеры — можно взять их из «Рулетки».", "Нажмите «Рассчитать» и сохраните результат."]
        case .calculator: ["Заполните поля — единицы указаны справа.", "Запас на подрезку уже предложен, его можно изменить.", "Цена необязательна: без неё посчитается только количество.", "После расчёта — PDF, сохранение и отправка."]
        case .design: ["Добавьте комнату: «Сканировать», «Обвести камерой», «Ввести размеры», «По картинке плана» или «Готовая комната».", "Проверьте план: стены, окна, двери — их можно поправить.", "На шаге «Дизайн» выберите стиль и назначение помещения.", "На шаге «Результат» — визуализации, PDF‑презентация, чертежи и смета по рынку.", "Можно добавить свои материалы и товары — плитку, сантехнику, фасад — ИИ поставит именно их."]
        case .photoDesign: ["Снимите помещение или выберите фото из галереи.", "Укажите, что на фото, и режим: новый дизайн или только правки.", "Выберите стиль, напишите пожелания, при желании добавьте свои материалы.", "Нажмите «Сгенерировать» — через минуту будет вариант; можно уточнять словами."]
        case .facade: ["Загрузите фото дома или участка или опишите идею.", "Выберите стиль и что изменить.", "Получите визуализацию и уточняйте словами."]
        case .ar: ["Наведите камеру на пол или стену и медленно ведите iPhone — крестик станет жёлтым.", "Наведите крестик на начало и отметьте точку, потом — на конец: появится длина.", "«Площадь»: отметьте углы пола по кругу, у стены — два нижних угла и верх. Потом — «Готово».", "Размер сразу подставится в калькулятор. Перед закупкой проверьте обычной рулеткой."]
        case .photoCount: ["Снимите пачку строго с торца, при хорошем свете.", "Выберите, что считать, — ИИ отметит каждую штуку.", "Касанием добавьте или уберите метку, если ИИ ошибся."]
        case .project: ["Выберите объект вверху или создайте новый — всё дальше сохранится в нём.", "«Бюджет»: впишите свой лимит — увидите, укладывается ли смета и где перерасход.", "«Путь объекта» показывает, что сделано: обмер, материалы, смета, дизайн, закупка, приёмка, работы.", "Скажите голосом: «Потратил 20 тысяч на плитку» или «Задача купить клей».", "Задачи, фото и журнал решений хранятся на этом iPhone."]
        case .billing: ["Цена работы видна до запуска — на самой кнопке.", "ИИ не справился — кредиты возвращаются сами. Вышло дешевле — вернём разницу.", "Пополнить — на этом экране, через App Store. Купленные кредиты не сгорают."]
        case .houseScan: [
            "По желанию сначала «Участок»: площадь, категория земли и вид использования из выписки ЕГРН.",
            "«Начать обход»: идите вокруг дома в 4–8 м от стен, камера — на стены. Кольцо вверху показывает, что уже снято.",
            "Второй круг — дальше от дома, камеру поднимите на крышу и фронтоны. Подсказка скажет, если что‑то пропущено.",
            "Последний круг — телефон наклонён к земле в 2–3 м от стен: снимем рельеф участка, машины и деревья вокруг.",
            "«Готово» — введите длину одной стены, измеренную рулеткой: так проверим точность.",
            "Через 1–3 минуты макет появится в «Мои макеты дома»: размеры с метками «измерено / по фото», крыша и площади.",
        ]
        case .marketEstimate: ["Смета считается по материалам и площадям вашей концепции.", "У каждой цены — пример товара и ссылки на источники.", "«Обычно» — типичная цена; вилка — от недорогих до дорогих предложений.", "Отправьте смету или запросите цену у партнёров."]
        case .acceptance: ["Впишите комнату и выберите, что проверяете: стену, пол или потолок.", "Встаньте в метре, держите телефон неподвижно и нажмите «Измерить» — появится цветная карта.", "Зелёное — в норме, красное — горб, синее — яма. Цифры в мм рядом с нормой.", "Снимите подозрительные места — ИИ отметит дефекты на фото.", "«Акт осмотра» — PDF для застройщика или бригады; замечания станут задачами."]
        case .quoteCheck: ["Сфотографируйте смету подрядчика или загрузите PDF — до 4 страниц.", "Нажмите «Проверить смету» — ИИ перепишет строки и найдёт цены города.", "Красное — завышено, зелёное — в рынке; сверху — сумма переплаты.", "«Возможно, забыли» — что спросить у подрядчика. «Отправить разбор» — для торга."]
        case .receipt: ["Нажмите «Снять чек» и сфотографируйте его целиком.", "С QR‑кодом — бесплатно: сумму и дату возьмём из кода. Без него чек прочитает ИИ.", "Выберите, куда записать, и нажмите «Добавить в „Потрачено“»: сумма появится в этой статье."]
        case .photoRoom: ["Снимите комнату из угла, чтобы были видны пол, потолок и дверь.", "«Оценить размеры» — ИИ посчитает длину, ширину и высоту.", "Поправьте цифры, если мерили рулеткой, и нажмите «Создать комнату».", "Откроется комната с материалами, ценами и визуализацией."]
        case .roomScan: ["Включите свет, нажмите «Начать скан комнаты» и медленно идите вдоль стен — в 1–1,5 м от них, телефон на уровне груди.", "Наведите камеру на все стены, окна и двери, потом — на пол и потолок.", "Когда всё снято, появится «Комната снята» и iPhone дважды толкнёт в руку. Нажмите «Готово».", "Скажите, что это за комната, проверьте места с «?» и сохраните: откроется её страница — размеры, дизайн, смета."]
        case .roomMaterials: ["Выберите тип помещения — работы подставятся сами.", "Включите нужные работы и формат плитки — материалы посчитаются сразу.", "«Цены в вашем городе» — у каждой позиции ссылка на магазин.", "«Показать комнату с этой отделкой» — картинка и шторка «до / после».", "«Отправить» — список с ценами; «В бюджет объекта» — сумма в план."]
        case .purchase: ["Материалы приходят из комнат с открытым расчётом и из расчётов, добавленных в объект.", "Коснитесь кружка слева — товар куплен. Коснитесь строки — цена, где купить, удалить.", "«Заявка в магазин» — отправим магазину список, цены он назовёт сам.", "«Отправить список» — в мессенджер себе или мастеру."]
        case .houseEstimate: ["Укажите длину, ширину и этажность.", "Выберите фундамент, стены, кровлю, фасад и отделку кнопками.", "«Рассчитать смету» — разделы, материалы, работы и диапазон рынка.", "Ниже — «Дом с этой отделкой»: картинка с выбранными фасадом и кровлей."]
        case .metalEstimate: ["Выберите тип конструкции и укажите размеры.", "Отметьте покрытие и окраску.", "«Рассчитать» — тонны металла, работа, монтаж и цены города."]
        case .houseResult: ["Крутите 3D‑модель пальцем — выберите ракурс для картинки.", "«Смета по этим размерам»: выберите стены, фасад и кровлю — и «Посчитать смету».", "«Показать дом с этой отделкой» — картинка по вашей модели, шторка «до / после».", "Ниже — размеры с метками «измерено / по фото», крыша, окна и площади для сметы.", "«Сохранить в объект» и «Отправить размеры и смету»."]
        case .parcel: ["Возьмите выписку ЕГРН или договор на участок.", "Введите площадь, категорию земли и вид использования.", "Приложение проверит, можно ли строить жилой дом."]
        case .apartment: ["Отсканируйте комнаты по очереди — они соберутся в квартиру.", "Поправьте расположение комнат, если нужно.", "Откройте общий план и чертежи на всю квартиру."]
        case .walkthrough: ["Сначала идёт авто‑прогулка по комнатам — просто смотрите. Коснитесь экрана — и идите сами.", "Джойстик слева — идти, палец по экрану — смотреть, двойное касание пола — подойти.", "Карточка «Шаг N из 6» ведёт по маршруту: осмотреться → к входной двери → на улицу → терраса → фасад → двор. Жёлтая метка показывает цель, «Провести» — дойдёт за вас.", "Внизу — быстрые переходы: «В дом», «К двери», «Терраса», «Фасад», «Двор». Мини‑карта в углу: нажмите — и перейдите в любую точку.", "«Фото 360° комнат» — комнаты в фотокачестве; на улице «Фото 360° улицы» рисует фасад, террасу и двор. «3D‑модель / Фото 360°» — переключить вид.", "«Снять» — видеоролик прогулки, фото 4K этого вида и видео для соцсетей и объявления. Ходить по 3D — бесплатно; что рисует ИИ — цена видна до нажатия."]
        case .roomStudio: ["«3D» — двигайте мебель пальцем: один палец — крутить вид, предмет — тянуть.", "«План» — точная расстановка сверху, с размерами.", "«Рендер» — ИИ рисует комнату в фотокачестве по вашей расстановке; цена видна до нажатия.", "Внизу — инструменты: добавить предмет, отделка стен и пола, прогулка по комнате."]
        case .proStudio: ["Справа — панель: «2D / 3D» переключает план и объём, «Рендер» — фотореалистичная картинка; ниже — этажи, смета и «Ещё»: прогулка, свет и ракурс.", "Внизу — вкладки: комнаты, стены и проёмы, мебель, отделка, поиск. Коснитесь предмета в списке — он встанет в центр комнаты.", "Нажмите на предмет в комнате — над ним появится меню: повернуть, заменить ткань, удалить. Цена сразу попадёт в смету.", "В 3D разведите пальцы — камера опустится к глазам. Всё сохраняется само."]
        case .houseTwin: ["«3D» — крутите дом, меняйте фасад, кровлю и окна, ставьте предметы на участок.", "«Ведомость» — материалы и объёмы по вашему дому.", "«Энергия» — теплопотери и что утеплить в первую очередь.", "«Чертежи» — фасады и планы в PDF."]
        case .photoScan: ["Выберите, что снимаете: «Предмет» (мебель, техника, деталь), «Куча или яма» (песок, грунт, мусор) или «Территория» (двор, участок, фасад).", "Медленно обходите по кругу, телефон — на предмет. Кольцо внизу показывает, что уже снято.", "Пройдите ещё круг выше или ниже — модель будет точнее. Затем «Готово — собрать модель».", "Через 2–10 минут модель готова: крутите пальцем, «Замер» — касайтесь двух точек.", "«Объём» — коснитесь кучи: кубометры над землёй, сколько КамАЗов и сколько стоит вывоз.", "AR — поставить модель в комнату; USDZ и OBJ — в Unreal Engine, Blender, SketchUp; ИИ‑стиль — кадр как в игре или кино."]
        case .support: ["Спросите своими словами — ответ сразу, днём и ночью.", "Ниже — видеоуроки, инструкции и частые вопросы.", "«Написать оператору» — вопрос и переписка уйдут вместе, можно приложить снимок экрана. Ответ придёт сюда.", "Функция сломалась по нашей вине — вернём кредиты."]
        }
    }

    var tip: String? {
        switch self {
        case .docEstimate: "Чем полнее документы — планы с размерами, разрезы, спецификации, ведомости проёмов и отделки, — тем точнее смета."
        case .design: "Ника подскажет на любом шаге: просто спросите."
        case .ar: "Камера ошибается на несколько сантиметров: перед закупкой и разметкой проверьте рулеткой."
        case .houseScan: "Снимайте днём, лучше в пасмурную погоду. На iPhone Pro точность — сантиметры; на обычном — ±2–5 %, и тогда рулетка обязательна."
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

    /// «Показать подсказки заново»: карточки «Как это работает», подсказки студий, скана, шара и Siri — как в первый раз.
    static func resetAll() {
        let defaults = UserDefaults.standard
        for intro in allCases {
            defaults.removeObject(forKey: intro.key)
            defaults.removeObject(forKey: intro.seenKey)
            defaults.removeObject(forKey: "guide.expanded.\(intro.rawValue)")
        }
        for key in ["coach.proStudio", "coach.studio2", "coach.roomStudio", "coach.room3d", "studio.cameraHint.count",
                    "studioNavHintShown", "scanGuideSeen", "voiceHintShows", "siriTipHidden"] {
            defaults.removeObject(forKey: key)
        }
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

private struct FeatureIntroModifier: ViewModifier {
    let intro: FeatureIntro
    @State private var shown = false

    func body(content: Content) -> some View {
        content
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
        // В первый раз — раскрыта (вместо всплывающего листа), дальше — как человек оставил, по умолчанию свёрнута.
        _expanded = State(initialValue: UserDefaults.standard.object(forKey: "guide.expanded.\(intro.rawValue)") as? Bool ?? !intro.seen)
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
                        Text(intro.summary.tr).font(.footnote).lineLimit(expanded ? nil : 1).multilineTextAlignment(.leading).foregroundStyle(Theme.muted)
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
                            .foregroundStyle(Theme.orange).padding(.leading, 46).padding(.top, 14)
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
