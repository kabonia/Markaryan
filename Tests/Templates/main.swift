import Foundation

// Готовые комнаты: каждая строится, концепция читается, мебель в комнате, проверка расстановки чистая.
var failures = 0
func check(_ ok: Bool, _ message: String) {
    if !ok { failures += 1; print("FAIL:", message) }
}

for template in RoomTemplates.all {
    guard let plan = template.make(floorHex: "#9B7B5E", floorEnglish: "oak floor") else {
        check(false, "\(template.id): план не построился"); continue
    }
    guard let proposal = plan.proposals.first else { check(false, "\(template.id): нет концепции"); continue }
    check(proposal.furniture.count == template.items.count, "\(template.id): предметов \(proposal.furniture.count) из \(template.items.count)")
    check(proposal.walls.pattern == (template.wallPattern ?? ""), "\(template.id): отделка стен «\(proposal.walls.pattern)»")
    check(proposal.furniture.contains { $0.material != nil } == template.items.contains { $0.material != nil }, "\(template.id): материалы мебели не прочитались")
    let b = plan.bounds
    check(abs(b.maxX - b.minX - template.width) < 0.01 && abs(b.maxY - b.minY - template.depth) < 0.01,
          "\(template.id): размеры плана \(b.maxX - b.minX) × \(b.maxY - b.minY)")
    let issues = LayoutCheck.issues(plan: plan, furniture: proposal.furniture)
    for issue in issues {
        let names = issue.items.map { proposal.furniture[$0].name }.joined(separator: ", ")
        check(false, "\(template.id): \(issue.kind.rawValue) — \(issue.message) [\(names)]")
    }
}
print(failures == 0 ? "Room templates tests passed: \(RoomTemplates.all.count)" : "Room templates: \(failures) problems")
if failures > 0 { exit(1) }
