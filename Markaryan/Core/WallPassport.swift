import Foundation

// MARK: - «Наклейка на щиток»: что уходит на страницу паспорта
// Наклейка с кодом на дверце щита ведёт на страницу: фото стен до закрытия и чем отделана каждая комната. Здесь собираем её
// содержимое. Адреса, имён, телефонов и цен в нём нет — их просто некуда положить. Проверка — Tests/WallPassport.

struct WallPassport: Equatable {
    struct Line: Equatable { var title: String, value: String }

    struct Photo: Equatable {
        var id: UUID
        var caption: String
        /// «Стена Б»; пусто — комната целиком.
        var wall: String
        var date: Date

        var name: String { id.uuidString.lowercased() }
    }

    struct Room: Equatable {
        /// nil — снято или куплено для объекта целиком.
        var id: UUID?
        var name: String
        var lines: [Line] = []
        var photos: [Photo] = []
    }

    /// Снимок объекта до отбора: комнаты может уже не быть.
    struct Shot {
        var photo: Photo
        var room: UUID?
    }

    /// Больше сервер не берёт.
    static let maxPhotos = 40, maxRooms = 40, maxLines = 40

    var title: String
    var rooms: [Room]

    var photos: [Photo] { rooms.flatMap(\.photos) }
    var isEmpty: Bool { rooms.isEmpty }

    /// Комнаты по порядку объекта; пустые не показываем. Снимков больше сорока — каждой комнате поровну, свежие вперёд.
    /// `whole` — имя раздела для того, что не привязано к комнате; `bought` — краска, плитка и затирка из списка покупок.
    static func make(title: String, rooms: [Room], shots: [Shot], bought: [Line] = [], whole: String) -> WallPassport {
        var all = Array(rooms.prefix(maxRooms - 1)) + [Room(id: nil, name: whole, lines: bought)]
        let known = Set(all.compactMap(\.id))
        let grouped = Dictionary(grouping: shots) { shot in shot.room.flatMap { known.contains($0) ? $0 : nil } }
            .mapValues { $0.map(\.photo).sorted { ($0.date, $0.name) > ($1.date, $1.name) } }
        var taken = 0, turn = 0
        while taken < maxPhotos {
            var added = false
            for index in all.indices {
                guard taken < maxPhotos, let own = grouped[all[index].id], turn < own.count else { continue }
                all[index].photos.append(own[turn])
                taken += 1
                added = true
            }
            guard added else { break }
            turn += 1
        }
        for index in all.indices {
            all[index].lines = Array(all[index].lines.filter { !$0.title.isEmpty && !$0.value.isEmpty }.prefix(maxLines))
        }
        return WallPassport(title: title, rooms: all.filter { !$0.lines.isEmpty || !$0.photos.isEmpty })
    }

    /// Тело запроса. `images` — снимки, которых на сервере ещё нет (имя → base64); первый раз их не шлём: сервер скажет, каких не хватает.
    func body(id: String?, lang: String, images: [String: String] = [:], calendar: Calendar = .current) -> [String: Any] {
        let day = DateFormatter()
        day.calendar = Calendar(identifier: .gregorian)
        day.locale = Locale(identifier: "en_US_POSIX")
        day.timeZone = calendar.timeZone
        day.dateFormat = "yyyy-MM-dd"
        var body: [String: Any] = ["title": title, "lang": lang, "rooms": rooms.map { room -> [String: Any] in
            ["name": room.name, "lines": room.lines.map { ["title": $0.title, "value": $0.value] },
             "photos": room.photos.map { photo -> [String: String] in
                 var item = ["id": photo.name, "caption": photo.caption, "wall": photo.wall, "date": day.string(from: photo.date)]
                 if let image = images[photo.name] { item["image"] = image }
                 return item
             }]
        }]
        if let id { body["id"] = id }
        return body
    }

    /// Отпечаток содержимого: разошёлся с напечатанным — «Обновить страницу».
    var mark: String {
        rooms.map { room in
            ([room.name] + room.lines.map { $0.title + "=" + $0.value } + room.photos.map { $0.name + $0.caption + $0.wall }).joined(separator: "|")
        }.joined(separator: "\n") + "\n" + title
    }

    /// Готовая страница этого объекта: адрес на наклейке не меняется никогда.
    struct Sticker: Codable, Equatable {
        var id: String
        var url: String
        var mark: String
        var updatedAt: Date
    }

    struct Answer: Equatable {
        var id: String
        var url: String
        var need: [String]

        init?(_ data: Data) {
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let id = json["id"] as? String, let url = json["url"] as? String,
                  URL(string: url)?.host != nil else { return nil }
            self.id = id
            self.url = url
            need = json["need"] as? [String] ?? []
        }
    }
}
