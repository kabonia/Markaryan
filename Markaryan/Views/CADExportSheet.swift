import SwiftUI

/// Лист Pro-экспорта IFC/STEP из «Поделиться» студии: цена → «Оплатить и собрать» → прогресс → «Поделиться файлом».
/// Оформление — только компоненты и токены дизайн-системы (panelCard, PrimaryButton, SecondaryActionLabel, Theme.*),
/// без цветов вручную: лист сам подходит к темам «День» и «Вечер».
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
    /// Слежение за задачей живёт, пока открыт лист; закрыли — останавливаем (сама задача на сервере идёт дальше,
    /// и при новом открытии того же плана лист покажет её, а не попросит платить ещё раз).
    @State private var runTask: Task<Void, Never>?
    @State private var planKey = ""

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
                    Text(error).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.danger)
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
        .onDisappear { runTask?.cancel() }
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
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: format == .ifc ? "building.2" : "cube").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.accent)
                    .frame(width: 36, height: 36)
                    .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                Text(String(format: "Помещений: %lld · площадь %@".tr, quote.summary.rooms, Units.area(quote.summary.area)))
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(2)
                Spacer(minLength: 0)
            }
            Rectangle().fill(Theme.stroke).frame(height: 0.75)
            HStack {
                Text("Цена").font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.muted)
                Spacer(minLength: 8)
                Text(quote.credits > 0 ? CreditsText.count(quote.credits) + " · " + billing.money(quote.credits) : "бесплатно".tr)
                    .font(.system(size: 15, weight: .bold)).monospacedDigit().foregroundStyle(Theme.ink)
            }
        }
        .padding(14)
        .panelCard(20)
    }

    private func progress(_ job: CADExport.Job) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ProgressView(value: job.progress ?? 0).tint(Theme.accent)
            Text(statusText(job)).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.muted)
        }
        .padding(14)
        .panelCard(20)
    }

    private func statusText(_ job: CADExport.Job) -> String {
        if let position = job.queuePosition, position > 1 { return String(format: "В очереди: %lld".tr, position) }
        // Текст этапа — свой, на языке приложения (сообщения обработчика — только по-русски).
        return "Собираем модель".tr
    }

    @ViewBuilder private var action: some View {
        if let file {
            ShareLink(item: file) { SecondaryActionLabel(title: "Поделиться файлом", icon: "square.and.arrow.up") }
                .buttonStyle(.pressScale)
        } else if let job, !job.failed {
            // Уже оплачено: только следим за задачей дальше, нового списания нет.
            PrimaryButton(title: "Проверить снова", icon: "arrow.clockwise") { follow(job) }
                .disabled(working)
        } else if let quote {
            PrimaryButton(title: quote.credits > 0 ? "Оплатить и собрать" : "Собрать файл", icon: working ? "hourglass" : "shippingbox") {
                runTask?.cancel()
                runTask = Task { await run(quote) }
            }
            .disabled(working)
        } else if error == nil {
            ProgressView().tint(Theme.accent).frame(maxWidth: .infinity, minHeight: 54)
        }
    }

    private func loadQuote() async {
        plan = CADExport.planJSON(plans: plans, name: title)
        planKey = CADExport.planKey(plan, format: format)
        // Этот план уже оплачен и собирается (или собран) — показываем его задачу.
        if let id = CADExport.rememberedJob(planKey), let saved = try? await CADExport.status(id) {
            if saved.failed { CADExport.remember(nil, for: planKey) } else { job = saved; follow(saved) }
        }
        do { quote = try await CADExport.quote(plan: plan, format: format) } catch { if job == nil { self.error = error.localizedDescription } }
    }

    private func run(_ quote: CADExport.Quote) async {
        working = true
        error = nil
        let started: CADExport.Job
        do {
            started = try await CADExport.start(plan: plan, format: format, title: title, maxCredits: quote.credits)
        } catch {
            working = false
            self.error = error.localizedDescription
            // Цена могла измениться (сервер не берёт больше показанной) — показываем свежую.
            if let fresh = try? await CADExport.quote(plan: plan, format: format) { self.quote = fresh }
            return
        }
        job = started
        CADExport.remember(started.id, for: planKey)
        Task { await billing.refresh() }
        await watch(started)
    }

    private func follow(_ job: CADExport.Job) {
        runTask?.cancel()
        runTask = Task { await watch(job) }
    }

    /// Ждём готовности (не дольше 15 минут на одно открытие листа) и скачиваем файл. Ошибка сети не теряет задачу:
    /// остаётся кнопка «Проверить снова».
    private func watch(_ start: CADExport.Job) async {
        working = true
        error = nil
        defer { working = false }
        var current = start
        let deadline = Date().addingTimeInterval(15 * 60)
        do {
            while !current.ready && !current.failed {
                guard Date() < deadline else { error = "Файл ещё собирается — загляните чуть позже.".tr; return }
                try await Task.sleep(for: .seconds(1.5))
                current = try await CADExport.status(current.id)
                job = current
            }
            if current.failed {
                CADExport.remember(nil, for: planKey)
                error = "Не удалось собрать файл. Кредиты возвращены.".tr
                await billing.refresh()
                return
            }
            file = try await CADExport.download(current, format: format, name: title)
            Haptics.tap()
        } catch is CancellationError {
            return
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
}
