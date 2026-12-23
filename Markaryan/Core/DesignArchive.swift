import Foundation

// MARK: - Оплаченный дизайн в «Оплаченных»: удалили комнату или вариант — расстановка, отделка и материалы остаются
//
// Один вариант — один элемент архива: `design.json` (комната с этим вариантом) и обложка. Вид элемента — тот же, что у
// «Дизайна комнаты» в истории кредитов: строка истории находит его сама, а прежняя версия приложения показывает обложку.
// Только Foundation (Tests/Room). Что и когда кладём и «Вернуть комнату» — RoomDesigns+App.swift.

enum DesignArchive {
    static let kind = "json"
    private static let file = "design.json"
    private static let mark = "design:"
    static func ref(_ design: UUID) -> String { mark + design.uuidString }

    /// «Гостиная · Скандинавский».
    static func title(_ plan: FloorPlan, _ design: DesignProposal) -> String {
        [plan.name, design.style.isEmpty ? design.title : design.style].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Положить вариант в архив; `cover` — его картинка, копируется. Простой вариант бесплатный — его не храним (nil).
    @discardableResult
    static func keep(_ design: DesignProposal, of plan: FloorPlan, cover: URL?, projectName: String?) -> PaidArchiveItem? {
        guard design.isPaid else { return nil }
        var room = plan
        room.proposals = [design]
        // Файлы 3D‑скана удаляются вместе с комнатой, размеры и детали остаются.
        (room.modelFilename, room.scan3D) = (nil, nil)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("design-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let json = folder.appendingPathComponent(file)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try JSONEncoder().encode(room).write(to: json, options: .atomic)
        } catch { return nil }
        return PaidArchive.keep(kind: kind, title: title(plan, design), ref: ref(design.id), files: [json] + (cover.map { [$0] } ?? []),
                                projectName: projectName, createdAt: design.createdAt)
    }

    static func isDesign(_ item: PaidArchiveItem) -> Bool { item.ref?.hasPrefix(mark) == true }

    /// Комната с этим вариантом; nil — в архиве не дизайн или файл не прочитался. Положили дважды — берём последний.
    static func room(_ item: PaidArchiveItem) -> FloorPlan? {
        guard isDesign(item), let url = PaidArchive.files(item).last(where: { $0.pathExtension == "json" }), let data = try? Data(contentsOf: url),
              let plan = try? JSONDecoder().decode(FloorPlan.self, from: data), !plan.proposals.isEmpty else { return nil }
        return plan
    }
}
