import Foundation

// «Видео для клиента»: сценарий ролика — длина 15–45 с, 3–8 кадров, Ken Burns внутри картинки, субтитры по две строки
// без наложений, речь сцен не налезает друг на друга, деньги и площади для голоса. Запуск: sh Tests/run.sh.

var passed = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) { if !condition() { fatalError("FAIL: \(name)") }; passed += 1 }
func near(_ a: Double, _ b: Double, _ name: String, _ tolerance: Double = 1e-6) { check(abs(a - b) <= tolerance, "\(name): \(a) ≠ \(b) ± \(tolerance)") }

let nb = "\u{00A0}"

// 1. Русское множественное число.
check(ReelText.rooms(1, language: .ru) == "1 комната", "1 комната")
check(ReelText.rooms(2, language: .ru) == "2 комнаты", "2 комнаты")
check(ReelText.rooms(5, language: .ru) == "5 комнат", "5 комнат")
check(ReelText.rooms(11, language: .ru) == "11 комнат", "11 комнат")
check(ReelText.rooms(18, language: .ru) == "18 комнат", "18 комнат")
check(ReelText.rooms(21, language: .ru) == "21 комната", "21 комната")
check(ReelText.rooms(22, language: .ru) == "22 комнаты", "22 комнаты")
check(ReelText.rooms(112, language: .ru) == "112 комнат", "112 комнат")
check(ReelText.floors(2, language: .ru) == "2 этажа", "2 этажа")
check(ReelText.floors(1, language: .en) == "1 floor", "1 floor")
check(ReelText.rooms(3, language: .en) == "3 rooms", "3 rooms")

// 2. Числа и деньги на карточке.
check(ReelText.grouped(4_850_000, language: .ru) == "4\(nb)850\(nb)000", "разряды по‑русски")
check(ReelText.grouped(4_850_000, language: .en) == "4,850,000", "разряды по‑английски")
check(ReelText.grouped(457, language: .ru) == "457", "без разрядов")
check(ReelText.money(31_400_000, currency: "₽", language: .ru) == "31\(nb)400\(nb)000\(nb)₽", "сумма ₽")
check(ReelText.money(1_250_000, currency: "$", language: .en) == "$1,250,000", "сумма $")
check(ReelText.compactMoney(11_200_000, currency: "₽", language: .ru) == "11,2\(nb)млн\(nb)₽", "коротко млн")
check(ReelText.compactMoney(850_000, currency: "₽", language: .ru) == "850\(nb)тыс.\(nb)₽", "коротко тыс.")
check(ReelText.compactMoney(4_850_000, currency: "$", language: .en) == "$4.9M", "коротко M")
check(ReelText.decimal(4.05, digits: 2, language: .en) == "4.05", "ведущий ноль дроби")
check(ReelText.decimal(4.5, digits: 2, language: .ru) == "4,5", "лишний ноль убран")
check(ReelText.decimal(7, digits: 1, language: .ru) == "7", "целое без дроби")

// 3. Деньги и площадь для голоса — без разрядных пробелов, с правильным падежом.
check(ReelText.spokenMoney(4_850_000, currency: "₽", language: .ru) == "4 миллиона 850 тысяч рублей", "4,85 млн голосом")
check(ReelText.spokenMoney(31_400_000, currency: "₽", language: .ru) == "31 миллион 400 тысяч рублей", "31,4 млн голосом")
check(ReelText.spokenMoney(2_000_000, currency: "₽", language: .ru) == "2 миллиона рублей", "2 млн голосом")
check(ReelText.spokenMoney(850_000, currency: "₽", language: .ru) == "850 тысяч рублей", "850 тыс. голосом")
check(ReelText.spokenMoney(21, currency: "₽", language: .ru) == "21 рубль", "21 рубль")
check(ReelText.spokenMoney(4_850_000, currency: "₽", language: .en) == "4.85 million rubles", "4.85 million")
check(ReelText.spokenMoney(120_000, currency: "$", language: .en) == "120 thousand dollars", "120 thousand")
check(ReelText.spokenMoney(5_000, currency: "₸", language: .ru) == "5 тысяч", "неизвестная валюта — без слова")
check(ReelText.spokenArea(457, language: .ru, imperial: false) == "457 квадратных метров", "457 м² голосом")
check(ReelText.spokenArea(42, language: .ru, imperial: false) == "42 квадратных метра", "42 м² голосом")
check(ReelText.spokenArea(21.2, language: .ru, imperial: false) == "21 квадратный метр", "21 м² голосом")
check(ReelText.spokenArea(457, language: .en, imperial: true) == "4919 square feet", "футы голосом")
check(ReelText.area(457, language: .ru, imperial: false) == "457\(nb)м²", "площадь на экране")
check(ReelText.area(45.5, language: .ru, imperial: false) == "45,5\(nb)м²", "дробная площадь")
check(ReelText.area(457, language: .en, imperial: true) == "4,919\(nb)sq ft", "футы на экране")
check(ReelText.duration(weeks: 6, language: .ru) == "6 недель", "6 недель")
check(ReelText.duration(weeks: 3, language: .ru) == "3 недели", "3 недели")
check(ReelText.duration(weeks: 13, language: .ru) == "3 месяца", "13 недель = 3 месяца")
check(ReelText.duration(weeks: 52, language: .ru) == "12 месяцев", "год = 12 месяцев")
check(ReelText.duration(weeks: 52, language: .en) == "12 months", "12 months")

// 4. Ken Burns: кадр всегда внутри картинки и в пропорциях кадра.
for format in ReelFormat.allCases {
    for imageAspect in [4.0 / 3.0, 16.0 / 9.0, 3.0 / 4.0, 1.0, 2.4] {
        for n in 0..<6 {
            let move = ReelMove.pick(n, imageAspect: imageAspect, frameAspect: format.aspect)
            for step in 0...10 {
                let rect = move.crop(imageAspect: imageAspect, frameAspect: format.aspect, progress: Double(step) / 10)
                check(rect.x >= -1e-9 && rect.y >= -1e-9 && rect.x + rect.width <= 1 + 1e-9 && rect.y + rect.height <= 1 + 1e-9,
                      "кадр внутри картинки \(format) \(imageAspect) \(n)")
                near(rect.width * imageAspect / rect.height, format.aspect, "пропорции кадра \(format) \(imageAspect)", 1e-6)
            }
        }
    }
}
let pan = ReelMove.pick(0, imageAspect: 4.0 / 3.0, frameAspect: ReelFormat.vertical.aspect)
check(pan.from.x < pan.to.x && pan.from.zoom < 1.2, "вертикальный ролик из широкой картинки — панорама слева направо")
check(ReelMove.pick(1, imageAspect: 4.0 / 3.0, frameAspect: ReelFormat.vertical.aspect).from.x > 0.5, "следующая панорама — справа налево")
let zoomIn = ReelMove.pick(0, imageAspect: 16.0 / 9.0, frameAspect: ReelFormat.horizontal.aspect)
check(zoomIn.to.zoom > zoomIn.from.zoom, "горизонтальный ролик — наезд")
let start = pan.crop(imageAspect: 4.0 / 3.0, frameAspect: ReelFormat.vertical.aspect, progress: 0)
let finish = pan.crop(imageAspect: 4.0 / 3.0, frameAspect: ReelFormat.vertical.aspect, progress: 1)
check(finish.x > start.x + 0.2, "панорама проходит по комнате")

// 5. Переносы субтитров: не длиннее строки, тире не начинает строку, предлог не висит в конце.
let wrapped = ReelText.wrap("Гостиная: свет, материалы и мебель — как в жизни и в каждом углу комнаты", limit: 22)
check(wrapped.allSatisfy { $0.count <= 22 }, "строки не длиннее лимита: \(wrapped)")
check(!wrapped.contains { $0.hasPrefix("—") }, "тире не в начале строки: \(wrapped)")
check(!wrapped.contains { line in ReelText.hanging.contains(String(line.split(separator: " ").last ?? "").lowercased()) },
      "предлог не висит: \(wrapped)")
check(wrapped.joined(separator: " ") == "Гостиная: свет, материалы и мебель — как в жизни и в каждом углу комнаты", "слова не теряются")
check(ReelText.sentences("Смета — 4 миллиона. Срок — 3 месяца.") == ["Смета — 4 миллиона.", "Срок — 3 месяца."], "предложения")
let chunks = ReelText.captionChunks("Свет, материалы и мебель — как в жизни. Отделку и мебель легко поменять в любой момент.", lineLimit: 18)
check(chunks.allSatisfy { $0.count >= 1 && $0.count <= 2 }, "по одной‑две строки")
check(chunks.first?.joined(separator: " ").hasSuffix("жизни.") == true || chunks.count >= 3, "кусок не смешивает предложения")
check(!ReelText.captionChunks("Каждый размер — по точному обмеру.", lineLimit: 28).flatMap { $0 }.contains { $0.hasPrefix("—") }, "тире в субтитре")

// 6. Темп речи: длиннее текст — дольше; цифры и паузы считаются.
let short = ReelText.speechSeconds("Всё на своих местах.", language: .ru)
let long = ReelText.speechSeconds("Гостиная: свет, материалы и мебель — как в жизни.", language: .ru)
check(short > 0.8 && short < 3, "короткая фраза: \(short)")
check(long > short + 1, "длинная фраза дольше: \(long)")
check(ReelText.speechSeconds("457", language: .ru) > ReelText.speechSeconds("4", language: .ru), "многозначное число дольше")
check(ReelText.speechSeconds("", language: .ru) == 0, "пусто — ноль")

// 7. Демо «Дом в соснах»: 9:16, 6 картинок → титр, 5 кадров, смета, финал; 15–45 с.
func stills(_ count: Int, aspect: Double = 4.0 / 3.0) -> [ReelStill] {
    (0..<count).map { ReelStill(id: "s\($0)", title: $0 == 0 ? "Фасад" : ["Гостиная", "Кухня‑столовая", "Спальня", "Детская", "Кабинет"][$0 % 5],
                                kind: $0 == 0 || $0 == 4 ? .exterior : .interior, aspect: aspect) }
}
let demo = ReelFacts.pineHouse(.ru)
var options = ReelOptions()
let script = ReelScriptBuilder.build(facts: demo, stills: stills(6), options: options)
check(script.scenes.first?.kind == .title && script.scenes.last?.kind == .cta, "титр первым, финал последним")
check(script.imageScenes == 5, "5 кадров: \(script.imageScenes)")
check(script.scenes.contains { $0.kind == .estimate }, "смета в ролике")
check(script.duration >= ReelScript.minDuration && script.duration <= ReelScript.maxDuration, "длина 15–45 с: \(script.duration)")
check(script.scenes[0].headline == "Дом в соснах" && script.scenes[0].kicker == "ПРОЕКТ ДОМА", "титр")
check(script.scenes[0].items == ["432\(nb)м²", "19 комнат", "2 этажа", "Современный"], "капсулы титра: \(script.scenes[0].items)")
check(script.scenes[0].narration == "Дом в соснах. 2 этажа, 432 квадратных метра, 19 комнат.", "озвучка титра: \(script.scenes[0].narration)")
check(Set(script.scenes.map(\.id)).count == script.scenes.count, "номера сцен разные")
let estimate = script.scenes.first { $0.kind == .estimate }
check(estimate?.headline == "31\(nb)400\(nb)000\(nb)₽", "сумма сметы")
check(estimate?.detail == "Срок — 12 месяцев", "срок: \(estimate?.detail ?? "")")
check(estimate?.narration == "Смета — 31 миллион 400 тысяч рублей. Срок — 12 месяцев.", "смета голосом: \(estimate?.narration ?? "")")
check(estimate?.rows.count == 5 && estimate?.rows.first?.title == "Фундамент и коробка" && estimate?.rows.first?.share == 1, "разделы сметы")
check(estimate?.rows.allSatisfy { $0.share > 0 && $0.share <= 1 } == true, "полосы разделов")
check(script.scenes.last?.headline == "Смета и дизайн — СтройПлан 3D", "финальная карточка")
check(script.scenes.last?.narration == "Смета и дизайн — в приложении СтройПлан 3D.", "финал голосом")
check(script.scenes.contains { $0.narration.contains("Стиль — современный") }, "стиль назван один раз")
check(script.scenes.filter { $0.narration.contains("Стиль") }.count == 1, "стиль не повторяется")
let imageLines = script.scenes.filter { $0.kind == .image }.map(\.narration)
check(Set(imageLines).count == imageLines.count, "фразы кадров не повторяются")
check(script.scenes.filter { $0.kind == .image }.allSatisfy { $0.still != nil && $0.move != nil }, "у кадров картинка и движение")
check(script.scenes.filter { $0.kind == .image }.allSatisfy { $0.still != 0 } , "титр на первой картинке, кадры — со второй")

// 8. Время: наплывы, видимые сцены, речь не налезает, субтитры внутри своих сцен и по порядку.
func checkTiming(_ s: ReelScript, _ name: String) {
    for i in 1..<s.scenes.count {
        near(s.scenes[i].start, s.scenes[i - 1].end - ReelScript.fade, "\(name): наплыв \(i)", 1e-9)
        if !s.scenes[i - 1].narration.isEmpty && !s.scenes[i].narration.isEmpty {
            check(s.scenes[i - 1].speechEnd <= s.scenes[i].speechStart - 0.3, "\(name): речь сцен \(i - 1) и \(i) не налезает")
        }
        check(s.scenes[i].duration >= ReelScriptBuilder.minimum(s.scenes[i].kind) - 1e-9, "\(name): сцена не короче минимума")
    }
    var previousEnd = -1.0
    for caption in s.captions {
        check(caption.lines.count >= 1 && caption.lines.count <= 2, "\(name): 1–2 строки")
        check(caption.start >= previousEnd - 1e-9, "\(name): субтитры по порядку без наложений")
        check(caption.end > caption.start, "\(name): субтитр виден")
        guard let scene = s.scenes.first(where: { $0.id == caption.scene }) else { check(false, "\(name): сцена субтитра"); continue }
        check(scene.kind == .image, "\(name): субтитры только у кадров")
        check(caption.start >= scene.start && caption.end <= scene.end, "\(name): субтитр внутри сцены")
        check(caption.lines.allSatisfy { $0.count <= s.format.captionLineLimit + 6 }, "\(name): строка субтитра короткая")
        previousEnd = caption.end
    }
}
checkTiming(script, "демо 9:16")
check(script.captions.count >= script.imageScenes, "у каждого кадра есть субтитры")
let atZero = script.visible(at: 0)
check(atZero.count == 1 && atZero[0].index == 0 && atZero[0].alpha == 1, "в начале — один титр")
let cross = script.scenes[1].start + ReelScript.fade / 2
let pair = script.visible(at: cross)
check(pair.count == 2 && pair[0].index == 0 && pair[1].index == 1 && pair[1].alpha > 0.3 && pair[1].alpha < 0.7, "наплыв: две сцены")
check(script.visible(at: script.duration + 1).first?.index == script.scenes.count - 1, "после конца — последний кадр")
if let first = script.captions.first {
    let shown = script.caption(at: (first.start + first.end) / 2)
    check(shown?.caption == first && shown?.alpha == 1, "субтитр в середине показа")
    check(script.caption(at: first.start + 0.01).map { $0.alpha < 1 } == true, "субтитр появляется мягко")
}
check(script.caption(at: 0.1) == nil, "на титре субтитров нет")

// 9. Настоящая длина речи: сцены растягиваются, 8 медленных кадров не выходят за 45 с (лишние кадры уходят).
let many = ReelScriptBuilder.build(facts: demo, stills: stills(9), options: options)
check(many.imageScenes == 8, "9 картинок → 8 кадров: \(many.imageScenes)")
check(many.duration <= ReelScript.maxDuration, "8 кадров укладываются в 45 с: \(many.duration)")
var slow: [Int: Double] = [:]
for scene in many.scenes { slow[scene.id] = scene.speech * 1.6 + 0.8 }
let retimed = many.retimed(speech: slow)
check(retimed.duration <= ReelScript.maxDuration + 1e-9, "медленный голос — не длиннее 45 с: \(retimed.duration)")
check(retimed.imageScenes >= 3 && retimed.imageScenes < 8, "лишние кадры убраны: \(retimed.imageScenes)")
check(retimed.scenes.first?.kind == .title && retimed.scenes.last?.kind == .cta && retimed.scenes.contains { $0.kind == .estimate }, "титр, смета и финал остаются")
for scene in retimed.scenes { near(scene.speech, slow[scene.id] ?? -1, "измеренная речь сцены \(scene.id)") }
checkTiming(retimed, "медленный голос")
let quick = many.retimed(speech: [:])
check(quick == many, "без замеров сценарий не меняется")

// 10. Мало картинок: 1 → 3 кадра одной картинки, 2 → кадры не повторяются подряд; без картинок — не короче 15 с.
let one = ReelScriptBuilder.build(facts: demo, stills: stills(1), options: options)
check(one.imageScenes == 3 && one.scenes.filter { $0.kind == .image }.allSatisfy { $0.still == 0 }, "одна картинка — три кадра")
let moves = one.scenes.filter { $0.kind == .image }.compactMap(\.move)
check(Set(moves.map { "\($0.from.x)-\($0.to.x)-\($0.from.zoom)" }).count == 3, "три разных движения")
let two = ReelScriptBuilder.build(facts: demo, stills: stills(2), options: options)
let twoOrder = two.scenes.filter { $0.kind == .image }.compactMap(\.still)
check(twoOrder.count == 3 && zip(twoOrder, twoOrder.dropFirst()).allSatisfy { $0 != $1 }, "две картинки не подряд: \(twoOrder)")
check(ReelScriptBuilder.imageOrder(count: 3) == [1, 2, 0], "три картинки: \(ReelScriptBuilder.imageOrder(count: 3))")
check(ReelScriptBuilder.imageOrder(count: 0).isEmpty, "без картинок — без кадров")
let bare = ReelScriptBuilder.build(facts: ReelFacts(name: "Квартира"), stills: [], options: options)
check(bare.imageScenes == 0 && bare.duration >= ReelScript.minDuration - 1e-9, "без картинок — карточки не короче 15 с: \(bare.duration)")
check(!bare.scenes.contains { $0.kind == .estimate }, "без сметы — без карточки сметы")
check(bare.scenes[0].narration == "Квартира. Смета и дизайн.", "титр без фактов: \(bare.scenes[0].narration)")
checkTiming(bare, "без картинок")

// 11. Переключатели: без сметы, без субтитров, контакты, 16:9.
options.showEstimate = false
options.captions = false
var withContacts = demo
withContacts.company = "ООО «Стройдом»"
withContacts.phone = "+7 900 123-45-67"
withContacts.website = " "
let plain = ReelScriptBuilder.build(facts: withContacts, stills: stills(4), options: options)
check(!plain.scenes.contains { $0.kind == .estimate }, "смета выключена")
check(plain.captions.isEmpty, "субтитры выключены")
check(plain.scenes.last?.items == ["ООО «Стройдом»", "+7 900 123-45-67"], "контакты без пустых строк")
check(plain.scenes.last?.narration == "ООО «Стройдом». Обсудим ваш проект!", "финал с компанией: \(plain.scenes.last?.narration ?? "")")
options.showContacts = false
check(ReelScriptBuilder.build(facts: withContacts, stills: stills(4), options: options).scenes.last?.items.isEmpty == true, "контакты выключены")
options = ReelOptions(format: .horizontal)
let wide = ReelScriptBuilder.build(facts: demo, stills: stills(5, aspect: 16.0 / 9.0), options: options)
check(wide.format == .horizontal && wide.duration >= 15 && wide.duration <= 45, "16:9 — 15–45 с")
check(wide.scenes.filter { $0.kind == .image }.allSatisfy { ($0.move?.to.zoom ?? 0) != ($0.move?.from.zoom ?? 0) }, "16:9 — наезды и отъезды")
checkTiming(wide, "16:9")
check(wide.captions.allSatisfy { $0.lines.allSatisfy { $0.count <= ReelFormat.horizontal.captionLineLimit + 6 } }, "широкие строки 16:9")

// 12. Английский ролик: без русских слов в голосе (русские подписи кадров не читаются), бренд BuildPlan 3D.
let english = ReelScriptBuilder.build(facts: ReelFacts.pineHouse(.en), stills: stills(5), options: ReelOptions(language: .en))
check(english.scenes.allSatisfy { !ReelText.hasCyrillic($0.narration) }, "английская озвучка без кириллицы")
check(english.scenes.filter { $0.kind == .image }.allSatisfy { $0.headline.isEmpty }, "русские подписи скрыты")
check(english.scenes.last?.headline == "Estimates and design — BuildPlan 3D", "английский финал")
check(english.scenes[0].narration == "House in the Pines. 2 floors, 432 square meters, 19 rooms.", "английский титр: \(english.scenes[0].narration)")
check(english.scenes.first { $0.kind == .estimate }?.narration == "The estimate is 31.4 million rubles. Timeline: 12 months.", "английская смета")
check(english.scenes.first { $0.kind == .estimate }?.rows.first?.amount == "11.2M\(nb)₽", "английские суммы разделов")
check(ReelScriptBuilder.build(facts: ReelFacts.pineHouse(.en), stills: stills(3), options: ReelOptions(language: .en, imperial: true)).scenes[0].items.first == "4,650\(nb)sq ft",
      "футы в капсуле")

// 13. Много разделов сметы: четыре крупных и «Прочее».
var big = demo
big.sections += [ReelFacts.Section(title: "Благоустройство", amount: 1_200_000), ReelFacts.Section(title: "Ноль", amount: 0)]
let rows = ReelScriptBuilder.rows(big, language: .ru)
check(rows.count == 5 && rows.last?.title == "Прочее", "четыре раздела и «Прочее»: \(rows.map(\.title))")
check(rows.last?.amount == "5,1\(nb)млн\(nb)₽", "«Прочее» — сумма остальных: \(rows.last?.amount ?? "")")

// 14. Испанский и китайский: своими словами, без русских, субтитры укладываются в строку.
for language in [ReelLanguage.es, .zh] {
    let made = ReelScriptBuilder.build(facts: ReelFacts.pineHouse(.en), stills: stills(5), options: ReelOptions(language: language))
    check(made.scenes.allSatisfy { !ReelText.hasCyrillic($0.narration) && !$0.narration.isEmpty }, "\(language): рассказ есть и без кириллицы")
    check(made.duration >= 15 && made.duration <= 45, "\(language): длина \(made.duration)")
    checkTiming(made, "\(language)")
}
check(ReelText.captionChunks("外立面和庭院：这就是房子建成后的样子。露台、灯光和花园，都已提前规划。", lineLimit: 28).allSatisfy { $0.allSatisfy { $0.count <= 16 } }, "китайские строки не длиннее кадра")
check(ReelText.spokenMoney(1_000_000, currency: "₽", language: .es) == "1 millón de rublos" && ReelText.spokenMoney(850_000, currency: "₽", language: .zh) == "85万卢布", "суммы голосом")
check(ReelLanguage.app("zh-Hans") == .zh && ReelLanguage.app("es") == .es && ReelLanguage.app("fr") == .en, "язык приложения → язык ролика")

// 15. Рассказ о самой комнате и свои слова.
var known = ReelStill(id: "k", title: "Кухня", kind: .interior)
known.note = ReelRoomNote(area: 12.4, floor: "Дуб натуральный", walls: "Шалфей", things: ["Диван", "Стол"])
let told = ReelScriptBuilder.build(facts: demo, stills: [stills(1)[0], known, stills(3)[2], stills(4)[3]], options: ReelOptions())
let aboutKitchen = told.scenes.first { $0.key == "image-k" }?.narration ?? ""
check(aboutKitchen == "Кухня, 12 квадратных метров. Пол — дуб натуральный, стены — шалфей.", "рассказ о кухне: \(aboutKitchen)")
var own = ReelOptions()
own.words = ["image-k": "Здесь мы завтракаем", "title": ""]
let said = ReelScriptBuilder.build(facts: demo, stills: [stills(1)[0], known, stills(3)[2]], options: own)
check(said.scenes.first { $0.key == "image-k" }?.narration == "Здесь мы завтракаем", "свои слова")
check(said.scenes[0].narration.isEmpty && said.scenes[0].speech == 0, "сцену можно оставить без слов")
check(Set(said.scenes.map(\.key)).count == said.scenes.count, "ключи сцен разные")

// 16. Главное не уходит из кадра ни в одном формате.
for format in ReelFormat.allCases { for focus in [(0.2, 0.3), (0.5, 0.5), (0.8, 0.7)] { for aspect in [0.7, 4.0 / 3, 16.0 / 9] { for n in 0..<4 {
    let still = ReelStill(id: "f", aspect: aspect, focusX: focus.0, focusY: focus.1)
    let move = ReelMove.pick(n, still: still, frameAspect: format.aspect)
    for p in [0.0, 0.5, 1] {
        let r = move.crop(imageAspect: aspect, frameAspect: format.aspect, progress: p)
        check(focus.0 > r.x && focus.0 < r.x + r.width && focus.1 > r.y && focus.1 < r.y + r.height, "главное в кадре: \(format) \(focus) \(aspect) \(n) \(p)")
    }
} } } }

// 17. «Было и стало»: ровно 10 секунд, шторка открывает всё, под речь не растягивается.
let duel = ReelScriptBuilder.compare(facts: demo, before: stills(1)[0], after: stills(2)[1], options: ReelOptions(format: .square))
near(duel.duration, 10, "десять секунд")
check(duel.scenes.first?.headline == "Стало" && duel.scenes.first?.kicker == "Было" && duel.scenes.first?.other == 1, "подписи и вторая картинка")
near(duel.retimed(speech: [0: 9]).duration, 10, "речь длину не меняет")
check(ReelWipe.after(at: 0, duration: 8) == 0 && ReelWipe.after(at: 8, duration: 8) == 1 && ReelWipe.after(at: 4.4, duration: 8) == 1, "сначала «было», в конце «стало»")
check((0...80).allSatisfy { (0...1).contains(ReelWipe.after(at: Double($0) / 10, duration: 8)) }, "шторка в границах")

// 18. Лучшие кадры: резкий первым, повтор и смаз — в стороне, комнаты разные.
func shot(_ id: String, _ sharp: Double, _ light: Double, _ place: String, _ tone: UInt8, photo: Bool = false) -> ReelPick.Shot {
    ReelPick.Shot(id: id, sharpness: sharp, light: light, print: [UInt8](repeating: tone, count: 256), place: place, photo: photo)
}
let picked = ReelPick.best([shot("blur", 5, 0.5, "Кухня", 10), shot("a", 100, 0.5, "Кухня", 60), shot("a2", 99, 0.5, "Кухня", 61), shot("b", 130, 0.55, "Спальня", 120),
                            shot("dark", 100, 0.05, "Холл", 5), shot("c", 90, 0.5, "Ванная", 200), shot("site", 120, 0.5, "", 150, photo: true)], limit: 4)
check(picked.first == "b" && Set(picked) == ["b", "a", "c", "site"], "выбраны: \(picked)")
check(ReelPick.best([]).isEmpty && ReelPick.best([shot("x", 0, 0, "", 0)]) == ["x"], "мало кадров — берём что есть")
// Чья картинка: имя комнаты в подписи.
let roomNames = [["Комната 1"], ["Комната 12"], ["Спальня", "Bedroom"], ["Кухня"]]
check(ReelPick.room(on: "Комната 12", names: roomNames) == 1 && ReelPick.room(on: "Комната 1", names: roomNames) == 0, "«Комната 12» — не «Комната 1»")
check(ReelPick.room(on: "bedroom, вечер", names: roomNames) == 2 && ReelPick.room(on: "Спальня 2", names: roomNames) == nil, "«Спальня 2» — не «Спальня»")
check(ReelPick.room(on: "Кухня‑гостиная", names: roomNames) == 3 && ReelPick.room(on: "Фасад", names: roomNames) == nil, "часть подписи; чужая подпись")

print("Reel tests passed: \(passed)")
