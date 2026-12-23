import Foundation

// MARK: - Правила 3D‑студии без экрана: сколько держать сообщение, угол обзора «Глаз», кадр рендера, значки мебели на плане,
// какой снятый дом показать «Снаружи». Проверяются тестами `Tests/StudioRules`.

/// Сколько секунд видно сообщение студии: короткое — 4, длинное — до 8. Ошибка сама не уходит — её здесь нет.
enum StudioMessageTime {
    static let short = 4.0
    static let long = 8.0

    /// Человек читает около трёх слов в секунду; первые шесть слов укладываются в короткий срок. С VoiceOver — вдвое дольше.
    static func seconds(_ text: String, voiceOver: Bool = false) -> Double {
        let words = text.split { $0 == " " || $0 == "\n" }.count
        // Китайский пишется без пробелов: два знака — примерно слово.
        let signs = text.unicodeScalars.filter { (0x4E00...0x9FFF).contains($0.value) }.count / 2
        let time = min(long, max(short, short + Double(max(words, signs) - 6) * 0.4))
        return voiceOver ? time * 2 : time
    }
}

/// Угол обзора камеры студии (по высоте экрана). Дом и комнаты сверху — узкий, без искажений; у глаз — широкий: на телефоне
/// видна комната, а не полоска стены.
enum StudioLens {
    static let overview = 38.0
    /// Шире по высоте не берём: края начинают тянуться.
    static let tallest = 80.0
    /// Сколько градусов по ширине хочется видеть у глаз.
    static let eyeAcross = 62.0
    /// Ниже этой высоты камера «у глаз», выше второй — обычный вид сверху; между ними угол меняется плавно.
    static let low = 1.9, high = 3.6

    /// У глаз: 62° по ширине, но не больше 80° по высоте и не уже обычного. `aspect` — ширина экрана к высоте.
    static func eye(aspect: Double) -> Double {
        let a = max(0.2, min(4, aspect.isFinite ? aspect : 0.5))
        let up = 2 * atan(tan(eyeAcross * .pi / 360) / a) * 180 / .pi
        return min(tallest, max(overview, up))
    }

    /// Угол для высоты камеры над полом.
    static func angle(height: Double, aspect: Double) -> Double {
        guard height.isFinite else { return overview }
        let t = max(0, min(1, (height - low) / (high - low)))
        let smooth = t * t * (3 - 2 * t)
        let wide = eye(aspect: aspect)
        return wide + (overview - wide) * smooth
    }
}

/// «Рендер»: всё, что было видно в свободной части экрана, должно целиком лечь в белую рамку кадра.
enum StudioFrameFit {
    /// Место на экране: середина от середины экрана (вправо и вниз) и размеры, точки.
    struct Area: Equatable {
        var x: Double, y: Double, width: Double, height: Double
    }

    /// Во сколько раз отодвинуть камеру (или расширить обзор), чтобы `old` поместилось в `new`; ближе не подводим.
    static func scale(old: Area, new: Area) -> Double {
        guard new.width > 1, new.height > 1 else { return 1 }
        return max(1, max(old.width / new.width, old.height / new.height))
    }

    /// Новое место глаза: точка под серединой `old` на глубине `depth` оказывается в середине `new`, вокруг неё — во столько
    /// раз больше. `tanUp` — тангенс половины угла по высоте, `screen` — высота экрана в точках.
    static func eye(_ eye: SIMD3<Double>, right: SIMD3<Double>, up: SIMD3<Double>, forward: SIMD3<Double>, depth: Double,
                    tanUp: Double, screen: Double, old: Area, new: Area) -> SIMD3<Double> {
        guard screen > 1, depth > 0 else { return eye }
        let k = scale(old: old, new: new)
        let far = depth * k
        let before = 2 * depth * tanUp / screen, after = 2 * far * tanUp / screen
        let point = eye + forward * depth + right * (old.x * before) - up * (old.y * before)
        return point - forward * far - right * (new.x * after) + up * (new.y * after)
    }

    /// У глаз камера не отходит (за спиной стена), а смотрит шире: новый угол по высоте, градусы (не больше 100).
    static func angle(_ degrees: Double, scale: Double) -> Double {
        let half = atan(tan(degrees * .pi / 360) * max(1, scale))
        return min(100, 2 * half * 180 / .pi)
    }

    /// На сколько наклонить взгляд вниз (радианы), чтобы середина рамки смотрела туда же, куда смотрела середина экрана.
    static func tilt(degrees: Double, screen: Double, old: Area, new: Area, wide: Double) -> Double {
        guard screen > 1 else { return 0 }
        let was = atan(old.y / (screen / 2) * tan(degrees * .pi / 360))
        let now = atan(new.y / (screen / 2) * tan(wide * .pi / 360))
        return max(-0.45, min(0.45, now - was))
    }
}

/// Мебель на плане простым видом сверху: спинка и подушки дивана, изголовье кровати, дверцы шкафа. Координаты — доли предмета:
/// `x` слева направо, `y` от стены (0) к лицу (1).
enum StudioPlanGlyph {
    enum Shape: Equatable {
        case line([SIMD2<Double>])
        case box(SIMD2<Double>, SIMD2<Double>)
        case oval(SIMD2<Double>, SIMD2<Double>)
    }

    static func shapes(kind: String, name: String, width: Double, depth: Double) -> [Shape] {
        let w = max(0.05, width), d = max(0.05, depth)
        let text = name.lowercased()
        func x(_ metres: Double) -> Double { min(0.45, metres / w) }
        func y(_ metres: Double) -> Double { min(0.45, metres / d) }
        func p(_ a: Double, _ b: Double) -> SIMD2<Double> { SIMD2(a, b) }
        switch kind {
        case "sofa":
            let arm = x(0.16), back = y(0.2)
            let seats = max(1, min(4, Int((w * (1 - 2 * arm) / 0.75).rounded())))
            var list: [Shape] = [.line([p(0, back), p(1, back)]), .line([p(arm, back), p(arm, 1)]), .line([p(1 - arm, back), p(1 - arm, 1)])]
            for i in 1..<max(1, seats) {
                let at = arm + (1 - 2 * arm) * Double(i) / Double(seats)
                list.append(.line([p(at, back), p(at, 1)]))
            }
            return list
        case "chair":
            if text.contains("кресло") {
                return [.line([p(0, y(0.18)), p(1, y(0.18))]), .line([p(x(0.14), y(0.18)), p(x(0.14), 1)]), .line([p(1 - x(0.14), y(0.18)), p(1 - x(0.14), 1)])]
            }
            return [.line([p(0, y(0.08)), p(1, y(0.08))])]
        case "bed":
            let head = y(0.12), pillow = min(0.32, 0.5 / d), gap = x(0.08)
            var list: [Shape] = [.line([p(0, head), p(1, head)])]
            if w >= 1.2 {
                list.append(.box(p(gap, head + 0.03), p(0.5 - gap / 2, head + pillow)))
                list.append(.box(p(0.5 + gap / 2, head + 0.03), p(1 - gap, head + pillow)))
            } else {
                list.append(.box(p(gap, head + 0.03), p(1 - gap, head + pillow)))
            }
            let fold = min(0.9, head + pillow + 0.08)
            list.append(.line([p(0, fold), p(1, fold)]))
            return list
        case "storage":
            if text.contains("камин") { return [.box(p(0.2, 0.35), p(0.8, 1))] }
            // Дверцы: по одной примерно на полметра, стык у лицевой кромки.
            let doors = max(1, min(6, Int((w / 0.5).rounded())))
            var list: [Shape] = [.line([p(0, 1 - y(0.06)), p(1, 1 - y(0.06))])]
            for i in 1..<max(1, doors) { list.append(.line([p(Double(i) / Double(doors), 0), p(Double(i) / Double(doors), 1)])) }
            return list
        case "table":
            return [.box(p(x(0.07), y(0.07)), p(1 - x(0.07), 1 - y(0.07)))]
        case "desk":
            return [.line([p(0, y(0.12)), p(1, y(0.12))]), .box(p(0.36, y(0.18)), p(0.64, min(0.7, y(0.18) + 0.25)))]
        case "tv":
            return [.line([p(0.03, 0.5), p(0.97, 0.5)])]
        case "kitchen":
            let modules = max(1, min(8, Int((w / 0.6).rounded())))
            var list: [Shape] = [.line([p(0, 1 - y(0.05)), p(1, 1 - y(0.05))])]
            for i in 1..<max(1, modules) { list.append(.line([p(Double(i) / Double(modules), 0), p(Double(i) / Double(modules), 1 - y(0.05))])) }
            return list
        case "appliance":
            if text.contains("плит") || text.contains("варочн") {
                return [(0.29, 0.3), (0.71, 0.3), (0.29, 0.7), (0.71, 0.7)].map { .oval(p($0.0, $0.1), p(0.15, 0.15)) }
            }
            return [.line([p(0, 1 - y(0.06)), p(1, 1 - y(0.06))])]
        case "toilet":
            return [.box(p(0.08, 0), p(0.92, 0.3)), .oval(p(0.5, 0.64), p(0.4, 0.33))]
        case "sink":
            return [.oval(p(0.5, 0.52), p(0.36, 0.34))]
        case "bathtub":
            return [.box(p(x(0.08), y(0.08)), p(1 - x(0.08), 1 - y(0.08)))]
        case "shower":
            return [.line([p(0, 0), p(1, 1)]), .line([p(1, 0), p(0, 1)])]
        case "washer":
            return [.oval(p(0.5, 0.55), p(0.32, 0.32))]
        case "boiler", "light", "plant":
            return [.oval(p(0.5, 0.5), p(0.34, 0.34))]
        case "stairs":
            let steps = max(3, min(16, Int((max(w, d) / 0.3).rounded())))
            return (1..<steps).map { i in
                let at = Double(i) / Double(steps)
                return w >= d ? .line([p(at, 0), p(at, 1)]) : .line([p(0, at), p(1, at)])
            }
        default:
            return []
        }
    }
}

/// «Снаружи»: какой дом показать. Свой снятый — всегда важнее примера; обмер ещё считается — ждём его, а не показываем чужой.
enum StudioHouseChoice: Equatable {
    /// Свой дом: собранный из комнат или снятый с улицы.
    case own
    /// Спрашиваем сервер, готов ли обмер.
    case asking
    /// Обмер отправлен и считается.
    case preparing
    /// Обмер есть, но сейчас его не достать (нет связи).
    case unreachable
    /// Своего нет — пример.
    case sample
    /// Квартира: дома снаружи нет.
    case none

    /// `link` — у объекта есть обмер дома; `status` — что ответил сервер (nil — не спросили или не ответил).
    static func pick(hasHouse: Bool, inBuilding: Bool, link: Bool, status: String?, asked: Bool) -> StudioHouseChoice {
        if hasHouse { return .own }
        if link {
            switch status {
            case "queued", "processing", "uploading": return .preparing
            case "failed": return inBuilding ? .none : .sample
            case nil: return asked ? .unreachable : .preparing
            default: return .unreachable
            }
        }
        return inBuilding ? .none : .sample
    }
}

/// Подписи номеров стен на плане и строка «Проверить: 5 мест».
enum StudioWords {
    /// 1 — `one`, 2…4 — `few`, остальное — `many` (русские окончания).
    static func form(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        let a = abs(n) % 10, b = abs(n) % 100
        if a == 1, b != 11 { return one }
        return (2...4).contains(a) && !(12...14).contains(b) ? few : many
    }
}
