import SwiftUI
import AVFoundation

// MARK: - First-use explanations: what a function does and how to use it — pops up once, then by «?»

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
        case .receipt: "receipt.fill"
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

    /// Заголовок на языке приложения; название приложения — из `Brand.name`, как на экране «Домой».
    var localizedTitle: String { self == .home ? String(format: title.tr, Brand.name) : title.tr }

    /// Ключ перевода заголовка (у `.home` — с местом для названия приложения).
    var title: String {
        switch self {
        case .home: "Добро пожаловать в %@"
        case .estimates: "Сметы"
        case .docEstimate: "Смета по документам"
        case .fullEstimate: "Типовая смета объекта"
        case .calculators: "Калькуляторы материалов"
        case .calculator: "Как считать калькулятором"
        case .design: "Дизайн помещения"
        case .photoDesign: "Дизайн по фото"
        case .facade: "Фасад и участок"
        case .ar: "AR‑рулетка"
        case .photoCount: "Счёт по фото"
        case .project: "Мой объект"
        case .billing: "Тарифы и баланс"
        case .marketEstimate: "Смета по рыночным ценам"
        case .houseScan: "Макет дома снаружи"
        case .acceptance: "Приёмка без приёмщика"
        case .quoteCheck: "Проверка сметы подрядчика"
        case .receipt: "Чек → в бюджет"
        case .photoRoom: "Размеры и материалы по фото"
        case .roomScan: "Скан комнаты"
        case .roomMaterials: "Материалы, цены и визуализация"
        case .purchase: "Закупка объекта"
        case .houseEstimate: "Смета дома"
        case .metalEstimate: "Металлоконструкции"
        case .houseResult: "Макет дома"
        case .parcel: "Участок"
        case .apartment: "Квартира целиком"
        case .support: "Поддержка"
        case .photoScan: "Скан предметов и участка"
        case .walkthrough: "Прогулка"
        case .roomStudio: "Студия комнаты"
        case .proStudio: "3D‑студия"
        case .houseTwin: "Цифровой двойник дома"
        }
    }

    var summary: String {
        switch self {
        case .home: "Приложение для тех, кто строит и ремонтирует: сметы по проекту, дизайн интерьера, расчёт материалов и замеры камерой."
        case .estimates: "Все способы узнать стоимость работ и материалов: по документам, по площади или по сохранённым расчётам."
        case .docEstimate: "Профессиональная смета по вашим документам: объёмы работ, материалы с нормами расхода и цены вашего города со ссылками на источники."
        case .fullEstimate: "Смета дома или металлоконструкций по параметрам: размеры, материалы и реальные цены вашего города — когда документов ещё нет."
        case .calculators: "Сколько материала нужно и сколько он стоит: бетон, плитка, кладка, кровля, штукатурка и другое."
        case .calculator: "Введите размеры — калькулятор посчитает количество с запасом, упаковки и стоимость."
        case .design: "Отсканируйте помещение iPhone Pro или сфотографируйте — получите план, стиль, фотореалистичные визуализации, чертежи и смету дизайн‑проекта."
        case .photoDesign: "Сфотографируйте комнату, кухню или санузел — ИИ покажет её в новом стиле или изменит только то, что вы напишете."
        case .facade: "Визуализация дома снаружи: фасад, крыша, забор, ландшафт — по фото участка или по описанию."
        case .ar: "Измерение длин, площадей и периметра камерой iPhone — без рулетки."
        case .photoCount: "Сфотографируйте торцы арматуры, труб, досок или бруса — ИИ посчитает штуки в пачке."
        case .project: "Всё о вашем объекте: этапы, бюджет план/факт, задачи, фото скрытых работ и журнал решений."
        case .billing: "Баланс кредитов, подписка и цены платных функций. Калькуляторы, замеры и типовые сметы — бесплатно."
        case .marketEstimate: "Стоимость дизайн‑проекта по реальным ценам магазинов и мастеров вашего города: материалы и работы с вилкой цен."
        case .houseScan: "Обойдите дом с iPhone — получите 3D‑модель с точными размерами стен и крыши, площади кровли и фасадов для сметы."
        case .acceptance: "Проверьте ремонт или новостройку сами: iPhone Pro меряет ровность по нормам СП, ИИ находит дефекты на фото, в конце — акт осмотра."
        case .quoteCheck: "Сфотографируйте смету подрядчика — сверим каждую строку с ценами города и покажем переплату и забытое."
        case .receipt: "Сфотографируйте чек — сумма сама попадёт в траты объекта, перерасход виден сразу."
        case .photoRoom: "Нет iPhone Pro — размеры комнаты по фото, дальше материалы, цены и визуализация."
        case .roomScan: "Обойдите комнату с iPhone — получите точный план со стенами, окнами и дверями за минуту."
        case .roomMaterials: "Сколько купить плитки, клея, штукатурки и краски для этой комнаты — с ценами и картинкой с этой отделкой."
        case .purchase: "Все материалы объекта одним списком: одинаковое сложено, цены со ссылками, отметки «куплено»."
        case .houseEstimate: "Полная смета частного дома по размерам и материалам — по реальным ценам вашего города."
        case .metalEstimate: "Смета навеса, ангара или каркаса из металла по размерам — металл, работа и монтаж."
        case .houseResult: "Готовый макет дома: размеры, крыша, окна, площади — и сразу смета, визуализация и отправка."
        case .parcel: "Площадь, категория земли и вид использования — из выписки ЕГРН; проверим, можно ли строить жилой дом."
        case .apartment: "Все комнаты квартиры вместе: общий план, площади и чертежи на всю квартиру."
        case .support: "Помощник поддержки ответит сразу. Не помогло — позовите оператора: ответ придёт сюда."
        case .walkthrough: "Пройдитесь по своему дому или квартире с новым дизайном: по комнатам, через входную дверь — на террасу, к фасаду и во двор. Маршрут подскажет каждый шаг, а «Фото 360°» оденет всё в фотокачество."
        case .roomStudio: "Расставьте мебель, поменяйте отделку и получите фотореалистичный рендер комнаты — всё на одном экране."
        case .proStudio: "Комната, квартира или дом целиком в 3D: внутри, снаружи и на плане. Мебель, стены, окна, отделка, свет и замеры — как в профессиональной программе."
        case .houseTwin: "3D‑копия вашего дома: ведомость материалов, теплопотери, чертежи и фото 360° — по одному обходу."
        case .photoScan: "3D‑копия предмета, кучи или двора с фотографической текстурой. Собирается прямо на iPhone, бесплатно: замеры пальцем, объём кучи и машины вывоза, AR и выгрузка в Unreal Engine и Blender. Комнаты снимайте в «Скане комнаты»."
        }
    }

    var steps: [String] {
        switch self {
        case .home: ["Сверху — объект (касание — другой или новый), город для цен и «День / Вечер».", "Большая картинка — ваш рендер или 3D‑модель с комнатами; касание открывает 3D‑студию. Пока своего нет — пример «Дом в соснах».", "Ниже — цифры проекта, «Прогулка», «3D», «Смета» и одно дело «Сейчас»; «Новый проект» — скан, размеры по фото, дизайн по фото, шаблон; «Все способы» — все функции.", "Внизу — Дом, Студия, Работы и Деньги; строка над ними — голосовой помощник: нажмите и скажите, что сделать.", "Слева вверху — аватар профиля: настройки, поддержка и помощь; справа — баланс кредитов."]
        case .estimates: ["Есть документы (чертежи, задание, Excel) — «Смета по документам».", "Документов нет — «Полная смета объекта»: дом или металлоконструкции по параметрам.", "Всё сохранённое — в «Мои расчёты»."]
        case .docEstimate: ["Нажмите «Новая смета» и загрузите PDF, Excel, фото листов или напишите список работ.", "Для каждого файла выберите тип: АР, КР, ТЗ, смета или другое.", "Проверьте город и начисления (НДС, доставка, непредвиденные) и нажмите «Рассчитать».", "Расчёт идёт 5–15 минут — можно свернуть приложение, придёт уведомление.", "Готовую смету откройте в «Мои сметы»: разделы, закупка материалов, основания, PDF и Excel."]
        case .fullEstimate: ["Выберите тип объекта.", "Укажите площадь, этажность и запас.", "Отключите ненужные разделы — итог пересчитается.", "Сохраните или отправьте PDF."]
        case .calculators: ["Найдите калькулятор поиском или в разделах.", "Введите размеры — можно взять их из AR‑рулетки.", "Нажмите «Рассчитать» и сохраните результат."]
        case .calculator: ["Заполните поля — единицы указаны справа.", "Запас на подрезку уже предложен, его можно изменить.", "Цена необязательна: без неё посчитается только количество.", "После расчёта — PDF, сохранение и отправка."]
        case .design: ["Добавьте комнату: «Сканировать», «Обвести камерой», «Ввести размеры», «По картинке плана» или «Готовая комната».", "Проверьте план: стены, окна, двери — их можно поправить.", "На шаге «Дизайн» выберите стиль и назначение помещения.", "На шаге «Результат» — визуализации, PDF‑презентация, чертежи и смета по рынку.", "Можно добавить свои материалы и товары — плитку, сантехнику, фасад — ИИ поставит именно их."]
        case .photoDesign: ["Снимите помещение или выберите фото из галереи.", "Укажите, что на фото, и режим: новый дизайн или только правки.", "Выберите стиль, напишите пожелания, при желании добавьте свои материалы.", "Нажмите «Сгенерировать» — через минуту будет вариант; можно уточнять словами."]
        case .facade: ["Загрузите фото дома или участка или опишите идею.", "Выберите стиль и что изменить.", "Получите визуализацию и уточняйте словами."]
        case .ar: ["Медленно поведите телефоном по полу, пока не появится сетка.", "Наведите центр экрана на начало и нажмите «+».", "Поставьте следующую точку — появится длина; замкните контур для площади.", "Размер можно сразу передать в калькулятор. Перепроверяйте рулеткой перед закупкой."]
        case .photoCount: ["Снимите пачку строго с торца, при хорошем свете.", "Выберите, что считать, — ИИ отметит каждую штуку.", "Касанием добавьте или уберите метку, если ИИ ошибся."]
        case .project: ["Выберите объект вверху или создайте новый — всё дальше сохранится в нём.", "«Бюджет»: впишите свой лимит — увидите, укладывается ли смета и где перерасход.", "«Путь объекта» показывает, что сделано: обмер, материалы, смета, дизайн, закупка, приёмка, работы.", "Скажите голосом: «Потратил 20 тысяч на плитку» или «Задача купить клей».", "Задачи, фото и журнал решений хранятся на этом iPhone."]
        case .billing: ["Кредиты списываются только за функции ИИ — цена указана в списке ниже.", "Если ИИ не справился, кредиты возвращаются автоматически.", "Пополнить баланс или оформить подписку можно на этом экране."]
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
        case .receipt: ["Нажмите «Снять чек» и сфотографируйте его целиком.", "«Прочитать чек» — ИИ найдёт магазин, сумму и статью бюджета.", "Проверьте статью и нажмите «Добавить в „Потрачено“» — бюджет объекта обновится."]
        case .photoRoom: ["Снимите комнату из угла, чтобы были видны пол, потолок и дверь.", "«Оценить размеры» — ИИ посчитает длину, ширину и высоту.", "Поправьте цифры, если мерили рулеткой, и нажмите «Создать комнату».", "Откроется комната с материалами, ценами и визуализацией."]
        case .roomScan: ["Нажмите «Начать скан» и медленно обойдите комнату по периметру — в 1–1,5 м от стен, телефон на уровне груди.", "Наведите камеру на все стены, окна и двери — они появятся на плане.", "Пропущенное место подсветится — подойдите и доснимите.", "«Готово» — откроется комната: размеры, материалы, цены и дизайн на одной странице."]
        case .roomMaterials: ["Выберите тип помещения — работы подставятся сами.", "Включите нужные работы и формат плитки — материалы посчитаются сразу.", "«Цены в вашем городе» — у каждой позиции ссылка на магазин.", "«Показать комнату с этой отделкой» — картинка и шторка «до / после».", "«Отправить» — список с ценами; «В бюджет объекта» — сумма в план."]
        case .purchase: ["Материалы приходят из комнат с открытым расчётом и из расчётов, добавленных в объект.", "Коснитесь строки, когда купили, — она зачеркнётся.", "Удержите строку → «Где купить» — магазины и ссылки на товар. «Заявка в магазин» — цены назовёт магазин.", "«Отправить список» — в мессенджер себе или прорабу."]
        case .houseEstimate: ["Укажите длину, ширину и этажность.", "Выберите фундамент, стены, кровлю, фасад и отделку кнопками.", "«Рассчитать смету» — разделы, материалы, работы и диапазон рынка.", "Ниже — «Дом с этой отделкой»: картинка с выбранными фасадом и кровлей."]
        case .metalEstimate: ["Выберите тип конструкции и укажите размеры.", "Отметьте покрытие и окраску.", "«Рассчитать» — тонны металла, работа, монтаж и цены города."]
        case .houseResult: ["Крутите 3D‑модель пальцем — выберите ракурс для картинки.", "«Смета по этим размерам»: выберите стены, фасад и кровлю — и «Посчитать смету».", "«Показать дом с этой отделкой» — картинка по вашей модели, шторка «до / после».", "Ниже — размеры с метками «измерено / по фото», крыша, окна и площади для сметы.", "«Сохранить в объект» и «Отправить размеры и смету»."]
        case .parcel: ["Возьмите выписку ЕГРН или договор на участок.", "Введите площадь, категорию земли и вид использования.", "Приложение проверит, можно ли строить жилой дом."]
        case .apartment: ["Отсканируйте комнаты по очереди — они соберутся в квартиру.", "Поправьте расположение комнат, если нужно.", "Откройте общий план и чертежи на всю квартиру."]
        case .walkthrough: ["Сначала идёт авто‑прогулка по комнатам — просто смотрите. Коснитесь экрана — и идите сами.", "Джойстик слева — идти, палец по экрану — смотреть, двойное касание пола — подойти.", "Карточка «Шаг N из 6» ведёт по маршруту: осмотреться → к входной двери → на улицу → терраса → фасад → двор. Золотая метка показывает цель, «Провести» — дойдёт за вас.", "Внизу — быстрые переходы: «В дом», «К двери», «Терраса», «Фасад», «Двор». Мини‑карта в углу: нажмите — и перейдите в любую точку.", "«Фото 360° комнат» — комнаты в фотокачестве; на улице «Фото 360° улицы» рисует фасад, террасу и двор. «3D‑модель / Фото 360°» — переключить вид.", "«Снять» — видеоролик прогулки, фото 4K этого вида и видео для соцсетей и объявления. Ходить по 3D — бесплатно; что рисует ИИ — цена видна до нажатия."]
        case .roomStudio: ["«3D» — двигайте мебель пальцем: один палец — крутить вид, предмет — тянуть.", "«План» — точная расстановка сверху, с размерами.", "«Рендер» — ИИ рисует комнату в фотокачестве по вашей расстановке; цена видна до нажатия.", "Внизу — инструменты: добавить предмет, отделка стен и пола, прогулка по комнате."]
        case .proStudio: ["Справа — панель: «2D / 3D» переключает план и объём, «Рендер» — фотореалистичная картинка; ниже — этажи, смета и «Ещё»: прогулка, свет и ракурс.", "Внизу — вкладки: комнаты, стены и проёмы, мебель, отделка, поиск. Коснитесь предмета в списке — он встанет в центр комнаты.", "Нажмите на предмет в комнате — над ним появится меню: повернуть, заменить ткань, удалить. Цена сразу попадёт в смету.", "В 3D разведите пальцы — камера опустится к глазам. Всё сохраняется само."]
        case .houseTwin: ["«3D» — крутите дом, меняйте фасад, кровлю и окна, ставьте предметы на участок.", "«Ведомость» — материалы и объёмы по вашему дому.", "«Энергия» — теплопотери и что утеплить в первую очередь.", "«Чертежи» — фасады и планы в PDF."]
        case .photoScan: ["Выберите, что снимаете: «Предмет» (мебель, техника, деталь), «Куча или яма» (песок, грунт, мусор) или «Территория» (двор, участок, фасад).", "Медленно обходите по кругу, телефон — на предмет. Кольцо внизу показывает, что уже снято.", "Пройдите ещё круг выше или ниже — модель будет точнее. Затем «Готово — собрать модель».", "Через 2–10 минут модель готова: крутите пальцем, «Замер» — касайтесь двух точек.", "«Объём» — коснитесь кучи: кубометры над землёй, сколько КамАЗов и сколько стоит вывоз.", "AR — поставить модель в комнату; USDZ и OBJ — в Unreal Engine, Blender, SketchUp; ИИ‑стиль — кадр как в игре или кино."]
        case .support: ["Спросите помощника поддержки — он ответит сразу, днём и ночью.", "Не помогло — «Позвать оператора»: вопрос и переписка уйдут вместе, можно приложить снимок экрана.", "Ответ оператора появится здесь, а на аватаре профиля справа вверху загорится значок.", "Если функция сломалась по нашей вине — вернём кредиты."]
        }
    }

    var tip: String? {
        switch self {
        case .docEstimate: "Чем полнее документы — планы с размерами, разрезы, спецификации, ведомости проёмов и отделки, — тем точнее смета."
        case .design: "Голосовой помощник — шар внизу посередине — подскажет на любом шаге: просто спросите."
        case .ar: "AR‑замер приблизительный: для закупки и разметки перепроверяйте рулеткой."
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
    /// Памятку уже видели (сама всплыла, открыли «?» или прочитали карточку «Как это работает»):
    /// сама больше не всплывает — только по кнопке.
    var seen: Bool { hidden || UserDefaults.standard.bool(forKey: seenKey) }
    func markSeen() { UserDefaults.standard.set(true, forKey: seenKey) }
    /// Уже всплывала в этом запуске (экран открыли повторно, пока первая не закрыта).
    static var seenThisLaunch: Set<String> = []
    /// Памятка на экране прямо сейчас: другая не всплывает поверх, подсказка над шаром не тратит показ под ней.
    static var presenting = false

    /// Сама памятка всплывает один раз: если её ещё не видели, знакомство с приложением пройдено,
    /// не идёт экскурсия (и не ждёт ответа её предложение) и поверх не открыта другая памятка.
    @MainActor var mayAutoShow: Bool {
        #if DEBUG
        if ScreenshotRoute.current != nil { return false }
        #endif
        let defaults = UserDefaults.standard
        return !seen && !Self.seenThisLaunch.contains(rawValue) && !Self.presenting
            && defaults.bool(forKey: "onboardingCompleted")
            && defaults.integer(forKey: "onboardingVersion") >= LaunchGateView.onboardingCurrent
            && HelperCenter.shared.tourStep == nil
    }

    /// «Профиль → Как пользоваться → Показать подсказки заново»: памятки, подсказки студий, скана, шара и Siri — как в первый раз.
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
    /// Озвучки нет: инструкции — текстом и анимацией.
    private let voiceOn = false
    @State private var index = 0
    /// Перезапуск того же шага («назад» на первом, касание текущего шага): новый id задачи отменяет прежний цикл.
    @State private var run = 0
    @State private var progress: Double = 0
    @State private var playing = true
    @State private var finished = false
    @State private var showText = false
    @StateObject private var voice = IntroVoice()

    /// Слайды ролика: шаги + совет в конце.
    private var slides: [String] { intro.steps + (intro.tip.map { [$0] } ?? []) }
    private func duration(_ i: Int) -> Double { min(7, 2.6 + Double(slides[i].tr.count) * 0.045) }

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
                                        Text("\(i + 1)").font(.caption.weight(.bold)).foregroundStyle(.white)
                                            .frame(width: 22, height: 22).background(i == index ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Theme.heroGradient), in: Circle())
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
        .task(id: PlayKey(index: index, run: run)) { await play() }
        .onAppear {
            intro.markSeen()
            FeatureIntro.presenting = true
        }
        .onDisappear {
            FeatureIntro.presenting = false
            voice.stop()
        }
    }

    // MARK: Ролик

    private var video: some View {
        ZStack {
            stage.scaleEffect(reduceMotion ? 1 : 1 + progress * 0.06)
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
                                Capsule().fill(.white.opacity(0.3))
                                Capsule().fill(.white).frame(width: g.size.width * (i < index ? 1 : i == index ? progress : 0))
                            }
                        }
                        .frame(height: 3)
                    }
                }
                .padding(.top, 16)
                HStack {
                    Label(intro.localizedTitle, systemImage: intro.icon).font(.caption.weight(.bold)).foregroundStyle(.white).lineLimit(1)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .glassSurface(in: Capsule(), tone: .photo)
                    Spacer()
                }
                .padding(.top, 10)
                Spacer()
                // Значок шага — живой.
                GradientIconTile(IntroVoice.icon(for: slides[index], fallback: intro.icon), palette: IconPalette.cycle(index), size: 64)
                    .symbolEffect(.bounce, value: index)
                    .padding(.bottom, 14)
                Text(index < intro.steps.count ? "ШАГ \(index + 1) ИЗ \(intro.steps.count)" : "СОВЕТ")
                    .font(.caption2.weight(.heavy)).tracking(1.6).foregroundStyle(Theme.mint)
                Text(slides[index].tr).font(.system(.title3, design: .rounded, weight: .semibold)).foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 4)
                    .id(index).transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
                if finished {
                    Button { jump(0) } label: {
                        Label("Смотреть снова", systemImage: "arrow.counterclockwise").font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14).padding(.vertical, 8).foregroundStyle(.white)
                            .glassSurface(in: Capsule(), tone: .photo)
                    }
                    .padding(.top, 10)
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 22)
            // Касание справа — дальше, слева — назад; удержание — пауза.
            HStack(spacing: 0) {
                Color.clear.contentShape(Rectangle()).onTapGesture { jump(max(0, index - 1)) }
                Color.clear.contentShape(Rectangle()).onTapGesture { jump(min(slides.count - 1, index + 1)) }
            }
            .padding(.top, 70)
            // Готово — низ с кнопкой «Повторить» не накрываем (иначе касание уходило в «назад»).
            .padding(.bottom, finished ? 72 : 0)
            .onLongPressGesture(minimumDuration: 0.25, pressing: { down in playing = !down; if down { voice.pause() } else { voice.resume() } }, perform: {})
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
            PinesHeroVisual(paused: !playing)
        default:
            FeatureScene(kind: intro.scene, paused: !playing)
        }
    }

    private struct PlayKey: Hashable { let index: Int; let run: Int }

    private func jump(_ i: Int) {
        finished = false
        if i == index { run &+= 1 } else { index = i }
        Haptics.tap()
    }

    /// Шаг ролика: голос и полоска; дальше — следующий шаг.
    private func play() async {
        progress = 0
        guard slides.indices.contains(index) else { return }
        if voiceOn { voice.say(slides[index].tr) }
        let total = duration(index)
        let tick = 0.05
        var elapsed = 0.0
        while elapsed < total {
            try? await Task.sleep(for: .seconds(tick))
            if Task.isCancelled { return }
            if playing { elapsed += tick; progress = min(1, elapsed / total) }
        }
        // Голос дочитывает фразу, прежде чем перейти дальше.
        while voiceOn && voice.speaking && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(120)) }
        if index < slides.count - 1 { index += 1 } else { finished = true }
    }

    /// Сама памятка всплывает один раз — «Больше не показывать» не нужно: дальше она открывается только кнопкой.
    private var actions: some View {
        VStack(spacing: 6) {
            PrimaryButton(title: "Понятно, начнём", icon: "arrow.right") { voice.stop(); dismiss() }
            Text("Ещё раз — кнопка «?» или «Профиль → Как пользоваться»").font(.caption).foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center).frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 24).padding(.top, 10).padding(.bottom, 8)
    }
}

/// Голос роликов: язык телефона; значок шага — по словам в тексте.
@MainActor final class IntroVoice: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    private let synth = AVSpeechSynthesizer()
    @Published private(set) var speaking = false
    override init() { super.init(); synth.delegate = self }

    func say(_ text: String) {
        synth.stopSpeaking(at: .immediate)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        let u = AVSpeechUtterance(string: text)
        // Тот же голос iPhone, что у помощника (его пол, лучшее качество): в приложении один голос.
        u.voice = HumanVoice.deviceVoice(male: HumanVoice.voiceSetting == "male", language: HumanVoice.languageCode)
        u.rate = AVSpeechUtteranceDefaultSpeechRate * 1.05
        speaking = true
        synth.speak(u)
    }
    func stop() { synth.stopSpeaking(at: .immediate); speaking = false }
    func pause() { synth.pauseSpeaking(at: .word) }
    func resume() { synth.continueSpeaking() }
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { Task { @MainActor in self.speaking = false } }
    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) { Task { @MainActor in self.speaking = false } }

    static func icon(for text: String, fallback: String) -> String {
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
    let auto: Bool
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { shown = true } label: { Image(systemName: "questionmark.circle") }.accessibilityLabel("Как пользоваться")
                }
            }
            .sheet(isPresented: $shown) { FeatureIntroSheet(intro: intro) }
            .task {
                guard auto, intro.mayAutoShow else { return }
                try? await Task.sleep(for: .milliseconds(450))
                // За это время ушли с экрана, началась экскурсия или карточка «Как это работает» уже всё показала — не всплываем.
                guard !Task.isCancelled, intro.mayAutoShow else { return }
                FeatureIntro.seenThisLaunch.insert(intro.rawValue)
                shown = true
            }
    }
}

extension View {
    /// Памятка «как пользоваться»: сама всплывает один раз, при первом входе (если на экране нет карточки «Как это работает»);
    /// потом — только кнопкой «?». `auto: false` — только по «?» (у экрана своя подсказка, или сейчас не до неё).
    func featureIntro(_ intro: FeatureIntro, auto: Bool = true) -> some View { modifier(FeatureIntroModifier(intro: intro, auto: auto)) }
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
                        Text(intro.summary.tr).font(.caption).lineLimit(expanded ? nil : 1).multilineTextAlignment(.leading).foregroundStyle(Theme.muted)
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
                                Text("\(i + 1)").font(.caption.weight(.bold)).foregroundStyle(Theme.onAccent)
                                    .frame(width: 24, height: 24).background(Theme.accentGradient, in: Circle())
                                if i < intro.steps.count - 1 {
                                    Rectangle().fill(Theme.orange.opacity(0.22)).frame(width: 2).frame(maxHeight: .infinity)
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
                            Image(systemName: "lightbulb.fill").font(.caption).foregroundStyle(IconPalette.amber.deep).frame(width: 34)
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
