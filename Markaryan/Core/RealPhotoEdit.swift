import Foundation

/// Просьба к движку про настоящий снимок: комната, дом, двор. Результат — не «визуализация», а фотография: у нового настоящие размеры,
/// а свет, тени и шум — как у всего кадра. Для прежних сборок такой же текст собирает сервер (`server/src/photo-edit.js`, `redesignPrompt`).
enum RealPhotoEdit {
    private struct Words { let isNew: String, light: String, rest: String }

    private static let room = Words(
        isNew: "WHAT IS NEW is physically there, at true size: measure it against the door (about 200 cm high), the sockets and the radiator of image 1."
            + " Usual sizes: sofa 210 cm wide and 85 cm high, armchair 85 cm wide, coffee table 45 cm high, dining table 75 cm, floor lamp 160 cm, wardrobe 220 cm, 55-inch TV 123 cm wide."
            + " It stands where a sensible owner would put it: against a free wall or in a free corner; unless asked, it does not block a door, a window or a radiator."
            + " It stands on the floor or hangs on the wall in the perspective of image 1, and nearer things cover it."
            + " It is an ordinary shop-bought thing or ordinary tradesman's work: seams, slight creases, a little unevenness."
            + " Only what was asked for: no extra cushions, books, vases, plants or lamps.",
        light: "LIT BY THIS ROOM ONLY, unless the light itself was asked to change: the same light direction, colour and softness as on the things already in image 1;"
            + " its shadow falls the same way as theirs, with a dark contact line where it touches the floor or the wall and a weak reflection if the floor shines. New lamps are switched off.",
        rest: "framing, walls and their marks, floor and its scratches, ceiling, windows and the view outside, doors, radiators, pipes, sockets")

    private static let house = Words(
        isNew: "WHAT IS NEW is physically there, at true size: measure it against the front door (about 200 cm high) and the windows of image 1."
            + " It stands where a sensible owner would put it: on free ground beside the house; unless asked, it does not block a window, a door or a path."
            + " It follows the shape of this house and the slope and unevenness of this ground, in the perspective of image 1; grass, soil and leaves meet its base, and nearer things cover it."
            + " It is ordinary tradesman's work or an ordinary shop-bought thing: real boards, joints and fixings, slight unevenness."
            + " Only what was asked for: no extra decor, flowers or lights.",
        light: "LIT BY THIS SKY ONLY, unless the light itself was asked to change: the same weather, season, light direction, colour and softness as on the things already in image 1;"
            + " its shadow falls the same way as theirs, with a dark contact line where it meets the ground.",
        rest: "framing, the shape and size of the house and its roof, every window and door in its place, the ground and its patches, sky, trees, fence")

    /// `place` — что снято («living room», «house with its yard»), `wish` — что сделать, по‑английски; `outdoors` — дом и участок.
    static func prompt(place: String, wish: String, style: String? = nil, outdoors: Bool = false) -> String {
        let words = outdoors ? house : room
        var asked = wish.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = asked.last, last == "." || last.isWhitespace { asked.removeLast() }
        if asked.isEmpty { asked = "a light refresh of the finishes and textiles" }
        let done = [asked, style.map { "in the spirit of " + $0 }].compactMap { $0 }.joined(separator: ", ")
        return [
            "Image 1 is an unedited phone photo of a real \(place). Return the photo the same phone would take from the same spot a little later, after exactly this has really been done there: \(done).",
            words.isNew,
            words.light,
            "THE SAME CAMERA: the same exposure, white balance, contrast, sharpness, noise and shadow depth as the rest of the photo."
                + " What is new is not brighter, cleaner, sharper or more saturated than what stands beside it. Not a render, not a catalogue picture.",
            "EVERYTHING ELSE IS IMAGE 1, at the same pixels: \(words.rest) and every thing already there, each in its own place; only a loose thing standing exactly where the new one goes is moved aside."
                + " Where something was taken away, the floor and the wall behind it are seen. Nothing else is tidied up, repainted, relit or improved. No people, no text, no watermark."
        ].joined(separator: "\n\n")
    }

    /// «Новый дизайн» комнаты: отделка и мебель новые, а стены, окна, двери и трубы — те же, на тех же местах. `keep` — слова галочек «Что оставить».
    static func redesign(place: String, wish: String, style: String?, keep: [String]) -> String {
        func keeps(_ words: String) -> Bool { keep.contains { $0.contains(words) } }
        let floor = keeps("floor covering"), ceiling = keeps("the ceiling")
        var fixed = ["every wall, corner, ceiling and floor line"]
        fixed.append(keeps("windows and doors") ? "every window with its frame, sashes, sill and the view outside; every door leaf with its opening"
            : "every window opening with the view outside and every door opening (new frames, sills and door leaves are allowed)")
        fixed += keeps("pipes, risers") ? ["every radiator, riser, gas and water pipe, valve and ventilation grille", "every socket and switch"] : ["every radiator and ventilation grille"]
        if floor { fixed.append("the floor covering with its material, colour and pattern") }
        if ceiling { fixed.append("the ceiling with its finish and lights") }
        let finishes = floor ? (ceiling ? "walls" : "walls and ceiling") : (ceiling ? "walls and floor" : "walls, floor and ceiling")
        let asked = [wish.trimmingCharacters(in: .whitespacesAndNewlines), keep.isEmpty ? "" : "Keep exactly as in the photo: " + keep.joined(separator: ", ")].filter { !$0.isEmpty }
        var out = [
            "Image 1 is a phone photo of a real room. Show the same room after a finished renovation, used as a \(place): one real photograph taken from exactly the same camera position, direction, lens and framing.",
            "FIXED, copied from image 1 at exactly the same pixel position, size and shape: \(fixed.joined(separator: "; ")). Their number does not change: none removed, none added."
                + " Every door and window of image 1 stays clearly visible: a wall with a door never becomes a plain wall, and no wardrobe, wall panel, picture, curtain or furniture covers a door, a window or a radiator or narrows the wall next to it.",
            "NEW: finishes of the \(finishes)\(ceiling ? "" : ", ceiling lights"), furniture, textiles and decor; old furniture, worn finishes, loose wires and clutter are gone."
                + (style.map { " Style: \($0)." } ?? "") + " Furniture stands at true scale and leaves a clear way to the door."
        ]
        if !asked.isEmpty { out.append("Requested: \(asked.joined(separator: ". ")).") }
        out.append("A PHOTOGRAPH, not a 3D visualisation: soft natural daylight from the existing window is the main light, lamps are only a gentle accent; neutral white balance, balanced exposure, natural contrast; real materials at true scale (wood grain, fabric weave, matte paint, thin grout lines), small natural imperfections, soft contact shadows, sharp. Straight lines stay straight, vertical lines stay vertical; no crop or zoom."
            + " No glare, no bright white blobs, no blown-out highlights, no lens flare, no bloom, no haze. No people, no text, no watermark.")
        return out.joined(separator: "\n\n")
    }
}
