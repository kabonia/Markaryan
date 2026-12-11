import SwiftUI

/// Лист Pro-экспорта IFC/STEP из «Поделиться» студии: цена → «Оплатить и собрать» → прогресс → «Поделиться файлом».
/// Оформление — как у листов студии (StudioRenderSheet): заголовок с крестиком, карточки softCard, кнопка с градиентом.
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
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                Text(format == .ifc
                     ? "BIM‑модель для архитекторов и инженеров: стены, окна и двери, перекрытия, помещения с площадями, мебель и сантехника."
                     : "Точная 3D‑геометрия для производства и CAD‑программ.")
                    .font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if let quote { summary(quote) }
                if let job, !job.ready, !job.failed { progress(job) }
                if let error {
                    Text(error).font(.system(size: 13, weight: .semibold)).foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                action
                Text("Если собрать файл не получится, кредиты вернутся.")
                    .font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 18)
            .padding(.top, 22)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(StudioChromeMetrics.cardRadius)
        .task { await loadQuote() }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            Text(LocalizedStringKey(format.title))
                .font(.system(size: 20, weight: .heavy)).tracking(-0.4)
                .foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            Button { Haptics.tap(); dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.inkSecondary)
                    .frame(width: 32, height: 32)
                    .background(Theme.panelRaised, in: Circle())
                    .tapArea(6)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Закрыть"))
        }
    }

    private func summary(_ quote: CADExport.Quote) -> some View {
        HStack(spacing: 12) {
            Image(systemName: format == .ifc ? "building.2" : "cube").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.accent)
                .frame(width: 36, height: 36)
                .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            Text(String(format: "Помещений: %lld · площадь %@".tr, quote.summary.rooms, Units.area(quote.summary.area)))
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(14)
        .softCard(radius: 20)
    }

    private func progress(_ job: CADExport.Job) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ProgressView(value: job.progress ?? 0).tint(Theme.accent)
            Text(statusText(job)).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.muted)
        }
        .padding(14)
        .softCard(radius: 20)
    }

    private func statusText(_ job: CADExport.Job) -> String {
        if let position = job.queuePosition, position > 1 { return String(format: "В очереди: %lld".tr, position) }
        // Текст этапа — свой, на языке приложения (сообщения обработчика — только по-русски).
        return "Собираем модель".tr
    }

    @ViewBuilder private var action: some View {
        if let file {
            ShareLink(item: file) { primaryLabel("Поделиться файлом".tr, icon: "square.and.arrow.up", detail: nil) }
                .buttonStyle(.pressScale)
        } else if let quote {
            Button { Haptics.tap(); Task { await run(quote) } } label: {
                primaryLabel(quote.credits > 0 ? "Оплатить и собрать".tr : "Собрать файл".tr, icon: working ? "hourglass" : "shippingbox",
                             detail: quote.credits > 0 ? CreditsText.count(quote.credits) + " · " + billing.money(quote.credits) : "бесплатно".tr)
            }
            .buttonStyle(.pressScale)
            .disabled(working)
        } else if error == nil {
            ProgressView().frame(maxWidth: .infinity, minHeight: 64)
        }
    }

    private func primaryLabel(_ title: String, icon: String, detail: String?) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 18, weight: .semibold))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 16, weight: .heavy))
                if let detail { Text(detail).font(.system(size: 12.5, weight: .bold)).monospacedDigit().opacity(0.9) }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(Theme.onAccent)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
        .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: Theme.accent.opacity(0.3), radius: 10, x: 0, y: 6)
        .opacity(working ? 0.6 : 1)
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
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
                error = "Не удалось собрать файл. Кредиты возвращены.".tr
                await billing.refresh()
                return
            }
            file = try await CADExport.download(current, format: format, name: title)
            Haptics.tap()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
