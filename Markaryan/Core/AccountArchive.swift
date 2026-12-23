import Foundation

// MARK: - «Выгрузить всё»: что и под каким именем лежит в архиве
// На каждый объект — файл копии, который приложение открывает обратно; фото, видео, рендеры и сметы — обычными файлами по папкам,
// их видно на любом компьютере. Только Foundation (Tests/FirstRun); собирает архив AccountData.

enum AccountArchive {
    /// Папка архива; русский ключ.
    enum Folder: String, CaseIterable, Sendable {
        case objects = "Объекты", photos = "Фото", videos = "Видео", renders = "Рендеры", walks = "Прогулки", estimates = "Сметы", acts = "Акты"
        /// Служебные файлы приложения целиком: чтобы ничего не потерялось, даже если своей папки у них нет.
        case rest = "Остальное"
    }

    /// Файл своих цен в корне архива; русский ключ. «Прайс работ» открывает его обратно.
    static let prices = "Прайс работ"

    /// Что вернётся, а что нет, — тремя списками: в «Прочтите» и на экране, до «Удалить аккаунт».
    enum Fate: CaseIterable, Sendable {
        case opens, reads, stays

        /// Русский ключ.
        var title: String {
            switch self {
            case .opens: return "Откроется в приложении"
            case .reads: return "Для чтения"
            case .stays: return "Не вошло — перенесёт только копия iPhone"
            }
        }

        /// Уже переведено. `prices` — свои цены работ есть, их таблица в архиве.
        func lines(prices: Bool) -> [String] {
            func name(_ folder: Folder) -> String { folder.rawValue.tr }
            switch self {
            case .opens:
                let objects = String(format: "«%@»: комнаты, деньги, закупка, работы и фото".tr, name(.objects))
                return [objects] + (prices ? [String(format: "«%@»: ваши цены таблицей".tr, AccountArchive.prices.tr)] : [])
            case .reads:
                return [String(format: "«%@»: в PDF".tr, name(.estimates)),
                        String(format: "«%@»: в PDF".tr, name(.acts)),
                        String(format: "«%1$@», «%2$@», «%3$@», «%4$@»: обычные файлы".tr, name(.photos), name(.videos), name(.renders), name(.walks))]
            case .stays:
                return ["Сметы и расчёты, чтобы править их дальше".tr, "Найденные цены и «Дом из комнат»".tr, "Кредиты, память Ники и настройки".tr]
            }
        }
    }

    struct Item: Equatable, Sendable {
        var source: URL
        var folder: Folder
        /// Название объекта; nil — файл ни к какому не привязан.
        var object: String? = nil
        var title: String
        var date: Date? = nil
    }

    /// Куда положить каждый файл: «Фото/Квартира на Лесной/2026-12-01 Кухня.jpg». Одинаковые имена — «… 2», «… 3».
    static func layout(_ items: [Item], calendar: Calendar = .current) -> [(source: URL, path: String)] {
        var taken = Set<String>()
        return items.map { item in
            let folder = [item.folder.rawValue.tr, item.object.map { safe($0) }].compactMap { $0 }.joined(separator: "/")
            let day = item.date.map { Self.day($0, calendar: calendar) + " " } ?? ""
            let ext = item.source.pathExtension.isEmpty ? "" : "." + item.source.pathExtension.lowercased()
            let name = folder + "/" + day + safe(item.title)
            var path = name + ext, number = 2
            // Диск Mac и Windows имён «Кухня» и «кухня» не различает.
            while !taken.insert(path.lowercased()).inserted { path = name + " \(number)" + ext; number += 1 }
            return (item.source, path)
        }
    }

    /// Имя, которое примут «Файлы», Mac и Windows: без знаков пути, не пустое и не длиннее 60 знаков.
    static func safe(_ name: String) -> String {
        let banned = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters).union(.newlines)
        let words = name.components(separatedBy: banned).joined(separator: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let trimmed = String(words.prefix(60)).trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        return trimmed.isEmpty ? "Без названия".tr : trimmed
    }

    private static func day(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Что не попало в архив — до удаления данных человек должен это знать; nil — попало всё. `partial` — объекты, в копию которых
    /// поместились не все фото и сканы: сами файлы в архиве есть, но вместе с объектом не вернутся.
    static func warning(objects: [String], files: Int, partial: [String] = []) -> String? {
        var lost = [objects.isEmpty ? nil : String(format: "Не скопировались объекты: %@.".tr, objects.joined(separator: ", ")),
                    files > 0 ? String(format: "Не скопировалось файлов: %lld.".tr, files) : nil].compactMap { $0 }
        if !lost.isEmpty { lost.append("Освободите место на iPhone и соберите архив ещё раз.".tr) }
        if !partial.isEmpty {
            lost.append(String(format: "В копию поместились не все фото и сканы: %1$@. Остальные — в папках «%2$@» и «%3$@».".tr,
                               partial.joined(separator: ", "), Folder.photos.rawValue.tr, Folder.rest.rawValue.tr))
        }
        return lost.isEmpty ? nil : lost.joined(separator: " ")
    }

    /// «Прочтите» в корне архива: что в нём, что вернётся и как открыть обратно.
    static func readme(app: String, objects: Int, prices: Bool = false) -> String {
        let lists = Fate.allCases.map { fate in ([fate.title.tr] + fate.lines(prices: prices).map { "– " + $0 }).joined(separator: "\n") }
        return ([String(format: "Архив приложения %@".tr, app)] + lists
            + [String(format: "Как вернуть объект: откройте его файл на iPhone, где есть приложение. Объектов здесь: %lld.".tr, objects),
               String(format: "«%@»: служебные файлы приложения.".tr, Folder.rest.rawValue.tr)]).joined(separator: "\n\n")
    }
}
