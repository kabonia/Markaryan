// Складывает снимки экранов по три в одну картинку с подписями: в чат уходит втрое меньше файлов, размер экранов прежний.
//   xcrun swift tools/mac-sheets.swift <папка для листов> <снимок.jpg> …
// Подпись — папка и имя снимка: «evening/maket-home».
import CoreGraphics
import CoreText
import Foundation
import ImageIO

let arguments = Array(CommandLine.arguments.dropFirst())
guard arguments.count > 1 else {
    print("Нужны папка и снимки")
    exit(2)
}
let folder = URL(fileURLWithPath: arguments[0], isDirectory: true)
let files = arguments.dropFirst().map { URL(fileURLWithPath: $0) }
let perSheet = 3
let gap = 16
let strip = 34

struct Shot {
    let name: String
    let image: CGImage
}

func load(_ url: URL) -> Shot? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
    let place = url.deletingLastPathComponent().lastPathComponent
    let title = url.deletingPathExtension().lastPathComponent
    return Shot(name: place + "/" + title, image: image)
}

func write(_ text: String, x: Int, y: Int, in context: CGContext) {
    let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 20, nil)
    let white = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
    let keys: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(kCTFontAttributeName as String): font,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): white,
    ]
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: keys))
    context.textPosition = CGPoint(x: x, y: y)
    CTLineDraw(line, context)
}

try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
var number = 0
for start in stride(from: 0, to: files.count, by: perSheet) {
    let part = files[start..<min(start + perSheet, files.count)]
    let shots = part.compactMap(load)
    guard let tallest = shots.map(\.image.height).max() else { continue }
    let width = shots.map(\.image.width).reduce(0, +) + gap * (shots.count - 1)
    let height = tallest + strip
    let info = CGImageAlphaInfo.noneSkipLast.rawValue
    guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info) else { continue }
    context.setFillColor(CGColor(red: 0.16, green: 0.2, blue: 0.5, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    var x = 0
    for shot in shots {
        context.draw(shot.image, in: CGRect(x: x, y: 0, width: shot.image.width, height: shot.image.height))
        write(shot.name, x: x + 6, y: tallest + 10, in: context)
        x += shot.image.width + gap
    }
    number += 1
    let target = folder.appendingPathComponent(String(format: "%02d.jpg", number))
    guard let sheet = context.makeImage(),
          let output = CGImageDestinationCreateWithURL(target as CFURL, "public.jpeg" as CFString, 1, nil) else { continue }
    let options = [kCGImageDestinationLossyCompressionQuality as String: 0.7] as CFDictionary
    CGImageDestinationAddImage(output, sheet, options)
    if !CGImageDestinationFinalize(output) { print("не записался лист \(number)") }
}
print("Листов: \(number)")
