import SwiftUI

#if DEBUG
/// Проверка «frames:perf» на симуляторе CI: сколько идут чертежи (PDF, DXF), подготовка кадров рендера на iPhone
/// (эскиз из 3D, сжатие картинок запроса, проверка геометрии) и примерка отделки — и на сколько при этом замирает
/// главный поток. «Было» — та же работа синхронно на главном потоке (так собирались чертежи до сборки 277): экран
/// замирает на всё время. «Стало» — как в приложении сейчас: работа вне главного потока, замер — самая долгая пауза
/// главного потока за это время. Запросы к серверу ИИ здесь не идут (у CI нет сервера и ключей): их время — в отчёте
/// отдельно не меряется. Итог — perf-report.txt в Documents/demo-frames и файл done-perf.
struct CIPerfCheck: View {
    @State private var report = "Замеряем…"

    var body: some View {
        CICheck.ReportText(text: report)
            .task { report = await PerfProbe.run() }
    }
}

/// Самая долгая пауза главного потока, пока идёт работа: тикает каждые 5 мс и запоминает наибольший разрыв.
@MainActor final class MainThreadWatch {
    private(set) var maxGap: TimeInterval = 0
    private var ticking = false

    func start() {
        ticking = true
        maxGap = 0
        Task { @MainActor in
            var last = Date()
            while ticking {
                try? await Task.sleep(nanoseconds: 5_000_000)
                let now = Date()
                maxGap = max(maxGap, now.timeIntervalSince(last))
                last = now
            }
        }
    }

    func stop() { ticking = false }
}

@MainActor enum PerfProbe {
    private static var lines: [String] = []

    private static func ms(_ seconds: TimeInterval) -> String { String(format: "%.0f мс", seconds * 1000) }

    /// «Было»: синхронно на главном потоке — экран замирает на всё время работы.
    private static func before(_ name: String, _ work: () throws -> Void) {
        let start = Date()
        do { try work() } catch { lines.append("✗ \(name): \(error.localizedDescription)"); return }
        let spent = Date().timeIntervalSince(start)
        lines.append("\(name) — было: \(ms(spent)), главный поток замер на \(ms(spent))")
    }

    /// «Стало»: как в приложении — асинхронно; время работы и самая долгая пауза главного потока.
    private static func after(_ name: String, _ work: () async throws -> Void) async {
        let watch = MainThreadWatch()
        watch.start()
        let start = Date()
        do { try await work() } catch { watch.stop(); lines.append("✗ \(name): \(error.localizedDescription)"); return }
        let spent = Date().timeIntervalSince(start)
        // Дать сторожу ещё один тик, чтобы он заметил паузу в самом конце.
        try? await Task.sleep(nanoseconds: 20_000_000)
        watch.stop()
        lines.append("\(name) — стало: \(ms(spent)), самая долгая пауза главного потока \(ms(watch.maxGap))")
    }

    static func run() async -> String {
        lines = ["Замеры на симуляторе CI (без GPU, медленнее iPhone). Время — одна попытка.", ""]
        let apartment = DemoContent.apartment()
        let layout = ApartmentLayout(apartment)
        let rooms = apartment.rooms
        let project = "Проверка"

        // Чертежи и DXF: одна комната и вся квартира.
        if let plan = rooms.max(by: { $0.netFloorArea < $1.netFloorArea }) {
            let proposal = plan.proposals.last
            let room = RoomKind.detect(plan: plan, proposal: proposal)
            lines.append("Комната «\(plan.name)», квартира — \(rooms.count) комнат")
            before("Чертежи PDF комнаты") { _ = try DrawingsPDF.render(plan: plan, proposal: proposal, projectName: project) }
            await after("Чертежи PDF комнаты") { _ = try await DrawingsPDF.renderAsync(plan: plan, proposal: proposal, projectName: project) }
            before("DXF комнаты") { _ = try PlanDXF.file(plan: plan, proposal: proposal, room: room) }
            await after("DXF комнаты") { _ = try await PlanDXF.fileAsync(plan: plan, proposal: proposal, room: room) }
        }
        before("Чертежи PDF всех комнат по одной (выгрузка «Отправить»)") {
            for plan in rooms { _ = try DrawingsPDF.render(plan: plan, proposal: plan.proposals.last, projectName: project) }
        }
        await after("Чертежи PDF всех комнат по одной (выгрузка «Отправить»)") {
            for plan in rooms { _ = try await DrawingsPDF.renderAsync(plan: plan, proposal: plan.proposals.last, projectName: project) }
        }
        before("Чертёж PDF квартиры") { _ = try DrawingsPDF.render(apartment: layout, name: apartment.name, projectName: project) }
        await after("Чертёж PDF квартиры") { _ = try await DrawingsPDF.renderAsync(apartment: layout, name: apartment.name, projectName: project) }
        before("DXF квартиры") { _ = try PlanDXF.file(apartment: layout, name: apartment.name) }
        await after("DXF квартиры") { _ = try await PlanDXF.fileAsync(apartment: layout, name: apartment.name) }
        lines.append("")

        // Подготовка кадра рендера на iPhone (рендер комнаты, правка, дизайн, студия, отделка): до отправки на сервер
        // и после ответа. Сам ответ сервера здесь не меряется.
        var sketch: SketchPasses?
        if let plan = rooms.first {
            await after("Эскиз комнаты из 3D (2K, проходы для проверки)") {
                sketch = await LockedShots.roomAsync(plan: plan, proposal: plan.proposals.last)
            }
        }
        if let beauty = sketch?.beauty {
            await after("Сжатие картинок запроса рендера") {
                _ = await Task.detached(priority: .userInitiated) { ServerAIClient.recipeImages(beauty, low: false, references: [], products: []) }.value
            }
            await after("Проверка геометрии ответа (по картам рёбер)") {
                _ = await Task.detached(priority: .userInitiated) { GeometryCheck.score(reference: beauty, candidate: beauty) }.value
            }
        } else {
            lines.append("✗ Эскиз комнаты не снялся — подготовка кадра не мерилась")
        }
        lines.append("")

        // Примерка отделки — целиком на iPhone (нейросеть сегментации), без сервера.
        if let photo = DemoRenders.image("finish-demo-before") {
            var choice = FinishChoice()
            choice.wall = SIMD3<Float>(0.62, 0.55, 0.48)
            await after("Примерка отделки (стены, фото 1400 px)") {
                _ = try await FinishEngine.apply(photo, choice: choice) { _, _ in }
            }
        } else {
            lines.append("✗ Нет демо‑фото для примерки")
        }
        lines.append("")
        lines.append("Не мерилось (нужен сервер ИИ и кредиты): ответ сервера на рендер комнаты, правку, дизайн по фото, рендер студии, фото дома.")
        let text = lines.joined(separator: "\n")
        print(text)
        CICheck.finish("perf", report: text)
        return text
    }
}
#endif
