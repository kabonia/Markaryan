import SwiftUI

/// Лист Pro-экспорта IFC/STEP из «Поделиться» студии: цена → «Оплатить и собрать» → прогресс → «Поделиться файлом».
/// Оформление — только компоненты и токены дизайн-системы (panelCard, PrimaryButton, SecondaryActionLabel, Theme.*),
/// без цветов вручную: лист сам подходит к темам «День» и «Вечер».
/// Модель собирает сервер (FreeCAD); при неудаче кредиты возвращаются, списание не выше показанной цены.
struct CADExportSheet: View {
    let format: CADExport.Format
    let plans: [FloorPlan]
    let title: String

    @StateObject private var runner = CADJobRunner()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                CADSheetHeader(title: format == .ifc ? "Полная модель (IFC)" : "Для цеха и станков (STEP)")
                Text(format == .ifc
                     ? "Файл для проектировщика в ArchiCAD или Revit: стены, окна и двери, перекрытия, помещения с площадями, а ещё мебель и сантехника."
                     : "Точная 3D‑форма помещения для цеха и станков — например, чтобы заказать мебель по размеру.")
                    .font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Label("Делаете ремонт сами — этот файл не нужен: хватит бесплатных «Чертежей PDF».", systemImage: "info.circle")
                    .maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(Theme.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let quote = runner.quote {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 12) {
                            CADIconTile(icon: format == .ifc ? "building.2" : "cube")
                            Text(String(format: "Помещений: %lld · площадь %@".tr, quote.summary.rooms ?? 0, Units.area(quote.summary.area ?? 0)))
                                .maketFont(15, .semibold, relativeTo: .subheadline).foregroundStyle(Theme.ink).lineLimit(2)
                            Spacer(minLength: 0)
                        }
                        Rectangle().fill(Theme.stroke).frame(height: 0.75)
                        CADPriceRow(credits: quote.credits)
                    }
                    .padding(14)
                    .panelCard(20)
                }
                CADJobControls(runner: runner)
            }
            .padding(.horizontal, 18)
            .padding(.top, 22)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .background { MeshBackground() }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(StudioChromeMetrics.cardRadius)
        .task { await runner.prepare(payload: CADExport.planJSON(plans: plans, name: title), formats: [format.rawValue], title: title) }
        .onDisappear { runner.close() }
    }
}

// MARK: - Общие части листов Pro-экспорта (план и навес)

/// Заголовок листа с крестиком — как у листов студии.
struct CADSheetHeader: View {
    let title: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Text(LocalizedStringKey(title))
                .maketFont(20, .heavy, relativeTo: .title3).tracking(-0.4)
                .foregroundStyle(Theme.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            Button { Haptics.tap(); dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.inkSecondary)
                    .frame(width: 32, height: 32)
                    .background(Theme.panelRaised, in: MaketPlate())
                    .tapArea(6)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Закрыть"))
        }
    }
}

struct CADIconTile: View {
    let icon: String
    var body: some View {
        Image(systemName: icon).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.accent)
            .frame(width: 36, height: 36)
            .background(Theme.accentTint, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }
}

/// «Цена · 15 кредитов · ≈ 180 ₽» и ниже «На счёте · 40 кредитов» (меньше цены — красным, со словом «не хватает»).
struct CADPriceRow: View {
    let credits: Int
    @ObservedObject private var billing = BillingCenter.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Цена").maketFont(14, .medium, relativeTo: .subheadline).foregroundStyle(Theme.muted)
                Spacer(minLength: 8)
                Text(credits > 0 ? CreditsText.count(credits) + " · " + billing.money(credits) : "бесплатно".tr)
                    .maketFont(15, .bold, relativeTo: .subheadline).monospacedDigit().foregroundStyle(Theme.ink)
            }
            if credits > 0, let me = billing.me, me.enabled {
                balanceRow(me.credits)
            }
        }
    }

    /// Остаток на счёте до оплаты: о нехватке видно сразу, а не после «Оплатить и собрать».
    private func balanceRow(_ balance: Int) -> some View {
        let short = balance < credits
        return HStack {
            Text("На счёте").maketFont(14, .medium, relativeTo: .subheadline).foregroundStyle(Theme.muted)
            Spacer(minLength: 8)
            if short {
                Image(systemName: "exclamationmark.circle.fill").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.danger)
                    .accessibilityHidden(true)
            }
            Text(short ? CreditsText.count(balance) + " · " + "не хватает".tr : CreditsText.count(balance))
                .maketFont(15, .bold, relativeTo: .subheadline).monospacedDigit()
                .foregroundStyle(short ? Theme.danger : Theme.ink)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Прогресс, ошибка и главное действие задачи: «Оплатить и собрать» → «Проверить снова» (уже оплачено) → «Поделиться».
struct CADJobControls: View {
    @ObservedObject var runner: CADJobRunner

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let job = runner.job, !job.ready, !job.failed, runner.working {
                VStack(alignment: .leading, spacing: 8) {
                    ProgressView(value: job.progress ?? 0)
                    Text(statusText(job)).maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(Theme.muted)
                }
                .padding(14)
                .panelCard(20)
            }
            if let error = runner.error {
                Text(error).maketFont(13, .semibold, relativeTo: .footnote).foregroundStyle(Theme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
            action
            Text("Если собрать файл не получится, кредиты вернутся.")
                .maketFont(13, .medium, relativeTo: .footnote).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func statusText(_ job: CADExport.Job) -> String {
        if let position = job.queuePosition, position > 1 { return String(format: "В очереди: %lld".tr, position) }
        // Текст этапа — свой, на языке приложения (сообщения обработчика — только по-русски).
        return "Собираем модель".tr
    }

    @ViewBuilder private var action: some View {
        if !runner.files.isEmpty {
            ShareLink(items: runner.files) {
                SecondaryActionLabel(title: runner.files.count > 1 ? "Поделиться файлами" : "Поделиться файлом", icon: "square.and.arrow.up")
            }
            .buttonStyle(.pressScale)
        } else if runner.hasPaidJob {
            // Уже оплачено: только следим за задачей дальше, нового списания нет.
            PrimaryButton(title: "Проверить снова", icon: "arrow.clockwise") { runner.follow() }
                .disabled(runner.working)
        } else if let quote = runner.quote {
            PrimaryButton(title: quote.credits > 0 ? "Оплатить и собрать" : "Собрать файл", icon: runner.working ? "hourglass" : "shippingbox") {
                runner.start()
            }
            .disabled(runner.working)
        } else if runner.error == nil {
            ProgressView().tint(Theme.accent).frame(maxWidth: .infinity, minHeight: 54)
        } else {
            // Первая загрузка не удалась (нет связи): цену и оплаченную задачу можно запросить снова.
            PrimaryButton(title: "Повторить", icon: "arrow.clockwise") { Task { await runner.retry() } }
                .disabled(runner.loading)
        }
    }
}
