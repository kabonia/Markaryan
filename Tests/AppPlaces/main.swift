import Foundation

// Места приложения (Core/AppPlaces.swift): номера вкладок, чем открывается, цепочка страниц. Запуск: sh Tests/run.sh.
var failed = 0, passed = 0
@MainActor func check(_ ok: Bool, _ what: String) { if ok { passed += 1 } else { failed += 1; print("НЕ ПРОШЛО:", what) } }

MainActor.assumeIsolated {
    // Старые номера вкладок: пустой страницы не бывает.
    for raw in -1...9 {
        let page = AppTab.page(raw, last: .works, compact: true)
        check(page != .profile, "узкий экран: страницы профиля нет (\(raw))")
    }
    check(AppTab.page(5, last: .works, compact: true) == .objects, "«Объекты» (5) — своя вкладка")
    check(AppTab.page(2, last: .works, compact: true) == .objects, "прежний «Дизайн» (2) — «Объекты»")
    check(AppTab.page(4, last: .money, compact: true) == .money, "профиль на iPhone — прежняя вкладка под окном")
    check(AppTab.page(4, last: .money, compact: false) == .profile, "профиль на iPad — страница")
    check(AppTab.bar.map(\.rawValue) == [0, 5, 1, 3], "порядок панели")

    let a = UUID(), b = UUID()
    // Обычный путь и «Назад».
    let root = PlacePage()
    check(root.open(.remarks) == .pushed && root.top.place == .remarks, "открыли")
    check(root.top.open(.remark(a)) == .pushed && root.count == 3, "глубже")
    root.top.below?.next = nil                       // так делает «Назад» SwiftUI
    check(root.top.place == .remarks, "назад — откуда пришли")
    // Второй раз то же место — не копия.
    check(root.top.open(.remarks) == .stayed && root.count == 2, "то же место сверху")
    root.top.open(.remark(a)); root.top.open(.room(b, .works))
    check(root.top.open(.remark(a)) == .returned && root.count == 3 && root.top.place == .remark(a), "то же место ниже — вернуться к нему")
    // Комната: одна страница, вкладка и сама комната меняются на месте.
    root.top.open(.room(a, .dims))
    let room = root.top
    check(room.open(.room(a, .design)) == .changed && root.top === room && room.place == .room(a, .design), "та же комната, другая вкладка")
    check(room.open(.room(a)) == .stayed && room.place == .room(a, .design), "без вкладки — как открыта")
    check(room.open(.room(b)) == .changed && root.top === room && root.count == 4, "другая комната — та же страница")
    // Сменили объект: страницы его вещей закрываются, общие остаются.
    let money = PlacePage(); money.open(.payments); money.top.open(.payment(a)); money.top.open(.calculators)
    money.close { if case .payment = $0 { return true } else { return false } }
    check(money.count == 2 && money.top.place == .payments, "платёж чужого объекта закрыт")
    // Скан без объекта положили в объект: комната та же — страница остаётся.
    let kept = PlacePage(); kept.open(.room(a)); kept.close { $0 == .room(b) }
    check(kept.count == 2, "комната нашлась в новом объекте — страница остаётся")
    check(kept.top.start === kept && PlacePage(.credits).start !== kept, "чья страница")
    check(kept.has(.room(a, .estimate)) && !kept.has(.room(b)) && !kept.has(.estimate), "есть ли место в цепочке")
    // В начало.
    root.next = nil
    check(root.count == 1 && root.top === root, "в начало")

    // Окна: их шаги идут внутри, остальное окно закрывает.
    check(AppPlace.library(a).stays(in: .objects) && !AppPlace.room(a).stays(in: .objects), "внутри «Моих объектов» — только его шаги")
    check(AppPlace.settings.stays(in: .profile) && AppPlace.city.stays(in: .settings) && !AppPlace.estimate.stays(in: .profile), "внутри профиля")
    check(AppPlace.cad.stays(in: .send) && AppPlace.cad.stays(in: .sendRoom(a)) && !AppPlace.cad.stays(in: .addRoom), "«Для программ» — внутри «Отправить»")
    check(AppPlace.aiConsent.stays(in: .profile) && AppPlace.nikaSettings.stays(in: .settings) && AppPlace.ticket("1").stays(in: .support), "шаги профиля")
    check(AppPlace.creditsHistory.stays(in: .credits) && !AppPlace.credits.stays(in: .objects), "внутри кредитов")
    // Каждое место: родная вкладка видна в панели, ключи не совпадают, шаг окна сам по себе — окно.
    let all: [AppPlace] = [
        .room(a), .materialsRoom(a), .priceRoom(a), .drawingsRoom(a), .networksRoom(a), .wall(a, 0), .apartment(a), .house("h1"), .allRooms, .objectMap, .clips(), .repairPath, .stage(1), .files, .file("renders/1.jpg"), .documents, .contracts, .contract(a), .example, .allFunctions,
        .scanRoom, .planPhoto, .roomBySize, .drawRoom, .outlineFloor, .roomByPhotos, .readyRoom, .importRoom, .houseOutside, .houseFromRooms,
        .ruler, .area, .bubbleLevel, .inbox, .level, .parcel, .houseYard, .cameraAccess, .designPhoto, .tryFinish, .facade, .pictures, .materials, .furniture, .variants, .ideas, .studio,
        .studioRoom(a), .liveHouse, .buildWords, .xray, .yardScan, .wallLens, .exampleResult("ruler"), .walk, .walkRoom(a), .movie, .clientVideo, .item3D, .pile, .drawings, .networks, .openings, .cad, .spending,
        .estimate, .estimateNetworks, .savedEstimate("1"), .estimateDocs, .houseEstimate, .metalEstimate, .price, .comparePrices, .priceRequest("1"), .quoteCheck, .shopping, .compareShops, .barcode,
        .stores, .receipts, .scanReceipt, .payments, .payment(a), .warranties, .contributions, .calculators, .calculator("tiles"), .myCalculations, .calculation(a),
        .countPhoto, .priceSources, .priceList, .proposal, .schedule, .work(a), .remarks, .remark(a), .newRemark(), .acceptance, .acceptRoom(a), .act(a),
        .comparePlan, .reports, .report(a), .team, .invite, .crewLink(a), .whoSees, .tasks, .task(a), .findMaster, .contact(a), .diary, .passport, .wallSticker, .checklists, .objects, .object(a),
        .library(a), .objectCard(a), .archive, .trash, .newObject, .joinByCode, .addRoom, .send, .sendRoom(a), .sendTo(a), .sendFile("smeta"), .profile, .profileFace, .credits, .creditsHistory, .requisites,
        .settings, .city, .notifications, .nikaSettings, .help, .support, .ticket("1"), .myFiles, .siri, .privacy, .aiConsent, .about, .offline, .space, .nikaHome, .nikaLog, .morning, .handsFree, .nika, .process("x")]
    for place in all {
        check(AppTab.bar.contains(place.home), "\(place) — родная вкладка есть в панели")
        check(place.partOf == nil || place.shape == .window, "\(place) — шаг окна снаружи открывается окном")
    }
    check(Set(all.map(\.key)).count == all.count, "ключи мест не совпадают")
    // Прежние id: все 34 функции витрины ведут в настоящее место и никогда — в пустоту.
    let showcase = ["acceptance", "apartment", "ar", "calculators", "count", "design", "docs", "engineering", "facade", "finish", "fullEstimate",
                    "helper", "house", "houseEstimate", "houseRooms", "lidarAcceptance", "live360", "market", "materials", "metal", "parcel",
                    "photoRoom", "photoScan", "project", "purchase", "quoteCheck", "receipt", "reel", "roomDesign", "roomMaterials", "scan",
                    "siri", "studio", "walk"]
    for id in showcase + ["maket.search", "maket.camera", "maket.planPhoto", "maket.manual", "maket.demo"] {
        check(AppPlace.old[id] != nil, "прежний id \(id)")
        for room in [nil, a] {
            let place = AppPlace.feature(id).resolved(room: room)
            if case .feature = place { check(false, "\(id) остался прежним id") }
            check(![.roomDesign, .designPrice, .roomMaterials, .wholeFlat, .allFunctions].contains(place), "\(id) — настоящее место")
        }
    }
    check(AppPlace.feature("roomDesign").resolved(room: a) == .room(a, .design), "дизайн — в последней комнате")
    check(AppPlace.variants.resolved(room: a) == .room(a, .design) && AppPlace.variants.resolved(room: nil) == .addRoom, "варианты — в самой комнате")
    check(AppPlace.feature("market").resolved(room: nil) == .addRoom, "комнат нет — «Добавить комнату»")
    // «Сколько купить» и «Цена этого дизайна» — сам экран, а не вкладка комнаты; по ссылке под ним лежит эта комната.
    check(AppPlace.feature("roomMaterials").resolved(room: a) == .materialsRoom(a), "сколько купить — сразу")
    check(AppPlace.feature("market").resolved(room: a) == .priceRoom(a), "цена дизайна — сразу")
    check(AppPlace.materialsRoom(a).under == .room(a, .estimate) && AppPlace.wall(a, 2).under == .room(a, .dims), "под экраном комнаты — она сама")
    check(AppPlace.drawingsRoom(a).under == .room(a) && AppPlace.estimate.under == nil && AppPlace.room(a).under == nil, "у остальных снизу ничего")
    check(all.allSatisfy { $0.under == nil || $0.under?.home == $0.home }, "комната снизу — на той же вкладке")
    check(AppPlace.cad.stays(in: .sendFile("smeta")), "«Для программ» — и внутри одного файла")
    check(AppPlace.feature("apartment").resolved(room: a) == .objectMap && AppPlace.wholeFlat.resolved(room: nil) == .objectMap, "вся квартира")
    // Родные вкладки по адресной книге: паспорт, дневник и участок — «Объекты», предмет в 3D — «Главная», ровность стен — «Мастера».
    check([AppPlace.passport, .diary, .parcel, .drawings, .files].allSatisfy { $0.home == .objects }, "живут в «Объектах»")
    check([AppPlace.item3D, .pile, .designPhoto, .allFunctions].allSatisfy { $0.home == .home }, "живут на «Главной»")
    check(AppPlace.level.home == .works && AppPlace.newRemark().home == .works && AppPlace.contact(a).home == .works, "живут в «Работах»")
    // Стена: соседняя — на той же странице, стена другой комнаты — новая.
    let wall = PlacePage(); wall.open(.wall(a, 0))
    check(wall.top.open(.wall(a, 1)) == .changed && wall.count == 2, "соседняя стена")
    check(wall.top.open(.wall(b, 0)) == .pushed && wall.count == 3, "стена другой комнаты")
    // Комната меняется и на экранах одной комнаты, «Вся квартира» ⌄ другая квартира — тоже на месте.
    let price = PlacePage(); price.open(.priceRoom(a))
    check(price.top.open(.priceRoom(b)) == .changed && price.count == 2, "цена дизайна другой комнаты")
    let flat = PlacePage(); flat.open(.objectMap)
    check(flat.top.open(.apartment(a)) == .changed && flat.top.open(.objectMap) == .changed && flat.count == 2, "квартира и весь объект — одна страница")
    check(AppPlace.feature("нет такой").resolved(room: a) == .allFunctions, "чужой id — «Все функции»")
}
print(failed == 0 ? "Места приложения: \(passed) проверок прошли" : "Места приложения: не прошло \(failed)")
exit(failed == 0 ? 0 : 1)
