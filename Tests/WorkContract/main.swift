import Foundation

// «Договор с мастером»: старые и испорченные записи, заполнение из данных объекта, платежи, проверки, состояния, слияние
// двух телефонов, личное только на iPhone, текст документа на четырёх языках. Данные вымышленные. Запуск: sh Tests/run.sh.

var passed = 0
func check(_ condition: @autoclosure () -> Bool, _ name: String) { if !condition() { fatalError("FAIL: \(name)") }; passed += 1 }

func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", n))! }
var utc = Calendar(identifier: .gregorian)
utc.timeZone = TimeZone(identifier: "UTC")!
utc.locale = Locale(identifier: "ru_RU")
/// 22 декабря 2026 года, вторник, 12:00.
let now = Date(timeIntervalSince1970: 1_797_940_800)
let day: TimeInterval = 86_400
func on(_ year: Int, _ month: Int, _ d: Int) -> Date { utc.date(from: DateComponents(year: year, month: month, day: d))! }
func dm(_ date: Date?) -> String {
    guard let date else { return "—" }
    let c = utc.dateComponents([.day, .month], from: date)
    return "\(c.day!).\(c.month!)"
}
func weekend(_ date: Date) -> Bool { [1, 7].contains(utc.component(.weekday, from: date)) }
/// Новогодние праздники — тоже выходные.
func dayOff(_ date: Date) -> Bool { weekend(date) || utc.component(.month, from: date) == 1 && utc.component(.day, from: date) <= 8 }
func money(_ value: Double) -> String { "\(Int(value.rounded())) ₽" }

check(dm(now) == "22.12" && utc.component(.weekday, from: now) == 3, "сегодня — вторник, 22 декабря: \(dm(now))")
