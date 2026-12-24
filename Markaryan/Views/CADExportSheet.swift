import SwiftUI

/// Файл для программ, который собирает сервер (полная IFC, STEP): страница внутри «Отправить». Цена → «Собрать файл» → ход →
/// «Отправить файл». Уже оплаченный открывается как есть (`record`) — без цены, без сверки с планом и без сети.
/// При неудаче кредиты возвращаются, списание не выше показанной цены.
struct CADExportSheet: View {
    let file: ProgramFile
    let plans: [FloorPlan]
    let title: String
    let scope: CADScope
    let object: UUID?
    var record: CADJobRecord? = nil

    @StateObject private var runner = CADJobRunner()
    @State private var opened = false
    /// План, каким он был при открытии страницы, и его ключ.
    @State private var key = ""

    private var step: Bool { file == .step }
    private var formats: [String] { [file.server ?? "ifc"] }

    private var words: String {
        step ? "Точная 3D‑форма помещения для цеха и станков — например, чтобы заказать мебель по размеру."
            : "Файл для проектировщика в ArchiCAD или Revit: стены, окна и двери, перекрытия, помещения с площадями, а ещё мебель и сантехника."
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text((step ? "Для цеха и станков (STEP)" : "Полная модель (IFC)").tr).screenTitleStyle()
                    .fixedSize(horizontal: false, vertical: true)
                Text(words.tr).font(.body).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
                if let quote = runner.quote, !runner.hasPaidJob { summary(quote) }
                if changed { MaketDisabledReason("План с тех пор меняли — это прежний вариант") }
                CADJobControls(runner: runner)
                if changed {
                    MaketButton(title: "Собрать по новому плану", icon: "arrow.clockwise", primary: false, fill: true) { Task { await fresh() } }
                }
            }
            .padding(20)
            .readableWidth()
        }
        .scrollIndicators(.hidden)
        .screenBackground()
        .navigationTitle(Text("Файл для программ"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .task {
            guard !opened else { return }
            opened = true
            let payload = CADExport.planJSON(plans: plans, name: title)
            key = CADExport.payloadKey(payload, formats: formats)
            if let record { runner.open(record, payload: payload) } else { await fresh() }
        }
        .onDisappear { runner.close() }
    }

    private func summary(_ quote: CADExport.Quote) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(String(format: "Помещений: %lld · площадь %@".tr, quote.summary.rooms ?? 0, Units.area(quote.summary.area ?? 0)))
                .font(.headline).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            MWDivider()
            CADPriceRow(credits: quote.credits)
        }
        .padding(16)
        .softCard()
    }

    /// Открыт файл прежнего плана, и собрать новый пока не просили.
    private var changed: Bool {
        guard let record, runner.job?.id == record.id, !runner.files.isEmpty else { return false }
        return record.key != key
    }

    private func fresh() async {
        await runner.prepare(payload: CADExport.planJSON(plans: plans, name: title), formats: formats, title: title, scope: scope, object: object)
    }
}

// MARK: - Общие части (план и раскрой навеса)

/// «Цена · 15 кредитов · ≈ 180 ₽» и ниже «На счёте · 40 кредитов» (меньше цены — красным, со словом «не хватает»).
struct CADPriceRow: View {
    let credits: Int
    @ObservedObject private var billing = BillingCenter.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Цена").font(.subheadline).foregroundStyle(Theme.muted)
                Spacer(minLength: 8)
                Text(credits > 0 ? CreditsText.count(credits) + " · " + billing.money(credits) : "бесплатно".tr)
                    .font(.headline).monospacedDigit().foregroundStyle(Theme.ink)
            }
            if credits > 0, let me = billing.me, me.enabled { balanceRow(me.credits) }
        }
    }

    /// Остаток до оплаты: о нехватке видно сразу.
    private func balanceRow(_ balance: Int) -> some View {
        let short = balance < credits
        return HStack {
            Text("На счёте").font(.subheadline).foregroundStyle(Theme.muted)
            Spacer(minLength: 8)
            if short { Image(systemName: "exclamationmark.circle.fill").font(.footnote.weight(.semibold)).foregroundStyle(Theme.danger).accessibilityHidden(true) }
            Text(short ? CreditsText.count(balance) + " · " + "не хватает".tr : CreditsText.count(balance))
                .font(.headline).monospacedDigit()
                .foregroundStyle(short ? Theme.danger : Theme.ink)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Ход, ошибка и главное действие: «Собрать файл · 15 кредитов» → «Проверить снова» (уже оплачено) → «Отправить файл».
struct CADJobControls: View {
    @ObservedObject var runner: CADJobRunner
    @ObservedObject private var billing = BillingCenter.shared
    @State private var topUp = false

    /// Кредитов меньше, чем нужно: кнопка оплаты не сработает — вместо неё «Пополнить».
    private var short: Bool {
        guard let quote = runner.quote, quote.credits > 0, let me = billing.me, me.enabled else { return false }
        return me.credits < quote.credits
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let job = runner.job, !job.ready, !job.failed, runner.working { building(job) }
            if let error = runner.error {
                Text(error).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
            action
            if runner.files.isEmpty {
                Text("Если собрать файл не получится, кредиты вернутся.").captionStyle().fixedSize(horizontal: false, vertical: true)
            }
        }
        .sheet(isPresented: $topUp) { PlaceWindow(.credits) }
    }

    private func building(_ job: CADExport.Job) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(statusText(job)).font(.headline).foregroundStyle(Theme.ink)
            MaketRuler(progress: job.progress ?? 0)
            Text("Можно закрыть — файл будет ждать здесь").captionStyle().fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .softCard()
    }

    private func statusText(_ job: CADExport.Job) -> String {
        if let position = job.queuePosition, position > 1 { return String(format: "В очереди: %lld".tr, position) }
        // Текст этапа — свой, на языке приложения (сообщения обработчика — только по-русски).
        return "Собираем модель".tr
    }

    @ViewBuilder private var action: some View {
        if !runner.files.isEmpty {
            ShareLink(items: runner.files) {
                MaketButtonFace(title: runner.files.count > 1 ? "Отправить файлы" : "Отправить файл", icon: "square.and.arrow.up")
            }
            .buttonStyle(.pressScale)
        } else if runner.hasPaidJob {
            // Уже оплачено: только следим за задачей дальше, нового списания нет. Пока следим — ход виден выше.
            if !runner.working { PrimaryButton(title: "Проверить снова", icon: "arrow.clockwise") { runner.follow() } }
        } else if let quote = runner.quote {
            if short {
                PrimaryButton(title: "Пополнить кредиты", icon: "plus") { topUp = true }
            } else {
                PrimaryButton(title: "Собрать файл".tr + " · " + MaketPriceTag.words(quote.credits), icon: runner.working ? "hourglass" : "shippingbox") { runner.start() }
                    .disabled(runner.working)
            }
        } else if runner.error == nil {
            ProgressView().tint(Theme.accent).frame(maxWidth: .infinity, minHeight: 60).accessibilityLabel(Text("Узнаём цену…"))
        } else {
            // Первая загрузка не удалась (нет связи): цену и оплаченную задачу можно запросить снова.
            PrimaryButton(title: "Повторить", icon: "arrow.clockwise") { Task { await runner.retry() } }
                .disabled(runner.loading)
        }
    }
}
