import SwiftUI

/// Лист Pro-экспорта IFC/STEP из «Поделиться» студии: цена → «Оплатить и собрать» → прогресс → «Поделиться файлом».
/// Модель собирает сервер (FreeCAD); при неудаче кредиты возвращаются, списание не выше показанной цены.
struct CADExportSheet: View {
    let format: CADExport.Format
    let plans: [FloorPlan]
    let title: String

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var billing = BillingCenter.shared
    @State private var plan: [String: Any] = [:]
    @State private var quote: CADExport.Quote?
    @State private var job: CADExport.Job?
    @State private var file: URL?
    @State private var error: String?
    @State private var working = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text(format == .ifc
                     ? "BIM‑модель для архитекторов и инженеров: стены, окна и двери, перекрытия, помещения с площадями, мебель и сантехника."
                     : "Точная 3D‑геометрия для производства и CAD‑программ.")
                    .font(.subheadline).foregroundStyle(Theme.muted)
                if let quote {
                    summary(quote)
                }
                if let job, !job.ready, !job.failed {
                    VStack(alignment: .leading, spacing: 6) {
                        ProgressView(value: job.progress ?? 0)
                        Text(job.queuePosition.map { $0 > 1 ? String(format: "В очереди: %lld".tr, $0) : (job.message ?? "") } ?? (job.message ?? ""))
                            .font(.footnote).foregroundStyle(Theme.muted)
                    }
                }
                if let error {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
                Spacer()
                action
            }
            .padding()
            .navigationTitle(format.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } } }
        }
        .presentationDetents([.medium])
        .task { await loadQuote() }
    }

    private func summary(_ quote: CADExport.Quote) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(String(format: "Помещений: %lld · площадь %@".tr, quote.summary.rooms, Units.area(quote.summary.area)))
                .font(.footnote).foregroundStyle(Theme.ink)
            HStack {
                Text("Цена").foregroundStyle(Theme.muted)
                Spacer()
                Text(quote.credits > 0 ? CreditsText.count(quote.credits) + " · " + billing.money(quote.credits) : "Бесплатно".tr)
                    .fontWeight(.semibold)
            }
            Text("Если собрать файл не получится, кредиты вернутся.").font(.caption).foregroundStyle(Theme.muted)
        }
    }

    @ViewBuilder private var action: some View {
        if let file {
            ShareLink(item: file) {
                Label("Поделиться файлом", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
        } else if let quote {
            Button {
                Task { await run(quote) }
            } label: {
                Text(quote.credits > 0 ? "Оплатить и собрать" : "Собрать файл").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(working)
        } else if error == nil {
            ProgressView().frame(maxWidth: .infinity)
        }
    }

    private func loadQuote() async {
        plan = CADExport.planJSON(plans: plans, name: title)
        do { quote = try await CADExport.quote(plan: plan, format: format) } catch { self.error = error.localizedDescription }
    }

    private func run(_ quote: CADExport.Quote) async {
        working = true
        error = nil
        defer { working = false }
        do {
            var current = try await CADExport.start(plan: plan, format: format, title: title, maxCredits: quote.credits)
            job = current
            Task { await billing.refresh() }
            while !current.ready && !current.failed {
                try await Task.sleep(for: .seconds(1.5))
                current = try await CADExport.status(current.id)
                job = current
            }
            if current.failed {
                error = current.message ?? "Не удалось собрать файл. Кредиты возвращены.".tr
                await billing.refresh()
                return
            }
            file = try await CADExport.download(current, format: format, name: title)
        } catch {
            self.error = error.localizedDescription
        }
    }
}
