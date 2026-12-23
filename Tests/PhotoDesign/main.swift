import Foundation

var failed = 0, passed = 0
func check(_ ok: Bool, _ what: String) { if ok { passed += 1 } else { failed += 1; print("НЕ ПРОШЛО: \(what)") } }

var choice = PhotoDesignChoice()
check(choice.missing == "Выберите, что на фото", "сначала — что на фото")
choice.room = .kitchen
check(choice.missing == "Выберите стиль", "новому дизайну нужен стиль")
choice.style = "loft"
check(choice.missing == nil, "всё выбрано")
choice.mode = .refine
check(choice.missing == nil, "доработка: хватает стиля")
choice.style = nil; choice.wishes = "  \n"
check(choice.missing == "Напишите, что изменить, или выберите стиль", "пробелы — не пожелание")
choice.wishes = "убрать люстру"
check(choice.missing == nil, "доработка: хватает слов")

// Сняли спальню после кухни: прошлый ответ не остаётся, кредиты на «кухню в спальне» не уйдут.
choice.style = "loft"; choice.materials = ["плитка"]
choice.newPhoto()
check(choice.room == nil && choice.missing == "Выберите, что на фото", "новый снимок — новый вопрос")
check(choice.style == "loft" && choice.wishes.isEmpty && choice.materials.isEmpty, "стиль остаётся, слова и материалы — нет")
choice.newPhoto(room: PhotoDesignRoom(RoomKind.bedroom))
check(choice.room == .bedroom, "открыли из спальни — уже известно")
check(PhotoDesignRoom(.garage) == .other && RoomKind.allCases.count == 12, "у каждого вида комнаты есть ответ")

// Главная кнопка.
choice.mode = .redesign
typealias Step = PhotoDesignStep
check(Step.now(hasPhoto: false, drawing: false, results: 0, made: nil, choice: choice) == .photo, "нет фото — снять")
check(Step.now(hasPhoto: true, drawing: false, results: 0, made: nil, choice: choice) == .draw, "есть фото — рисовать")
check(Step.now(hasPhoto: true, drawing: true, results: 2, made: choice, choice: choice) == .wait, "рисуем")
check(Step.now(hasPhoto: true, drawing: false, results: 1, made: choice, choice: choice) == .send, "готово — отправить")
var other = choice; other.style = "eco"
check(Step.now(hasPhoto: true, drawing: false, results: 1, made: choice, choice: other) == .redraw, "другой стиль — нарисовать")
check(Step.now(hasPhoto: true, drawing: false, results: 1, made: nil, choice: other) == .send, "открыли прошлый — отправить")

print("PhotoDesign: \(passed) проверок прошло, \(failed) нет")
if failed > 0 { exit(1) }
