// Вход: номер, почта и код, как их набирают и вставляют; отказы сервера словами; что делать с объектами аккаунта; переводы.
import Foundation

nonisolated(unsafe) var failures = 0
func check(_ ok: Bool, _ what: String) { if !ok { failures += 1; print("✗ \(what)") } }
func equal<T: Equatable>(_ a: T, _ b: T, _ what: String) { check(a == b, "\(what): \(a) ≠ \(b)") }

// MARK: Номер

let all = PhoneCountry.all, ru = all[0], kz = all[1], by = all[2], am = all[3], uz = all[4]
equal(all.prefix(5).map(\.length), [10, 10, 9, 8, 9], "цифр в номере")
equal(all.prefix(5).map(\.id), ["RU", "KZ", "BY", "AM", "UZ"], "частые страны — первыми")
check(all.count > 240 && Set(all.map(\.id)).count == all.count, "весь мир, без повторов: \(all.count)")
for c in all { check(!c.code.isEmpty && c.lengths.contains(c.length) && c.most <= 13, "\(c.id): \(c.code) \(c.lengths) \(c.groups)") }
func country(_ id: String) -> PhoneCountry { all.first { $0.id == id }! }
equal(ru.whole("9001234567"), "+7 900 123-45-67", "Россия")
equal(am.whole("91234567"), "+374 91 234-567", "Армения")
equal(by.whole("291234567"), "+375 29 123-45-67", "Беларусь")
equal([ru.pretty(""), ru.pretty("9"), ru.pretty("9001"), ru.pretty("90012345670000")], ["", "9", "900 1", "900 123-45-67"], "недобранный и лишнее")

equal(PhoneCountry.start(region: "AM", among: all), am, "страна по региону iPhone")
equal(PhoneCountry.start(region: "FR", among: all), country("FR"), "любая страна мира")
equal(PhoneCountry.start(region: "XX", among: all), ru, "незнакомый регион")
equal(PhoneCountry.start(region: "RU", among: [am]), am, "только та, куда шлём")
equal(PhoneCountry.offered(["7", "374"]).map(\.id), ["RU", "KZ", "AM"], "страны сервера")
equal(PhoneCountry.offered(nil), all, "сервер стран не назвал")

func typed(_ text: String, from country: PhoneCountry = ru) -> PhoneInput {
    var input = PhoneInput(country: country)
    input.type(text, among: all)
    return input
}
equal(typed("900 123-45-67").full, "+79001234567", "набрали")
equal(typed("+7 (900) 123-45-67").full, "+79001234567", "вставили с +7")
equal(typed("8 900 123 45 67").full, "+79001234567", "вставили с восьмёркой")
equal(typed("79001234567").digits, "9001234567", "автоподстановка без плюса")
equal(typed("+7 701 123 45 67", from: kz).country, kz, "код один, страна остаётся")
equal(typed("+374 91 234567").country, am, "страна узнаётся")
equal(typed("+37491234567").digits, "91234567", "и номер")
equal(typed("+998901234567", from: am).country, uz, "из любой страны")
equal(typed("+44 7700 900123").country, country("GB"), "Великобритания")
equal(typed("+1 (415) 555-0132").country, country("US"), "+1 — США, а не острова")
equal(typed("+1 (416) 555-0132", from: country("CA")).country, country("CA"), "Канаду выбрали — Канада")
equal(typed("091 234567", from: am).full, "+37491234567", "ноль впереди — для звонков внутри страны")
equal(typed("07700 900123", from: country("GB")).full, "+447700900123", "и в Великобритании")
equal(typed("0102030405", from: country("CI")).full, "+2250102030405", "а в Кот-д’Ивуаре он — часть номера")
check(typed("1512345678", from: country("DE")).isWhole && typed("15123456789", from: country("DE")).isWhole, "в Германии бывает 10 и 11 цифр")
equal(country("DE").pretty("15123456789"), "1512 3456789", "длинный номер целиком")
equal(PhoneCountry.found("арм", in: all, language: "ru").first, am, "поиск по названию")
equal(PhoneCountry.found("+374", in: all), [am], "и по коду")
equal(PhoneCountry.found("Germ", in: all, language: "en").first, country("DE"), "на языке приложения")
check(PhoneCountry.found("щщщ", in: all, language: "ru").isEmpty, "не нашлось")
check(typed("9001234567").isWhole && !typed("900123456").isWhole, "номер набран")
var moved = typed("9001234567")
moved.move(to: kz); equal(moved.digits, "9001234567", "Россия → Казахстан: номер остаётся")
moved.move(to: am); equal(moved.digits, "", "другой код — номер заново")

// MARK: Почта и код

for good in ["anna@mail.ru", "a.b+c@x.co", "имя@почта.рф"] { check(MailInput.isWhole(good), good) }
for bad in ["", "anna", "anna@", "@mail.ru", "anna@mail", "anna@mail.", "anna@.ru", "a@b@c.ru", "anna@mail.r"] { check(!MailInput.isWhole(bad), "не адрес: \(bad)") }
equal(MailInput.clean(" anna@mail.ru \n"), "anna@mail.ru", "пробелы при вставке")
equal(LoginCode.typed("274 913"), "274913", "код с пробелом")
equal(LoginCode.typed("Код СтройПлан 3D: 274913"), "274913", "вставили всё сообщение — «3» из названия не мешает")
equal(LoginCode.typed("2749139"), "274913", "лишняя цифра")
equal(LoginCode.typed("27"), "27", "набирают")

// MARK: Сервер

func state(_ json: String) -> LoginState { try! JSONDecoder().decode(LoginState.self, from: Data(json.utf8)) }
let off = state(#"{"ways":{"phone":false,"email":false},"me":null}"#)
check(!off.works && off.me == nil, "вход не подключён — о нём ни слова")
check(!LoginState().works, "сервер ещё не ответил")
let onlyMail = state(#"{"ways":{"phone":false,"email":true},"me":null}"#)
check(onlyMail.works && !onlyMail.has(.phone) && onlyMail.has(.email), "только почта")
check(state(#"{"ways":{"phone":true,"email":false}}"#).has(.phone), "страны не названы — все")
check(!state(#"{"ways":{"phone":true,"email":false,"countries":["000"]}}"#).works, "шлёт в страны, которых приложение не знает")
let me = state(#"{"ways":{"phone":true,"email":true,"countries":["7"]},"me":{"name":"Анна","since":"x","phones":2,"ways":[{"kind":"phone","shown":"+7 900 ••• •• 67","at":"x"},{"kind":"apple","shown":"","at":"x"}]}}"#)
equal(me.me?.shown(.phone), "+7\u{00A0}900\u{00A0}•••\u{00A0}••\u{00A0}67", "чем вошли")
equal(me.me?.shown(.email), nil, "почты нет")
equal(try! JSONDecoder().decode(LoginState.self, from: JSONEncoder().encode(me)), me, "ответ лежит в телефоне")
equal(me.channels, [.sms], "о способах сервер не сказал — SMS")
equal(state(#"{"ways":{"phone":true,"channels":["telegram","viber","sms"]}}"#).channels, [.telegram, .sms], "незнакомый способ не показываем")
equal(state(#"{"ways":{"phone":true,"channels":["viber"]}}"#).channels, [.sms], "пустого выбора не бывает")
equal([LoginChannel.sms.codeTitle, LoginChannel.telegram.codeTitle], ["Код из сообщения", "Код в Telegram"], "где искать код")

let all4 = state(#"{"ways":{"phone":true,"email":true,"apple":true,"google":"12-ab.apps.googleusercontent.com"}}"#)
check(LoginKind.allCases.allSatisfy { all4.has($0) && all4.offers($0, trial: false) }, "все способы подключены")
check(onlyMail.offers(.email, trial: false) && !onlyMail.offers(.google, trial: false) && !onlyMail.offers(.phone, trial: false), "неподключённых кнопок в App Store нет")
check(LoginKind.allCases.allSatisfy { onlyMail.offers($0, trial: true) }, "в пробной сборке видны все")
check(LoginState().offers(.apple, trial: false) && LoginState().offers(.phone, trial: false) && !LoginState().offers(.google, trial: false), "сервер ещё не ответил")
check(!state(#"{"ways":{"google":""}}"#).has(.google), "номера приложения нет — и входа нет")

// MARK: Google

let google = GoogleSignIn(client: "12-ab.apps.googleusercontent.com", verifier: "v", nonce: "n", state: "s+1")
equal(google.scheme, "com.googleusercontent.apps.12-ab", "адрес возврата")
let page = URLComponents(url: google.page(challenge: "c-_")!, resolvingAgainstBaseURL: false)!
func asked(_ name: String) -> String? { page.queryItems?.first { $0.name == name }?.value }
equal([page.host, asked("client_id"), asked("redirect_uri"), asked("code_challenge"), asked("code_challenge_method"), asked("scope")],
      ["accounts.google.com", google.client, "com.googleusercontent.apps.12-ab:/oauth2redirect", "c-_", "S256", "openid email profile"], "страница входа")
equal(google.code(from: URL(string: "com.googleusercontent.apps.12-ab:/oauth2redirect?state=s%2B1&code=4/0Ab")!), "4/0Ab", "код из ответа")
equal(google.code(from: URL(string: "com.googleusercontent.apps.12-ab:/oauth2redirect?state=other&code=1")!), nil, "ответ на чужой запрос")
equal(google.code(from: URL(string: "com.googleusercontent.apps.12-ab:/oauth2redirect?state=s%2B1&error=access_denied")!), nil, "человек отказался")
let form = String(decoding: google.body(code: "4/0+b"), as: UTF8.self)
check(form.contains("grant_type=authorization_code") && form.contains("code_verifier=v") && form.contains("%2Bb") && !form.contains("+b"), "плюс в коде не станет пробелом: \(form)")
let secrets = (0..<50).map { _ in LoginSecret.random() }
check(Set(secrets).count == 50 && secrets.allSatisfy { $0.count == 43 && !$0.contains(where: { "+/=".contains($0) }) }, "случайная строка годится в адрес")
equal(["AM", "RU", "US"].map { country($0).flag }, ["🇦🇲", "🇷🇺", "🇺🇸"], "флаги")

func refusal(_ json: String) -> LoginRefusal { LoginRefusal.read(Data(json.utf8), fallback: "слова сервера") }
equal(refusal(#"{"error":"x","code":"wrong","left":4}"#).text, "Код не подошёл. Осталось попыток: 4", "сколько попыток")
check(!refusal(#"{"code":"wrong","left":4}"#).needsNewCode, "вводить дальше можно")
for code in ["tries", "old"] { check(refusal(#"{"code":"\#(code)","left":0}"#).needsNewCode, "нужен новый код: \(code)") }
equal(refusal("не JSON").text, "слова сервера", "непонятный ответ")
equal([LoginWelcome.title("Анна"), LoginWelcome.title("")], ["С возвращением, Анна", "С возвращением"], "без имени — без запятой")

// MARK: Объекты аккаунта

let ids = (0..<6).map { _ in UUID() }
func remote(_ i: Int, version: Int = 1, owner: Bool = true, members: Int = 1) -> AccountObjects.Remote {
    .init(code: "C\(i)", id: ids[i].uuidString.lowercased(), version: version, owner: owner, members: members)
}
func mark(_ i: Int, version: Int = 1, print: String = "a", gone: Bool = false) -> [String: AccountObjects.Mark] {
    [ids[i].uuidString: .init(code: "C\(i)", version: version, print: print, gone: gone)]
}
func steps(_ remote: [AccountObjects.Remote], _ local: [AccountObjects.Local], _ marks: [String: AccountObjects.Mark] = [:]) -> [AccountObjects.Step] {
    AccountObjects.steps(remote: remote, local: local, marks: marks)
}
let mine = AccountObjects.Local(id: ids[0], print: "a")
equal(steps([], [mine]), [.exchange(ids[0])], "вошли — своё в аккаунт")
equal(steps([remote(0)], []), [.add(remote(0))], "новый iPhone — открыть")
equal(steps([remote(0)], [mine], mark(0)), [], "ничего не менялось — ни одного запроса")
equal(steps([remote(0)], [AccountObjects.Local(id: ids[0], print: "b")], mark(0)), [.exchange(ids[0])], "поправили здесь")
equal(steps([remote(0, version: 2)], [mine], mark(0)), [.exchange(ids[0])], "поправили на другом телефоне")
equal(steps([], [mine], mark(0)), [.gone(ids[0])], "удалили на другом телефоне")
equal(steps([], [mine], mark(0, gone: true)), [], "и обратно он не возвращается")
let again = AccountObjects.Remote(code: "C9", id: ids[0].uuidString, version: 1, owner: true, members: 1)
equal(steps([again], [mine], mark(0, gone: true)), [.exchange(ids[0])], "на другом телефоне удалили и вернули — копия новая, сохраняем и её")
equal(steps([again], [mine], mark(0)), [.exchange(ids[0])], "прежнюю копию закрыли, новая уже есть")
equal(steps([remote(0)], [mine]), [.exchange(ids[0])], "есть и там, и здесь, а отметки нет — слить")
equal(steps([], [.init(id: ids[1], blank: true), .init(id: ids[2], removed: true), .init(id: ids[3], shared: true)]), [], "пустой, удалённый и общий — не трогаем")
equal(steps([remote(2)], [.init(id: ids[2], removed: true)]), [], "лежит в «Удалённом» — заново не открываем")
equal(steps([remote(0, members: 2)], [mine], mark(0)), [.add(remote(0, members: 2))], "на другом телефоне объектом поделились")
equal(steps([remote(4, owner: false, members: 3), remote(5)], [mine]), [.add(remote(4, owner: false, members: 3)), .add(remote(5)), .exchange(ids[0])], "сначала забрать, потом отправить")
equal(AccountObjects.missing(remote: [remote(0), remote(1)], local: [mine]), 1, "сколько не открыто")
equal(AccountObjects.steps(remote: [remote(0), remote(1)], local: [], marks: [:], closing: ["C0"]), [.add(remote(1))], "удалили без связи — из аккаунта не возвращается")
equal(AccountObjects.missing(remote: [remote(0), remote(1)], local: [], closing: ["C0"]), 1, "и в «не открыто» его нет")

// MARK: Архив в копии аккаунта

let shelf = AccountObjects.Shelf(on: true, at: 1_790_000_000)
let sentShelf = try! JSONSerialization.jsonObject(with: JSONSerialization.data(withJSONObject: shelf.json))
check(AccountObjects.Shelf(json: sentShelf) == shelf && AccountObjects.Shelf(json: nil) == nil && AccountObjects.Shelf(json: ["on": true]) == nil, "отметка доходит через сервер")
check(shelf.beats(nil), "новый телефон верит копии")
check(!shelf.beats(shelf) && shelf.beats(.init(on: false, at: 1_789_999_999)) && !shelf.beats(.init(on: false, at: 1_790_000_001)), "побеждает поздняя")

// MARK: Слова

let words = ["Код не подошёл.", "Осталось попыток: %lld", "С возвращением", "С возвращением, %@", "Готово", "Готово, %@"]
for language in ["en", "es", "zh-Hans"] {
    AppLanguage.code = language
    for word in words { _ = word.tr }
    _ = refusal(#"{"code":"wrong","left":4}"#).text
}
check(badStrings.isEmpty, "переводы: \(badStrings.sorted())")

print(failures == 0 ? "Вход: всё верно" : "Вход: ошибок \(failures)")
exit(failures == 0 ? 0 : 1)
