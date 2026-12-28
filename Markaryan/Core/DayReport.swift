import Foundation

// MARK: - Отчёт за день собирается сам
// Ничего не выдумываем: сделанное — из отчётов мастеров за этот день и работ графика, которые сегодня шли; фото — снятые сегодня;
// траты — записанные сегодня; завтра — по графику и срокам задач. Не из чего собрать — отчёта нет. Человек читает, правит и
// отправляет; отправленный ложится в «Отчёты». Проверка — Tests/Reminders.

struct DayReport: Equatable {
    var report: DailyReport
    /// Записано трат за день, ₽; возвраты — с минусом.
    var spent: Double

    /// Час, когда вечером приходит «Отчёт за день готов».
    static let hour = 20

    /// nil — за день ничего не записано. Свой отчёт за этот день уже есть — тоже nil: второго не нужно.
    static func make(_ workspace: ProjectWorkspace, day: Date, author: String, calendar: Calendar = .current) -> DayReport? {
        let book = workspace.works ?? ObjectWorks()
        func same(_ date: Date?) -> Bool { date.map { calendar.isDate($0, inSameDayAs: day) } ?? false }
        let written = book.reports.filter { same($0.date) }
        guard !written.contains(where: \.isOwn) else { return nil }

        var report = DailyReport(date: calendar.startOfDay(for: day), author: author)
        (report.from, report.to) = ("", "")
        report.accepted = true
        // Собирается заново при каждой перерисовке: номера — от объекта и дня, а не случайные.
        let mark = workspace.id.uuidString + "-\(Int(report.date.timeIntervalSince1970))"
        report.id = CrewLink.stableID("day", mark)
        for other in written { report.lines += other.lines.filter { !$0.title.isEmpty && !$0.isLostPhotos }.map { DailyReport.Line(title: $0.title, note: $0.note, share: $0.share) } }
        let told = report.lines.map { $0.title.lowercased() }
        for work in book.schedule where work.kind == .work && work.status != .waiting && work.covers(day, calendar: calendar) {
            // Закончена раньше — сегодня её уже не делали.
            if work.status == .done, !same(work.end) { continue }
            guard !told.contains(where: { $0.contains(work.title.lowercased()) }) else { continue }
            let share = work.status == .done ? 1 : work.progress > 0 ? min(work.progress, 1) : nil
            report.lines.append(DailyReport.Line(title: work.titleWithPlace, share: share))
        }
        // Картинки ИИ и планы сюда не входят: только снятое в этот день.
        let taken = workspace.projectPhotos.filter { same($0.date) }.sorted { $0.date < $1.date }.map(\.id)
        var seen = Set<UUID>()
        report.photos = (written.flatMap(\.photos) + taken).filter { seen.insert($0).inserted }
        report.needs = written.map(\.needs).filter { !$0.isEmpty }.joined(separator: "\n")

        let spent = (workspace.money?.spends ?? []).filter { same($0.date) }.reduce(0) { $0 + $1.amount }
        for index in report.lines.indices { report.lines[index].id = CrewLink.stableID("day", mark, "\(index)") }
        guard !report.lines.isEmpty || !report.photos.isEmpty || abs(spent) >= 1 else { return nil }

        if let next = calendar.date(byAdding: .day, value: 1, to: day) {
            var plan = written.map(\.tomorrow).filter { !$0.isEmpty }
            plan += book.schedule.filter { $0.status != .done && $0.covers(next, calendar: calendar) }.map(\.titleWithPlace)
            plan += workspace.tasks.filter { task in task.status != .done && task.dueDate.map { calendar.isDate($0, inSameDayAs: next) } ?? false }.map(\.title)
            var once = Set<String>()
            report.tomorrow = plan.filter { once.insert($0.lowercased()).inserted }.prefix(4).joined(separator: ", ")
        }
        return DayReport(report: report, spent: spent)
    }

    /// Одной строкой: «Пол в гостиной, 60 %», а слов нет — сколько фото.
    var headline: String {
        guard let line = report.lines.first else { return report.photos.isEmpty ? "" : String(format: "фото: %lld".tr, report.photos.count) }
        let share = line.share.map { $0 >= 1 ? "" : ", \(Int(($0 * 100).rounded())) %" } ?? ""
        return line.title + share
    }

    /// Вечером в 20:00 — если за день есть что рассказать. Без звука.
    static func evening(_ objects: [ReminderObject], now: Date, calendar: Calendar = .current, money: (Double) -> String = { "\(Int($0))" }) -> [Reminder] {
        guard let date = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: now), date > now else { return [] }
        return objects.filter { !$0.isSilent && !$0.isLoose }.compactMap { object in
            guard let day = make(object.workspace, day: now, author: "", calendar: calendar) else { return nil }
            var parts = [day.headline]
            if !day.report.lines.isEmpty, !day.report.photos.isEmpty { parts.append(String(format: "фото: %lld".tr, day.report.photos.count)) }
            if day.spent >= 1 { parts.append(String(format: "потратили %@".tr, money(day.spent))) }
            return Reminder(id: prefix + object.workspace.id.uuidString, kind: .dayReport, date: date, title: "Отчёт за день готов".tr, body: parts.filter { !$0.isEmpty }.joined(separator: " · "),
                            link: ResultAddress(.screen, id: "reports", object: object.workspace.id))
        }
    }
    static let prefix = "evening-"
}
