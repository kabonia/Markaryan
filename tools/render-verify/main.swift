import Foundation

// Проверка кадров ИИ тем же RenderVerifier, что в приложении (режим «только картинка»: эталон — рёбра исходного
// кадра, как у фото и скана без 3D). Нужна для замеров движков рендера: доля брака, $ за принятый кадр.
// Собирается вместе с Core/RenderVerifier.swift (см. verify.py), картинки раскладывает в RGBA verify.py.
// usage: render-verify <before.rgba> <width> <height> <after.rgba> <width> <height> [exterior]
let a = CommandLine.arguments
guard a.count >= 7, let bw = Int(a[2]), let bh = Int(a[3]), let aw = Int(a[5]), let ah = Int(a[6]) else {
    FileHandle.standardError.write(Data("usage: render-verify before.rgba w h after.rgba w h [exterior]\n".utf8))
    exit(2)
}
func gray(_ path: String, _ w: Int, _ h: Int) -> GrayMap {
    guard let data = FileManager.default.contents(atPath: path) else { return GrayMap(width: 1, height: 1) }
    return RenderVerifier.luminance(rgba: [UInt8](data), width: w, height: h)
}
let before = gray(a[1], bw, bh)
let after = gray(a[4], aw, ah)
let score = RenderVerifier.score(reference: RenderVerifier.edges(before), sketch: before, candidate: after, classes: nil,
                                 checkOutside: false, exterior: a.count > 7 && a[7] == "exterior")
var out = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(score))) as? [String: Any] ?? [:]
out["strict"] = RenderVerifier.passes(score, .strict)
out["soft"] = RenderVerifier.passes(score, .soft)
out["quality"] = RenderVerifier.quality(score)
out["fix"] = RenderVerifier.fixText(score) ?? NSNull()
let json = (try? JSONSerialization.data(withJSONObject: out, options: [.sortedKeys])) ?? Data("{}".utf8)
print(String(decoding: json, as: UTF8.self))
