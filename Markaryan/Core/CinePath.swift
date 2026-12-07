import Foundation

// MARK: - Кино‑прогулка: опорные кадры по настоящему пути тура и трек камеры для мини‑карты.
// Только Foundation — проверяется тестами (Tests/Cine). Координаты — метры плана, как у WalkPose.
//
// Как снимается видео: по пути тура (WalkMap.tour) ставятся опорные кадры — через каждый метр пути или поворот
// взгляда на 0,35 рад, плюс начало и конец каждого кадра тура. ИИ рисует только их — строго по точному 3D‑эскизу
// с проверкой геометрии. Кадры видео между ними — проекция двух соседних опорных кадров на точную 3D‑геометрию
// по точной глубине (CineProjector): ничего не тянется и не рвётся, как бывает с «объёмом» из одной картинки.

/// Опорный кадр: точная поза на пути тура и момент видео, когда камера в ней.
struct CineKeyframe: Codable, Equatable, Sendable {
    /// Номер по порядку во всём туре этажа (имя файла k<index>.jpg).
    let index: Int
    /// Номер кадра тура (WalkMap.tour()).
    let shot: Int
    /// Комната кадра тура.
    let room: Int
    let x: Double
    let y: Double
    let yaw: Double
    let pitch: Double
    /// Время в видео (кадры тура подряд, как в WalkMap.tourFrame).
    let time: Double

    var pose: WalkPose { WalkPose(x: x, y: y, yaw: yaw, pitch: pitch) }
}

enum CinePath {
    /// Опорный кадр — через каждый метр пути…
    static let spacing = 1.0
    /// …или поворот взгляда на 0,35 рад (≈ 20°).
    static let yawStep = 0.35
    static let maxPerShot = 6
    /// Не больше 24 кадров ИИ на этаж (цена): шаг растёт в 1,25 раза, пока не уложимся.
    static let maxPerFloor = 24
    /// Опорные кадры: 90° по горизонтали, 16:9.
    static let keyFOV = 90.0
    /// Видео: 70° по горизонтали — внутри опорного кадра с запасом на движение между ними.
    static let videoFOV = 70.0
    /// Шаг выборки пути (как кадры видео).
    static let sampleRate = 30.0

    /// Опорные кадры всех кадров тура подряд: по времени, номера по порядку.
    static func keyframes(shots: [WalkShot]) -> [CineKeyframe] {
        guard !shots.isEmpty else { return [] }
        var spacing = self.spacing, yawStep = self.yawStep
        for _ in 0..<40 {
            let times = shots.map { placed($0, spacing: spacing, yawStep: yawStep) }
            if times.reduce(0, { $0 + $1.count }) <= maxPerFloor { return assemble(shots, times: times) }
            spacing *= 1.25
            yawStep *= 1.25
        }
        // Кадров тура больше, чем помещается по два: всё равно начало и конец каждого (неподвижный — один кадр).
        // Один кадр в середине не покрывает панораму ±0,55 рад и сдвиг до 1,5 м — по краям видео был бы голый 3D.
        // Здесь лимит этажа превышается: качество важнее, цена честно показана до запуска.
        return assemble(shots, times: shots.map { ends($0) })
    }

    /// Начало и конец кадра тура; неподвижный (или нулевой длины) — только начало.
    private static func ends(_ shot: WalkShot) -> [Double] {
        let duration = max(0, shot.duration)
        guard duration > 0 else { return [0] }
        let still = step(WalkMap.pose(shot, at: 0), WalkMap.pose(shot, at: duration)) < 1e-6
        return still ? [0] : [0, duration]
    }

    /// Два опорных кадра того же кадра тура вокруг момента t и доля второго (плавно по времени).
    /// До первого кадра — (0, 0, 0), после последнего кадра своего кадра тура — (a, a, 0). Пустой список — (0, 0, 0).
    static func bracket(_ t: Double, keyframes: [CineKeyframe]) -> (a: Int, b: Int, mix: Double) {
        guard let first = keyframes.first, t >= first.time else { return (0, 0, 0) }
        var lo = 0, hi = keyframes.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if keyframes[mid].time <= t { lo = mid } else { hi = mid - 1 }
        }
        let b = lo + 1
        guard b < keyframes.count, keyframes[b].shot == keyframes[lo].shot else { return (lo, lo, 0) }
        return (lo, b, mixing(t, keyframes[lo], keyframes[b]))
    }

    /// То же, но только среди опорных кадров кадра тура `shot` (на стыке кадров тура время у двух кадров одно).
    /// Номера — в общем списке; nil — у кадра тура нет опорных кадров.
    static func bracket(_ t: Double, keyframes: [CineKeyframe], shot: Int) -> (a: Int, b: Int, mix: Double)? {
        let own = keyframes.indices.filter { keyframes[$0].shot == shot }
        guard let first = own.first else { return nil }
        guard t > keyframes[first].time else { return (first, first, 0) }
        var a = first
        for index in own where keyframes[index].time <= t { a = index }
        guard let b = own.first(where: { keyframes[$0].time > keyframes[a].time }) else { return (a, a, 0) }
        return (a, b, mixing(t, keyframes[a], keyframes[b]))
    }

    private static func mixing(_ t: Double, _ a: CineKeyframe, _ b: CineKeyframe) -> Double {
        let span = b.time - a.time
        guard span > 1e-9 else { return 0 }
        return WalkMap.smooth((t - a.time) / span)
    }

    /// Насколько далеко две позы в «шагах»: метры пути по `spacing` или поворот по `yawStep` — что больше.
    static func step(_ a: WalkPose, _ b: WalkPose, spacing: Double = CinePath.spacing, yawStep: Double = CinePath.yawStep) -> Double {
        let distance = hypot(b.x - a.x, b.y - a.y)
        let turn = abs(remainder(b.yaw - a.yaw, 2 * .pi))
        return max(distance / max(1e-9, spacing), turn / max(1e-9, yawStep))
    }

    // MARK: Расстановка

    /// Моменты опорных кадров внутри одного кадра тура (секунды от его начала).
    private static func placed(_ shot: WalkShot, spacing: Double, yawStep: Double) -> [Double] {
        let duration = max(0, shot.duration)
        let start = WalkMap.pose(shot, at: 0)
        var times: [Double] = [0]
        var last = start
        let samples = Int((duration * sampleRate).rounded(.up))
        if samples > 1 {
            for i in 1..<samples {
                let tau = Double(i) / sampleRate
                guard tau < duration else { break }
                let pose = WalkMap.pose(shot, at: tau)
                if step(last, pose, spacing: spacing, yawStep: yawStep) >= 1 {
                    times.append(tau)
                    last = pose
                }
            }
        }
        let end = WalkMap.pose(shot, at: duration)
        // Последний поставленный кадр почти у конца — конец его заменит (лишний кадр ИИ ничего не добавит).
        if times.count > 1, step(last, end, spacing: spacing, yawStep: yawStep) < 0.25 { times.removeLast() }
        let still = times.count == 1 && step(start, end, spacing: spacing, yawStep: yawStep) < 1e-6
        if duration > 0, !still { times.append(duration) }
        // Не больше maxPerShot: сливаем самые близкие соседние кадры (начало и конец остаются на месте).
        while times.count > maxPerShot {
            var closest = 0, best = Double.infinity
            for i in 0..<(times.count - 1) {
                let d = step(WalkMap.pose(shot, at: times[i]), WalkMap.pose(shot, at: times[i + 1]), spacing: spacing, yawStep: yawStep)
                if d < best { best = d; closest = i }
            }
            if closest == 0 {
                times.remove(at: 1)
            } else if closest + 1 == times.count - 1 {
                times.remove(at: closest)
            } else {
                let middle = (times[closest] + times[closest + 1]) / 2
                times.replaceSubrange(closest...(closest + 1), with: [middle])
            }
        }
        return times
    }

    private static func assemble(_ shots: [WalkShot], times: [[Double]]) -> [CineKeyframe] {
        var out: [CineKeyframe] = []
        var start = 0.0
        for (s, shot) in shots.enumerated() {
            for tau in times[s] {
                let pose = WalkMap.pose(shot, at: tau)
                out.append(CineKeyframe(index: out.count, shot: s, room: shot.room, x: pose.x, y: pose.y, yaw: pose.yaw, pitch: pose.pitch,
                                        time: start + tau))
            }
            start += shot.duration
        }
        return out
    }
}

// MARK: - Трек камеры: где камера на плане в каждый момент видео (мини‑карта и подписи на экране)

struct CineTrack: Codable, Equatable {
    struct Sample: Codable, Equatable {
        var t: Double
        /// Номер кадра (фото‑тура), к которому относится момент: подпись комнаты и мини‑карта.
        var shot: Int
        var mix: Double
        /// Смещение камеры в кадре: вправо, вперёд (м), доворот (рад); b — у следующего кадра во время перетекания.
        var a: [Double]
        var b: [Double]?
        /// Точная поза камеры на плане: x, y, yaw, pitch (новые прогулки по опорным кадрам). Нет — поза по кадрам и смещениям.
        var p: [Double]? = nil
    }
    var duration: Double
    var shotStarts: [Double]
    var shotLength: Double
    var fade: Double
    var samples: [Sample]

    static func load(_ url: URL) -> CineTrack? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(CineTrack.self, from: $0) }
    }

    /// Кадр, примесь следующего и поза на плане в момент t (точная поза трека или поза кадров со смещениями камеры).
    func state(at t: Double, poses: [WalkPose?]) -> (shot: Int, mix: Double, local: Double, pose: WalkPose?) {
        guard !samples.isEmpty else { return (0, 0, 0, nil) }
        var lo = 0, hi = samples.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if samples[mid].t <= t { lo = mid } else { hi = mid - 1 }
        }
        let s = samples[lo]
        let n = lo + 1 < samples.count && samples[lo + 1].shot == s.shot ? samples[lo + 1] : s
        let u = n.t > s.t ? min(1, max(0, (t - s.t) / (n.t - s.t))) : 0
        func lerp(_ a: [Double], _ b: [Double]?) -> [Double] { guard let b, b.count == a.count else { return a }; return zip(a, b).map { $0 + ($1 - $0) * u } }
        let mix = s.mix + (n.mix - s.mix) * u
        let local = t - (shotStarts.indices.contains(s.shot) ? shotStarts[s.shot] : 0)
        if let p = s.p, p.count >= 4 {
            let q = (n.p?.count ?? 0) >= 4 ? n.p ?? p : p
            let from = WalkPose(x: p[0], y: p[1], yaw: p[2], pitch: p[3]), to = WalkPose(x: q[0], y: q[1], yaw: q[2], pitch: q[3])
            return (s.shot, mix, local, Self.lerp(from, to, u))
        }
        let here = Self.moved(poses.indices.contains(s.shot) ? poses[s.shot] : nil, lerp(s.a, n.a))
        if mix > 0, let b = s.b, poses.indices.contains(s.shot + 1), let here, let next = Self.moved(poses[s.shot + 1], lerp(b, n.b)) {
            return (s.shot, mix, local, Self.lerp(here, next, mix))
        }
        return (s.shot, mix, local, here)
    }

    /// Поза между двумя (поворот — кратчайшим путём), как PhotoTourMath.lerp.
    static func lerp(_ a: WalkPose, _ b: WalkPose, _ u: Double) -> WalkPose {
        let turn = remainder(b.yaw - a.yaw, 2 * .pi)
        return WalkPose(x: a.x + (b.x - a.x) * u, y: a.y + (b.y - a.y) * u, yaw: a.yaw + turn * u, pitch: a.pitch + (b.pitch - a.pitch) * u)
    }

    private static func moved(_ pose: WalkPose?, _ o: [Double]) -> WalkPose? {
        guard let pose, o.count >= 3 else { return pose }
        let c: Double = cos(pose.yaw), sn: Double = sin(pose.yaw)
        let side: Double = o[0], ahead: Double = o[1]
        let x: Double = pose.x - sn * side + c * ahead
        let y: Double = pose.y + c * side + sn * ahead
        return WalkPose(x: x, y: y, yaw: pose.yaw + o[2], pitch: pose.pitch)
    }
}
