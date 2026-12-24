import Foundation

// Дневник: поиск и дни.
var failures = 0
func check(_ ok: Bool, _ what: String) { if !ok { failures += 1; print("FAIL:", what) } }
var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
func at(_ day: Int, _ hour: Int = 12) -> Date { utc.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))! }
let all = [DiaryEntry(date: at(24), text: "Паркет доложит до 28 декабря"),
           DiaryEntry(date: at(22, 18), text: "Рустем привезёт двери после праздников"),
           DiaryEntry(date: at(22, 9), text: "Щит под гарантией 3 года"),
           DiaryEntry(date: at(18), text: "Решили: стены тёплые белые, номер 9003")]
func found(_ query: String) -> [String] { DiarySearch.find(query, in: all).map { String($0.text.prefix(6)) } }

check(found("").count == 4 && found("   ").count == 4, "пустой запрос — весь дневник")
check(found("Кто обещал дверь?") == ["Рустем"], "дверь — двери: \(found("Кто обещал дверь?"))")
check(found("дверью") == ["Рустем"] && found("ДВЕРИ") == ["Рустем"], "другой падеж и большие буквы")
check(found("9003") == ["Решили"] && found("номер стен") == ["Решили"], "число и два слова: \(found("номер стен"))")
check(found("теплый белый") == ["Решили"], "ё и е — одно: \(found("теплый белый"))")
check(found("гарантия на щит") == ["Щит по"], "слова в другом порядке")
check(found("бассейн").isEmpty, "нет такого — пусто")
check(found("паркет бассейн") == ["Паркет"], "всех слов нет — где нашлось больше")
check(found("кто").count == 4 && found("?").isEmpty, "один вопрос не ищет ничего лишнего")
check(DiarySearch.find("门", in: [DiaryEntry(date: at(1), text: "门 下周送到")]).count == 1, "иероглиф — слово")

let days = DiarySearch.days(all.shuffled(), calendar: utc)
check(days.map { utc.component(.day, from: $0.date) } == [24, 22, 18], "дни новые сверху")
check(days[1].entries.map(\.date) == [at(22, 18), at(22, 9)], "внутри дня — тоже")
check(DiarySearch.days([], calendar: utc).isEmpty, "пусто")

print(failures == 0 ? "diary tests OK" : "FAILED \(failures)")
exit(failures == 0 ? 0 : 1)
