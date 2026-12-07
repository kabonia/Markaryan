import Foundation

// Кино‑прогулка: опорные кадры по пути тура (шаг пути, шаг поворота, лимиты на кадр тура и этаж, порядок, время),
// пары опорных кадров вокруг момента видео, трек камеры (старый JSON без поз и новый с позами). Run: sh Tests/run.sh

var passed = 0
func check(_ c: @autoclosure () -> Bool, _ name: String) { if !c() { fatalError("FAIL: \(name)") }; passed += 1 }
func near(_ a: Double, _ b: Double, _ tol: Double, _ name: String) { check(abs(a - b) <= tol, "\(name): \(a) ≠ \(b)") }

func shot(_ room: Int, from: (Double, Double, Double), to: (Double, Double, Double), duration: Double) -> WalkShot {
    WalkShot(room: room, from: WalkPose(x: from.0, y: from.1, yaw: from.2, pitch: -0.06),
             to: WalkPose(x: to.0, y: to.1, yaw: to.2, pitch: -0.03), duration: duration)
}

/// Общие свойства любого набора опорных кадров.
func checkOrder(_ keys: [CineKeyframe], shots: [WalkShot], _ name: String) {
    var start = 0.0
    var starts: [Double] = []
    for s in shots { starts.append(start); start += s.duration }
    for (i, k) in keys.enumerated() {
        check(k.index == i, "\(name): numbers in order")
        check(shots.indices.contains(k.shot), "\(name): shot exists")
        check(k.room == shots[k.shot].room, "\(name): room of the shot")
        check(k.time >= starts[k.shot] - 1e-9 && k.time <= starts[k.shot] + shots[k.shot].duration + 1e-9, "\(name): time inside its shot")
        // Поза — точно на пути тура в этот момент.
        let p = WalkMap.pose(shots[k.shot], at: k.time - starts[k.shot])
        near(k.x, p.x, 1e-9, "\(name): x on the path")
        near(k.y, p.y, 1e-9, "\(name): y on the path")
        near(k.yaw, p.yaw, 1e-9, "\(name): yaw on the path")
        check(k.pose == WalkPose(x: k.x, y: k.y, yaw: k.yaw, pitch: k.pitch), "\(name): pose")
    }
    for (a, b) in zip(keys, keys.dropFirst()) {
        check(b.time >= a.time, "\(name): time never goes back")
        check(b.shot >= a.shot, "\(name): shots in order")
    }
}

// 1. Прямо 3 м за 6 с без поворота: кадр через каждый метр пути, начало и конец — всегда.
let straight = [shot(0, from: (0, 0, 0), to: (3, 0, 0), duration: 6)]
let a = CinePath.keyframes(shots: straight)
checkOrder(a, shots: straight, "straight")
check(a.count == 4, "straight: 4 keyframes, got \(a.count)")
near(a.first?.time ?? -1, 0, 1e-12, "straight: starts at 0")
near(a.last?.time ?? -1, 6, 1e-12, "straight: ends at the shot end")
near(a.last?.x ?? -1, 3, 1e-9, "straight: last at the end pose")
for (p, q) in zip(a, a.dropFirst()) {
    let d = hypot(q.x - p.x, q.y - p.y)
    check(d <= CinePath.spacing + 0.05, "straight: spacing ≤ 1 m + one sample (\(d))")
    check(d >= CinePath.spacing * 0.25, "straight: no near-duplicates (\(d))")
}

// 2. Поворот на месте на 1,4 рад: кадр через каждые 0,35 рад.
let turn = [shot(1, from: (2, 2, 0), to: (2, 2, 1.4), duration: 5)]
let b = CinePath.keyframes(shots: turn)
checkOrder(b, shots: turn, "turn")
check(b.count == 5, "turn: 5 keyframes, got \(b.count)")
for (p, q) in zip(b, b.dropFirst()) {
    let d = abs(q.yaw - p.yaw)
    check(d <= CinePath.yawStep + 0.02, "turn: yaw step ≤ 0.35 + one sample (\(d))")
    check(d >= CinePath.yawStep * 0.25, "turn: yaw step not tiny (\(d))")
}

// 3. Длинный проход 10 м: не больше 6 кадров на кадр тура, начало и конец на месте.
let long = [shot(2, from: (0, 0, 0), to: (10, 0, 0), duration: 9)]
let c = CinePath.keyframes(shots: long)
checkOrder(c, shots: long, "long")
check(c.count == CinePath.maxPerShot, "long: capped at maxPerShot, got \(c.count)")
near(c.first?.x ?? -1, 0, 1e-9, "long: starts at the start")
near(c.last?.x ?? -1, 10, 1e-9, "long: ends at the end")

// 4. Этаж из шести кадров тура: не больше 24 кадров, в каждом кадре тура — начало и конец.
let level = (0..<6).map { i in shot(i, from: (0, Double(i) * 5, 0), to: (3, Double(i) * 5, 1), duration: 7) }
let d = CinePath.keyframes(shots: level)
checkOrder(d, shots: level, "floor")
check(d.count <= CinePath.maxPerFloor, "floor: ≤ 24 keyframes, got \(d.count)")
var floorStart = 0.0
for (s, item) in level.enumerated() {
    let own = d.filter { $0.shot == s }
    check(own.count >= 2, "floor: shot \(s) has at least start and end")
    near(own.first?.time ?? -1, floorStart, 1e-9, "floor: shot \(s) starts with a keyframe")
    near(own.last?.time ?? -1, floorStart + item.duration, 1e-9, "floor: shot \(s) ends with a keyframe")
    check(own.count <= CinePath.maxPerShot, "floor: shot \(s) within maxPerShot")
    floorStart += item.duration
}
// Без лимита этажа кадров было бы больше: шаг вырос.
check(level.map { CinePath.keyframes(shots: [$0]).count }.reduce(0, +) >= d.count, "floor: the cap only removes keyframes")

// 5. Кадров тура больше, чем помещается по два: всё равно начало и конец каждого (лимит этажа превышается),
// неподвижный кадр тура — один кадр.
var many = (0..<15).map { i in shot(i, from: (0, Double(i) * 5, 0), to: (3, Double(i) * 5, 1), duration: 7) }
many.append(shot(15, from: (1, 80, 0), to: (1, 80, 0), duration: 4))
let e = CinePath.keyframes(shots: many)
checkOrder(e, shots: many, "many")
check(e.count == 15 * 2 + 1, "many: start and end of every moving shot, one for the still shot, got \(e.count)")
var manyStart = 0.0
for (s, item) in many.enumerated() {
    let own = e.filter { $0.shot == s }
    near(own.first?.time ?? -1, manyStart, 1e-9, "many: shot \(s) starts with a keyframe")
    if s < 15 {
        check(own.count == 2, "many: shot \(s) has start and end")
        near(own.last?.time ?? -1, manyStart + item.duration, 1e-9, "many: shot \(s) ends with a keyframe")
    } else {
        check(own.count == 1, "many: still shot has one keyframe")
    }
    manyStart += item.duration
}

// 6. Камера стоит: один кадр.
check(CinePath.keyframes(shots: [shot(0, from: (1, 1, 0), to: (1, 1, 0), duration: 5)]).count == 1, "still camera: one keyframe")
check(CinePath.keyframes(shots: []).isEmpty, "no shots: no keyframes")

// 7. Пары вокруг момента: из одного кадра тура, доля 0…1, A не позже t, B позже.
for (keys, shots) in [(a, straight), (d, level)] {
    let total = WalkMap.duration(shots)
    var t = 0.0
    while t <= total + 1e-9 {
        let p = CinePath.bracket(t, keyframes: keys)
        check(keys.indices.contains(p.a) && keys.indices.contains(p.b), "bracket: indices")
        check(keys[p.a].shot == keys[p.b].shot, "bracket: same shot at \(t)")
        check(p.mix >= 0 && p.mix <= 1, "bracket: mix in 0…1 at \(t)")
        check(keys[p.a].time <= t + 1e-9, "bracket: A not after t")
        if p.b != p.a { check(keys[p.b].time >= t - 1e-9, "bracket: B not before t") } else { check(p.mix == 0, "bracket: single keyframe — no mix") }
        t += 0.05
    }
}
// В самой опорной позе — только она.
for k in a {
    let p = CinePath.bracket(k.time, keyframes: a)
    check(a[p.a].index == k.index && p.mix == 0, "bracket at a keyframe: exactly that keyframe")
}
// Середина между кадрами — плавная доля ½.
let middle = CinePath.bracket((a[1].time + a[2].time) / 2, keyframes: a)
check(middle.a == 1 && middle.b == 2, "bracket middle: the two around")
near(middle.mix, 0.5, 1e-9, "bracket middle: smoothstep ½")
let before = CinePath.bracket(-1, keyframes: a), empty = CinePath.bracket(1, keyframes: [])
check(before.a == 0 && before.b == 0 && before.mix == 0, "bracket before the start")
check(empty.a == 0 && empty.b == 0 && empty.mix == 0, "bracket without keyframes")
// Внутри своего кадра тура — даже на стыке кадров тура.
let joint = 7.0
if let own = CinePath.bracket(joint, keyframes: d, shot: 0) {
    check(d[own.a].shot == 0 && d[own.b].shot == 0, "bracket(shot:) stays in shot 0 at the joint")
} else { check(false, "bracket(shot:) finds shot 0") }
if let own = CinePath.bracket(joint, keyframes: d, shot: 1) {
    check(d[own.a].shot == 1 && own.mix == 0, "bracket(shot:) starts shot 1 at its first keyframe")
} else { check(false, "bracket(shot:) finds shot 1") }
check(CinePath.bracket(1, keyframes: d, shot: 99) == nil, "bracket(shot:) of a shot without keyframes")

// 8. Трек камеры: старый JSON без поз читается, поза — по кадрам и смещению камеры.
let old = #"{"duration":9,"shotStarts":[0,4],"shotLength":5,"fade":1,"samples":[{"t":0,"shot":0,"mix":0,"a":[0,0,0]},{"t":0.1,"shot":0,"mix":0,"a":[0,0.1,0]}]}"#
if let track = try? JSONDecoder().decode(CineTrack.self, from: Data(old.utf8)) {
    check(track.samples.allSatisfy { $0.p == nil }, "old track: no poses")
    let state = track.state(at: 0.05, poses: [WalkPose(x: 1, y: 2, yaw: 0)])
    near(state.pose?.x ?? -1, 1.05, 1e-9, "old track: moved ahead along the frame pose")
    near(state.pose?.y ?? -1, 2, 1e-9, "old track: y from the frame pose")
    check(state.shot == 0, "old track: shot")
} else { check(false, "old track decodes") }

// Новый трек: точные позы, туда и обратно через JSON; state(at:) берёт позу из трека.
let fresh = CineTrack(duration: 1, shotStarts: [0], shotLength: 1, fade: 0.45, samples: [
    CineTrack.Sample(t: 0, shot: 0, mix: 0, a: [0, 0, 0], b: nil, p: [1, 2, 3.0, -0.05]),
    CineTrack.Sample(t: 0.1, shot: 0, mix: 0, a: [0, 0, 0], b: nil, p: [2, 4, -3.0, -0.03]),
])
if let data = try? JSONEncoder().encode(fresh), let back = try? JSONDecoder().decode(CineTrack.self, from: data) {
    check(back == fresh, "new track round-trips")
    let text = String(decoding: data, as: UTF8.self)
    check(text.contains("\"p\""), "new track writes poses")
} else { check(false, "new track encodes") }
let state = fresh.state(at: 0.05, poses: [])
near(state.pose?.x ?? -1, 1.5, 1e-9, "new track: x halfway")
near(state.pose?.y ?? -1, 3, 1e-9, "new track: y halfway")
near(state.pose.map { abs(remainder($0.yaw, 2 * .pi)) } ?? 0, .pi, 1e-6, "new track: yaw turns the short way across ±π")
near(state.pose?.pitch ?? 0, -0.04, 1e-9, "new track: pitch halfway")
let noPose = CineTrack(duration: 1, shotStarts: [0], shotLength: 1, fade: 1, samples: [CineTrack.Sample(t: 0, shot: 0, mix: 0, a: [0, 0, 0], b: nil)])
if let data = try? JSONEncoder().encode(noPose) {
    check(!String(decoding: data, as: UTF8.self).contains("\"p\""), "old-style sample writes no p")
}

print("Cine tests passed: \(passed)")
