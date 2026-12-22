import Foundation

// MARK: - IFC4 (ISO 16739‑1:2018), STEP: проект → участок → здание → этажи; стены, перекрытия, двери, окна, помещения
// Только Foundation — проверяется тестами на Linux; в CI файл открывается ifcopenshell.
// Стены — куски `WallBody` (как на чертежах), выдавленные на высоту этажа, над и под проёмами — перемычки и
// подоконная часть; двери и окна — свои элементы в проёме; помещения — IfcSpace по контуру пола на высоту потолка.
// Перекрытия — по наружному контуру этажа толщиной `HouseStack.slab`. Единицы — мм.

struct DrawingIFCWriter {
    let project: DrawingProject

    private final class Out {
        var lines: [String] = []
        var n = 0
        @discardableResult func add(_ s: String) -> Int { n += 1; lines.append("#\(n)=\(s);"); return n }
    }

    /// GUID IFC: 128 бит UUID в 22 знаках base64 IFC.
    static func guid(_ u: UUID = UUID()) -> String {
        let chars = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz_$")
        let b = withUnsafeBytes(of: u.uuid) { Array($0) }
        var num: [UInt8] = b
        var out = [Character](repeating: "0", count: 22)
        // Первые 2 знака — 2 бита, далее по 6 бит: делим 128‑битное число на 64.
        for i in stride(from: 21, through: 0, by: -1) {
            var rem = 0
            for k in 0..<num.count {
                let v = rem * 256 + Int(num[k])
                num[k] = UInt8(v / 64)
                rem = v % 64
            }
            out[i] = chars[rem]
        }
        return String(out)
    }

    static func str(_ s: String) -> String {
        // IFC: не‑ASCII — \X2\XXXX\X0\.
        var r = "'"
        for u in s.unicodeScalars {
            if u == "'" { r += "''" } else if u == "\\" { r += "\\\\" } else if u.value < 32 || u.value == 127 { r += " " } else if u.value < 128 { r += String(u) } else {
                // Эмодзи и редкие знаки — парой UTF‑16, по четыре цифры.
                r += "\\X2\\" + String(u).utf16.map { String(format: "%04X", $0) }.joined() + "\\X0\\"
            }
        }
        return r + "'"
    }

    private static func f(_ v: Double) -> String {
        let r = (v * 1000).rounded() / 1000
        return r == r.rounded() ? String(format: "%.1f", r) : String(format: "%.3f", r)
    }

    func data() -> Data { Data(text().utf8) }

    func text() -> String {
        let o = Out()
        func pt2(_ x: Double, _ y: Double) -> Int { o.add("IFCCARTESIANPOINT((\(Self.f(x)),\(Self.f(y))))") }
        func pt3(_ x: Double, _ y: Double, _ z: Double) -> Int { o.add("IFCCARTESIANPOINT((\(Self.f(x)),\(Self.f(y)),\(Self.f(z))))") }
        let origin = pt3(0, 0, 0)
        let zDir = o.add("IFCDIRECTION((0.,0.,1.))"), xDir = o.add("IFCDIRECTION((1.,0.,0.))")
        let worldAxis = o.add("IFCAXIS2PLACEMENT3D(#\(origin),#\(zDir),#\(xDir))")
        let ctx = o.add("IFCGEOMETRICREPRESENTATIONCONTEXT($,'Model',3,1.E-05,#\(worldAxis),$)")
        let body = o.add("IFCGEOMETRICREPRESENTATIONSUBCONTEXT('Body','Model',*,*,*,*,#\(ctx),$,.MODEL_VIEW.,$)")
        let mm = o.add("IFCSIUNIT(*,.LENGTHUNIT.,.MILLI.,.METRE.)")
        let m2 = o.add("IFCSIUNIT(*,.AREAUNIT.,$,.SQUARE_METRE.)")
        let m3 = o.add("IFCSIUNIT(*,.VOLUMEUNIT.,$,.CUBIC_METRE.)")
        let rad = o.add("IFCSIUNIT(*,.PLANEANGLEUNIT.,$,.RADIAN.)")
        let units = o.add("IFCUNITASSIGNMENT((#\(mm),#\(m2),#\(m3),#\(rad)))")
        let proj = o.add("IFCPROJECT('\(Self.guid())',$,\(Self.str(project.info.object.isEmpty ? project.name : project.info.object)),$,$,$,$,(#\(ctx)),#\(units))")
        func placement(_ rel: Int?, z: Double) -> Int {
            let p = pt3(0, 0, z)
            let ax = o.add("IFCAXIS2PLACEMENT3D(#\(p),$,$)")
            return o.add("IFCLOCALPLACEMENT(\(rel.map { "#\($0)" } ?? "$"),#\(ax))")
        }
        let sitePl = placement(nil, z: 0)
        let site = o.add("IFCSITE('\(Self.guid())',$,'Site',$,$,#\(sitePl),$,$,.ELEMENT.,$,$,$,$,$)")
        let bldPl = placement(sitePl, z: 0)
        let building = o.add("IFCBUILDING('\(Self.guid())',$,\(Self.str(project.name)),$,$,#\(bldPl),$,$,.ELEMENT.,$,$,$)")
        o.add("IFCRELAGGREGATES('\(Self.guid())',$,$,$,#\(proj),(#\(site)))")
        o.add("IFCRELAGGREGATES('\(Self.guid())',$,$,$,#\(site),(#\(building)))")
        var storeys: [Int] = []
        let slab = HouseStack.slab * 1000
        /// Тело: контур (мм, y вверх) выдавлен от z0 на высоту h в координатах этажа.
        func extrusion(_ poly: [DPoint], z0: Double, h: Double) -> Int? {
            guard poly.count >= 3, h > 1 else { return nil }
            var pts = poly.map { pt2($0.x, $0.y) }
            pts.append(pts[0])
            let line = o.add("IFCPOLYLINE((\(pts.map { "#\($0)" }.joined(separator: ","))))")
            let prof = o.add("IFCARBITRARYCLOSEDPROFILEDEF(.AREA.,$,#\(line))")
            let p = pt3(0, 0, z0)
            let pos = o.add("IFCAXIS2PLACEMENT3D(#\(p),$,$)")
            let solid = o.add("IFCEXTRUDEDAREASOLID(#\(prof),#\(pos),#\(zDir),\(Self.f(h)))")
            let rep = o.add("IFCSHAPEREPRESENTATION(#\(body),'Body','SweptSolid',(#\(solid)))")
            return o.add("IFCPRODUCTDEFINITIONSHAPE($,$,(#\(rep)))")
        }
        func m(_ p: PlanPoint) -> DPoint { DPoint(p.x * 1000, -p.y * 1000) }
        for level in project.levels {
            let pl = placement(bldPl, z: level.elevation * 1000)
            let storey = o.add("IFCBUILDINGSTOREY('\(Self.guid())',$,\(Self.str(level.title.isEmpty ? "1" : level.title)),$,$,#\(pl),$,$,.ELEMENT.,\(Self.f(level.elevation * 1000)))")
            storeys.append(storey)
            var elements: [Int] = []
            var spaces: [Int] = []
            var filled: [DPoint] = []
            let height = level.height * 1000
            for wb in level.bodies {
                for piece in wb.pieces {
                    let poly = piece.polygon.map(m)
                    if let shape = extrusion(poly, z0: 0, h: height) {
                        let ep = placement(pl, z: 0)
                        elements.append(o.add("IFCWALL('\(Self.guid())',$,'Wall',$,$,#\(ep),#\(shape),$,\(piece.inner ? ".PARTITIONING." : ".STANDARD."))"))
                    }
                }
                for gap in wb.gaps {
                    let seg = gap.opening
                    let poly = gap.polygon.map(m)
                    let sill = seg.kind == .window ? (seg.elevation ?? 0.85) * 1000 : 0
                    let head = min(height, sill + seg.height * 1000)
                    // Подоконная часть и перемычка — та же стена.
                    for (z0, h) in [(0.0, sill), (head, height - head)] where h > 20 {
                        if let shape = extrusion(poly, z0: z0, h: h) {
                            let ep = placement(pl, z: 0)
                            elements.append(o.add("IFCWALL('\(Self.guid())',$,'Wall',$,$,#\(ep),#\(shape),$,.STANDARD.)"))
                        }
                    }
                    guard seg.kind == .door || seg.kind == .window else { continue }
                    // Дверь между комнатами есть у обеих — заполнение одно.
                    let center = (m(gap.innerStart) + m(gap.innerEnd)) * 0.5
                    if filled.contains(where: { $0.distance(center) < 600 }) { continue }
                    filled.append(center)
                    // Заполнение: коробка 60 мм посередине толщины стены.
                    let a = m(gap.innerStart), b = m(gap.innerEnd)
                    let out = DPoint(gap.outward.x, -gap.outward.y)
                    let mid = gap.thickness * 500
                    let leaf = [a + out * (mid - 30), b + out * (mid - 30), b + out * (mid + 30), a + out * (mid + 30)]
                    guard let shape = extrusion(leaf, z0: sill, h: head - sill) else { continue }
                    let ep = placement(pl, z: 0)
                    let w = Self.f(a.distance(b)), hh = Self.f(head - sill)
                    if seg.kind == .door {
                        elements.append(o.add("IFCDOOR('\(Self.guid())',$,'Door',$,$,#\(ep),#\(shape),$,\(hh),\(w),.DOOR.,.SINGLE_SWING_LEFT.,$)"))
                    } else {
                        elements.append(o.add("IFCWINDOW('\(Self.guid())',$,'Window',$,$,#\(ep),#\(shape),$,\(hh),\(w),.WINDOW.,.SINGLEPANEL.,$)"))
                    }
                }
            }
            // Перекрытие под этажом по наружному контуру кусков стен.
            var box = DRect.empty
            for wb in level.bodies { for piece in wb.pieces { for p in piece.polygon { box = box.union(m(p)) } } }
            if !box.isEmpty, let shape = extrusion(box.corners, z0: -slab, h: slab) {
                let ep = placement(pl, z: 0)
                elements.append(o.add("IFCSLAB('\(Self.guid())',$,'Slab',$,$,#\(ep),#\(shape),$,.FLOOR.)"))
            }
            for room in level.rooms {
                let poly = room.plan.outline.map(m)
                guard let shape = extrusion(DGeom.signedArea(poly) < 0 ? poly.reversed() : poly, z0: 0, h: room.plan.ceilingHeight * 1000) else { continue }
                let sp = placement(pl, z: 0)
                spaces.append(o.add("IFCSPACE('\(Self.guid())',$,\(Self.str(room.number)),$,$,#\(sp),#\(shape),\(Self.str(room.name)),.ELEMENT.,.INTERNAL.,$)"))
            }
            if !elements.isEmpty { o.add("IFCRELCONTAINEDINSPATIALSTRUCTURE('\(Self.guid())',$,$,$,(\(elements.map { "#\($0)" }.joined(separator: ","))),#\(storey))") }
            if !spaces.isEmpty { o.add("IFCRELAGGREGATES('\(Self.guid())',$,$,$,#\(storey),(\(spaces.map { "#\($0)" }.joined(separator: ","))))") }
        }
        if !storeys.isEmpty { o.add("IFCRELAGGREGATES('\(Self.guid())',$,$,$,#\(building),(\(storeys.map { "#\($0)" }.joined(separator: ","))))") }
        let name = Self.str(project.name)
        let header = """
        ISO-10303-21;
        HEADER;
        FILE_DESCRIPTION(('ViewDefinition [ReferenceView_V1.2]'),'2;1');
        FILE_NAME(\(name),'\(ISO8601DateFormatter().string(from: Date()))',(''),(''),'SmetaPro drawing engine','SmetaPro','');
        FILE_SCHEMA(('IFC4'));
        ENDSEC;
        DATA;
        """
        return header + "\n" + o.lines.joined(separator: "\n") + "\nENDSEC;\nEND-ISO-10303-21;\n"
    }
}
