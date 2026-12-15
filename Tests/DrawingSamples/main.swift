import Foundation

// Образцы чертежей для проверки глазами: демо «Дом в соснах» (дом, 2 этажа) и демо‑квартира (1 этаж дома как квартира),
// весь комплект в PDF и DXF по стандартам РФ (СПДС), США (NCS), ISO и КНР. Запуск: Tests/DrawingSamples/run.sh <папка>.

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "drawing-samples", isDirectory: true)
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
let only = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : ""

// Надписи модели «Инженерных сетей» на языке листа — из каталога строк приложения, как в приложении.
if let data = try? Data(contentsOf: URL(fileURLWithPath: "Markaryan/Localizable.xcstrings")) {
    let catalog = DrawingCatalog.table(xcstrings: data)
    DrawingCatalog.shared.use { key, language in catalog[key]?[language] }
    print("Каталог строк: \(catalog.count) ключей")
}

var info = DTitleInfo()
info.object = DemoVilla.name
info.stage = "Р"
info.date = "12.26"

let house = DrawingProject(apartment: DemoVilla.apartment(), house: true, info: info)
var flatInfo = info
flatInfo.object = "Квартира (пример)"
let flat = DrawingProject(apartment: DemoVilla.apartment().onLevel(0), house: false, info: flatInfo)

// Одна комната — как у кнопки «Открыть чертежи» комнаты: кухня‑столовая примера.
let kitchenPlan = DemoVilla.apartment().rooms.first { $0.name.lowercased().contains("кухня") }!
var roomInfo = info
roomInfo.object = DemoVilla.name + ". " + kitchenPlan.name
let room = DrawingProject(room: kitchenPlan, proposal: kitchenPlan.proposals.last, info: roomInfo)

for (name, project) in [("house", house), ("apartment", flat), ("room", room)] {
    for kind in DrawingStandardKind.allCases {
        if !only.isEmpty && !only.contains(kind.rawValue) { continue }
        var std = DrawingStandard(kind)
        var p = project
        if kind != .spds {
            p.info.stage = kind == .us ? "CD" : kind == .gb ? "施工图" : "Construction"
            p.info.object = name == "house" ? (kind == .gb ? "松林别墅" : "House in the Pines") : name == "room" ? (kind == .gb ? "厨房" : "Kitchen (sample)") : (kind == .gb ? "住宅示例" : "Apartment (sample)")
        }
        if kind == .iso { std = DrawingStandard(.iso, language: .en) }
        let set = DrawingSet(std: std, project: p, audience: .full)
        let t0 = Date()
        let sheets = set.sheets()
        var w = DrawingPDFWriter(standard: std)
        w.title = p.info.object
        let pdf = w.data(sheets)
        try pdf.write(to: out.appendingPathComponent("\(name)-\(kind.rawValue).pdf"))
        let dxf = DrawingDXFWriter(standard: std).data(sheets)
        try dxf.write(to: out.appendingPathComponent("\(name)-\(kind.rawValue).dxf"))
        if kind == .spds && name != "room" { try DrawingIFCWriter(project: p).data().write(to: out.appendingPathComponent("\(name).ifc")) }
        print("\(name) \(kind.rawValue): \(sheets.count) листов, PDF \(pdf.count / 1024) КБ, DXF \(dxf.count / 1024) КБ, \(String(format: "%.1f", Date().timeIntervalSince(t0))) с")
        for s in sheets { print("   \(s.code)\t\(s.paper.name)\t\(s.views.first.map { "1:\(Int($0.scale))" } ?? "")\t\(s.title)") }
    }
}
