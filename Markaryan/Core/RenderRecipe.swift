import Foundation

// MARK: - Рецепт рендера: одна просьба к ИИ для всех функций рендера приложения
//
// Приложение больше не пишет свой текст правил в каждой функции: оно присылает серверу рецепт — что за кадр
// (функция, вид изнутри или снаружи, объектив, свет, что за окном, роли картинок‑образцов, правка, исправление
// после проверки) и факты сцены, а текст правил собирает сервер (server/src/render-rules.js). Так правила
// одинаковы в «Рендере комнаты», «Дизайн‑презентации», «Доме в 360°», кино‑прогулке, «Живом рендере 360°»
// и «Улице в 360°», и меняются без новой сборки. `fallbackPrompt` — те же правила коротко, для сервера без рецептов
// и для своего ключа OpenRouter. Чистая логика без UIKit — проверяется на Linux (Tests/Render).

/// Какая функция рисует (сырые значения — как ждёт сервер).
enum RenderFeature: String, Codable, Sendable, CaseIterable {
    case room
    case roomEdit = "room-edit"
    case design
    case house360
    case housePhotos = "house-photos"
    case walk
    case live360
    case street360
    case windowPlate = "window-plate"
    case aiShot = "ai-shot"
    case studio
    case materials
    case scan
}

/// Кадр изнутри дома или снаружи.
enum RenderView: String, Codable, Sendable, CaseIterable {
    case interior, exterior
}

/// Свет кадра.
enum RenderLight: String, Codable, Sendable, CaseIterable {
    case day, golden, evening
}

/// Что за окнами: `sketch` — оставить ровно то, что на эскизе (сад, улица, вид с этажа уже фотореалистичны),
/// `plain` — мягкий дневной свет без выдуманных зданий, `none` — ровный фон вокруг модели.
enum RenderOutside: String, Codable, Sendable, CaseIterable {
    case sketch, plain, none
}

/// Роль картинки‑образца после эскиза (картинка 1): точные линии, вид снаружи, одобренный кадр того же дома,
/// товар клиента, маска правки.
enum RenderRole: String, Codable, Sendable, CaseIterable {
    case lines, outside, anchor, product, mask
}

struct RenderRecipe: Equatable, Sendable {
    var feature: RenderFeature
    var view: RenderView
    /// Горизонтальный угол обзора кадра, градусы (прямолинейный объектив).
    var fov: Double = 90
    var aspect: String = "1:1"
    var resolution: String = "2K"
    var light: RenderLight = .day
    var outside: RenderOutside = .sketch
    /// Мелочи «обжитости» (книги, пледы, растения) уже построены в 3D — ИИ делает их настоящими, но ничего не добавляет.
    var allowDecor = true
    /// Отделка и стиль словами (только материалы и цвета, не геометрия).
    var style: String? = nil
    /// Обстановка вокруг (участок, район, этаж) — для вида снаружи и из окна.
    var setting: String? = nil
    /// Правка выделенного места («Правка рендера»).
    var edit: String? = nil
    /// Что исправить после автоматической проверки прошлой попытки (`RenderVerifier.fixText`).
    var fix: String? = nil
    /// Роли картинок после эскиза — по порядку.
    var roles: [RenderRole] = []
    /// Номер попытки 1…3.
    var attempt = 1

    init(feature: RenderFeature, view: RenderView, fov: Double = 90, aspect: String = "1:1", resolution: String = "2K") {
        self.feature = feature
        self.view = view
        self.fov = fov
        self.aspect = aspect
        self.resolution = resolution
    }

    /// Рецепт для сервера (версия 1): обязательные поля всегда, текстовые — только непустые.
    var json: [String: Any] {
        var out: [String: Any] = [
            "v": 1,
            "feature": feature.rawValue,
            "view": view.rawValue,
            "fov": (fov * 10).rounded() / 10,
            "light": light.rawValue,
            "outside": outside.rawValue,
            "allowDecor": allowDecor,
            "roles": roles.map(\.rawValue),
            "attempt": max(1, min(3, attempt)),
        ]
        func put(_ key: String, _ value: String?) {
            guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return }
            out[key] = text
        }
        put("style", style)
        put("setting", setting)
        put("edit", edit)
        put("fix", fix)
        return out
    }

    private var outdoor: Bool { view == .exterior || feature == .windowPlate }

    private static func sentence(_ text: String) -> String {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = clean.last else { return clean }
        return ".!?".contains(last) ? clean : clean + "."
    }

    /// Те же правила, что собирает сервер по рецепту, — коротко, по‑английски (модели картинок понимают его лучше).
    /// Для сервера без рецептов и для своего ключа OpenRouter. Никогда не говорит «equirectangular»: от этого слова
    /// модели начинают гнуть прямые.
    func fallbackPrompt(facts: String) -> String {
        if feature == .scan, let style, !style.isEmpty { return lookPrompt(facts: facts, style: style) }
        let lens = String(format: "%.0f", fov)
        var parts: [String] = []
        switch feature {
        case .scan: parts.append("Image 1 is a 3D scan of a real place, seen through a rectilinear \(lens)° lens.")
        case .windowPlate: parts.append("Image 1 is an exact 3D render of the view from a window of a real apartment, seen through a rectilinear \(lens)° lens.")
        default: parts.append("Image 1 is an exact 3D render of a real \(view == .exterior ? "house and its plot" : "interior"), seen through a rectilinear \(lens)° lens.")
        }
        for (index, role) in roles.enumerated() {
            let n = index + 2
            switch role {
            case .lines: parts.append("Image \(n) is an exact line drawing of image 1: every edge of your photo lies on these lines.")
            case .outside: parts.append("Image \(n) is the real view outside: what is seen through the windows must match it.")
            case .anchor: parts.append("Image \(n) is an approved photo of another view of the same home: use exactly its materials, colours, light and photographic style.")
            case .mask: parts.append("Image \(n) is a mask: white marks the only area you may change.")
            case .product: parts.append("Image \(n) shows a real product placed here: match its shape, colour and material.")
            }
        }
        parts.append(feature == .windowPlate
                     ? "Turn image 1 into a real photograph of this view from the window, from exactly the same camera position, direction and field of view."
                     : "Turn image 1 into a real photograph of the same place, from exactly the same camera position, direction and field of view, as a top architectural photographer would shoot it.")
        // Замок геометрии — главное правило.
        parts.append("GEOMETRY LOCK: keep every wall, corner, edge, window, door, opening, stair, ceiling line and every object exactly where image 1 has it, with the same perspective, sizes and proportions. Straight lines stay perfectly straight: no fisheye, no barrel distortion, no curved walls, no domed ceiling. Do not crop, zoom, extend or reframe.")
        let prefix = edit == nil ? "" : "Apart from the requested change: "
        parts.append(prefix + (outdoor
            ? "Do not add, remove, move or resize anything: no new windows, doors, buildings, fences, paths, trees, lamps or decor."
            : "Do not add, remove, move or resize anything: no new windows, doors, lamps, furniture, pictures, shelves, rugs, plants, curtains or decor."))
        if allowDecor && feature != .windowPlate {
            parts.append(outdoor
                ? "Every small object in image 1 (planters, garden furniture, cushions, lanterns) is real: render each one as a real object in its place."
                : "Every small object in image 1 (books, cushions, throws, vases, bowls, towels, plants) is real: render each one as a real object in its place.")
        }
        if feature == .windowPlate {
            parts.append("Every building, street, tree and the horizon stay exactly as in image 1; never add buildings or change their sizes. Real facades, real trees, a natural sky. No people or text.")
        } else if view == .exterior {
            parts.append("Real facade materials, a real roof covering, a real lawn and trees with natural variation. No people, cars, animals or text.")
        } else {
            parts.append("Real materials at true scale: wood grain, fabric weave, matte plaster, stone, tile joints, following each surface in perspective. Keep the colours of image 1.")
        }
        if feature == .scan { parts.append("Turn scan noise, holes and smeared textures into the real surfaces they belong to, without changing any shape.") }
        if let style, !style.isEmpty { parts.append(Self.sentence("Finishes and style (materials and colours only, never the geometry): \(style)")) }
        switch light {
        case .day: parts.append(outdoor ? "Soft natural daylight under a lightly clouded sky, balanced exposure." : "Soft natural daylight from the windows, balanced exposure like a professional real-estate photo; ceiling lights are small recessed downlights.")
        case .golden: parts.append("Warm low golden-hour sun with long soft shadows, balanced exposure.")
        case .evening: parts.append(outdoor ? "Evening: warm light glowing from inside the windows, deep blue dusk sky, balanced exposure." : "Evening: warm interior lamps on, deep blue dusk outside, balanced exposure.")
        }
        parts.append("No glare, no bright white blobs, no blown-out highlights, no lens flare, no bloom, no haze. Glass is clear and almost invisible; matte surfaces stay matte.")
        if feature != .windowPlate {
            switch outside {
            case .sketch: parts.append(view == .exterior
                ? "Around the house keep exactly the ground, trees, neighbouring buildings, horizon and sky of image 1, at the same places and scale."
                : "Through windows and open doors keep exactly what image 1 shows outside, at the same places and scale; never replace it with another view.")
            case .plain: parts.append("Through the windows show only soft bright daylight with a gently blurred natural outside; never invent buildings or streets.")
            case .none: parts.append("Keep the plain background around the model as in image 1; add no landscape, garden or street.")
            }
        }
        if let setting, !setting.isEmpty { parts.append(Self.sentence("Setting: \(setting)")) }
        if let edit, !edit.isEmpty {
            parts.append("Change only the marked area (inside the red circle, or the white area of the mask): \(Self.sentence(edit)) Remove the red circle completely; everything else stays exactly as in image 1.")
        }
        if let fix, !fix.isEmpty { parts.append("The previous attempt failed an automatic check: \(Self.sentence(fix)) Fix this.") }
        let cleanFacts = facts.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanFacts.isEmpty { parts.append("Scene facts: " + String(cleanFacts.prefix(6000))) }
        parts.append("Return one photograph only, with no text, borders or watermarks.")
        let text = parts.joined(separator: "\n")
        // Слово «equirectangular» не должно попасть в просьбу даже из фактов сцены.
        return text.replacingOccurrences(of: "equirectangular", with: "perspective", options: .caseInsensitive)
            .replacingOccurrences(of: "equi-rectangular", with: "perspective", options: .caseInsensitive)
    }

    /// Скан в выбранном образе («Зима», «Ночь с фонарями», «Как в игре»…) — как composeLookPrompt на сервере: образ меняет
    /// свет, время суток, погоду и сезон; задача фотографа недвижимости, дневной свет и запрет на дымку здесь не идут.
    /// Замок геометрии остаётся весь.
    private func lookPrompt(facts: String, style: String) -> String {
        let lens = String(format: "%.0f", fov)
        let exterior = view == .exterior
        var parts: [String] = ["Image 1 is a 3D scan of a real place, seen through a rectilinear \(lens)° lens."]
        for (index, role) in roles.enumerated() {
            let n = index + 2
            switch role {
            case .lines: parts.append("Image \(n) is an exact line drawing of image 1: every edge of your photo lies on these lines.")
            case .outside: parts.append("Image \(n) is the real view outside: what is seen through the windows must match it.")
            case .anchor: parts.append("Image \(n) is an approved photo of another view of the same place: use exactly its materials and photographic style.")
            case .mask: parts.append("Image \(n) is a mask: white marks the only area you may change.")
            case .product: parts.append("Image \(n) shows a real product placed here: match its shape, colour and material.")
            }
        }
        parts.append("Turn image 1 into a real photograph of the same place in the look described below, taken from exactly the same camera position, direction and field of view.")
        parts.append("GEOMETRY LOCK: keep every wall, corner, edge, window, door, opening, stair, ceiling line and every object exactly where image 1 has it, with the same perspective, sizes and proportions. Straight lines stay perfectly straight: no fisheye, no barrel distortion, no curved walls, no domed ceiling. Do not crop, zoom, extend or reframe.")
        parts.append((edit == nil ? "" : "Apart from the requested change: ")
            + "Do not add, remove, move or resize anything: no new windows, doors, walls, buildings, furniture, pictures, shelves, rugs, plants, curtains, fences, trees, vehicles, people or decor, and nothing new on plain walls, floors, ceilings or ground."
            + " Light may glow from lamps and windows already in image 1 or fall in from outside the frame; snow, frost or rain may lie on surfaces without changing any shape.")
        parts.append(exterior
            ? "The house, roof, every window and door, the terrace, fence, paths and trees stay exactly as in image 1, with real facade and roof materials and a real lawn and trees in the season of the look. No people, cars, animals or text."
            : "Real materials at true scale: wood grain, fabric weave, plaster, stone, tile joints; textures follow each surface in perspective. Every surface keeps its material unless the look asks for new finishes.")
        parts.append("Turn scan noise, holes and smeared textures into the real surfaces they belong to, without changing any shape.")
        parts.append("Look: " + Self.sentence(style) + " The look may change the light, time of day, weather, season, finishes and photographic mood; it never changes the camera, the framing or the geometry.")
        parts.append("Light follows the look: natural exposure for its time of day and weather, real shadows cast by the light sources it implies, and every edge of image 1 stays visible.")
        parts.append("No glare, no bright white blobs, no blown-out highlights, no lens flare. Glass is clear; matte surfaces stay matte. Haze, mist, falling snow or light beams only where the look asks for them, and never thick enough to hide an edge of image 1.")
        parts.append("What is seen outside takes the same time of day, weather and season as the look.")
        if let setting, !setting.isEmpty { parts.append(Self.sentence("Setting: \(setting)")) }
        if let edit, !edit.isEmpty {
            parts.append("Change only the marked area (inside the red circle, or the white area of the mask): \(Self.sentence(edit)) Remove the red circle completely; everything else stays exactly as in image 1.")
        }
        if let fix, !fix.isEmpty { parts.append("The previous attempt failed an automatic check: \(Self.sentence(fix)) Fix this.") }
        let cleanFacts = facts.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanFacts.isEmpty { parts.append("Scene facts: " + String(cleanFacts.prefix(6000))) }
        parts.append("Return one photograph only, with no text, borders or watermarks.")
        return parts.joined(separator: "\n")
            .replacingOccurrences(of: "equirectangular", with: "perspective", options: .caseInsensitive)
            .replacingOccurrences(of: "equi-rectangular", with: "perspective", options: .caseInsensitive)
    }
}
