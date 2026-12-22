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
            let day = item.date.map { day($0, calendar: calendar) + " " } ?? ""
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

    /// «Прочтите» в корне архива: что в нём и как открыть обратно.
    static func readme(app: String, objects: Int) -> String {
        [String(format: "Архив приложения %@".tr, app),
         String(format: "«Объекты» — копии ваших объектов (%lld). Откройте файл на iPhone, где есть приложение, — объект вернётся с комнатами, сметой, задачами и фото.".tr, objects),
         "«Фото», «Видео», «Рендеры», «Прогулки» и «Сметы» — обычные файлы, они открываются на любом компьютере. «Остальное» — служебные файлы приложения.".tr].joined(separator: "\n\n")
    }
}
