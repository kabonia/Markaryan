import SwiftUI
import Vision

// MARK: - Сверка с накладной: сняли бумагу — видно, сколько не довезли и сколько это денег
// Бумагу читает сам iPhone: без сети и бесплатно. Числа из неё (Core/Waybill.swift) можно поправить; не прочиталось — вписать.

enum WaybillReader {
    /// nil — количества в накладной не нашли.
    static func read(_ image: UIImage, wants: Set<Waybill.Unit>) async -> Waybill? {
        let box = HouseBuildBox(value: image)
        return await Task.detached(priority: .userInitiated) { Waybill.read(Waybill.rows(labels(box.value)), wants: wants) }.value
    }

    private static func labels(_ image: UIImage) -> [Waybill.Label] {
        guard let picture = image.cgImage else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["ru-RU", "en-US"]
        request.usesLanguageCorrection = false
        let handler = VNImageRequestHandler(cgImage: picture, orientation: CGImagePropertyOrientation(image.imageOrientation), options: [:])
        guard (try? handler.perform([request])) != nil else { return [] }
        return (request.results ?? []).compactMap { item in
            guard let best = item.topCandidates(1).first, best.confidence > 0.3 else { return nil }
            let box = item.boundingBox
            return Waybill.Label(text: best.string, x: box.minX, y: 1 - box.midY, height: box.height)
        }
    }
}

/// «Снять накладную»: камера, галерея или файл, дальше — чтение на телефоне.
struct WaybillButton: View {
    let wants: Set<Waybill.Unit>
    let done: (Waybill) -> Void
    @State private var source: PhotoSource?
    @State private var reading = false
    @State private var missed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Menu { PhotoSourceItems(source: $source, files: true) } label: {
                SecondaryActionLabel(title: reading ? "Читаем…" : "Снять накладную", icon: "doc.text.viewfinder")
            }
            .disabled(reading)
            if missed {
                Text("Количество не прочиталось. Снимите ровнее и при свете — или впишите сами.").font(.subheadline).foregroundStyle(Theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .photoSource($source) { picked in if let image = picked.first?.image { read(image) } }
    }

    private func read(_ image: UIImage) {
        reading = true
        missed = false
        Task {
            let bill = await WaybillReader.read(image, wants: wants)
            reading = false
            guard let bill else { missed = true; Haptics.warning(); return }
            Haptics.success()
            done(bill)
        }
    }
}

/// Что по бумаге: кубы, цена куба и строка, откуда взяли.
struct PileBill: Equatable {
    var isOn = false
    var ordered = 10.0
    /// За кубометр — в каких бы единицах цену ни показывали.
    var price: Double?
    var line = ""
    /// Сама накладная; число поправили руками — nil.
    var paper: Waybill?

    mutating func take(_ bill: Waybill, density: Double) {
        guard let cubes = bill.cubes(density: density) else { return }
        ordered = (cubes * 10).rounded() / 10
        // Цены в бумаге нет — вписанная остаётся.
        if let cube = bill.cubePrice(density: density) { price = cube.rounded() }
        line = bill.line
        paper = bill
    }

    /// Сменили материал: в тех же тоннах другие кубы. Вписанную руками цену не трогаем.
    mutating func retake(_ old: PileMaterial, _ new: PileMaterial) {
        guard let paper else { return }
        let own = price == paper.cubePrice(density: old.density).map { $0.rounded() } ? nil : price
        take(paper, density: new.density)
        if let own { price = own }
    }

    func shortage(counted: Double, tolerance: Double) -> PileShortage? {
        isOn ? PileShortage(ordered: ordered, counted: counted, tolerance: tolerance, cubePrice: price) : nil
    }

    /// Письмо продавцу: сколько по бумаге, сколько приехало, чего ждём.
    func letter(_ gap: PileShortage, material: PileMaterial, counted: Double, byCamera: Bool, inTruck: Bool = false) -> String {
        let how = byCamera ? "Объём измерен камерой iPhone после выгрузки."
            : inTruck ? "Объём посчитан по размерам кузова до выгрузки." : "Объём посчитан по размерам кучи после выгрузки."
        var lines = ["Здравствуйте! Сверяю поставку с накладной.".tr,
                     String(format: "%1$@: по накладной %2$@, привезли ≈ %3$@.".tr, material.title.tr, Units.volume(ordered), Units.volume(counted)),
                     how.tr]
        if let money = gap.money {
            lines.append(String(format: "Не хватает ≈ %1$@ — это %2$@.".tr, Units.volume(gap.cubes), CalculationEngine.money(money)))
        } else {
            lines.append(String(format: "Не хватает ≈ %@.".tr, Units.volume(gap.cubes)))
        }
        lines.append("Прошу довезти недостающее или вернуть разницу.".tr)
        return lines.joined(separator: "\n")
    }
}

/// Карточка сверки — одна для счёта по размерам, камерой и по 3D‑модели.
struct PileBillCard: View {
    @Binding var bill: PileBill
    let counted: Double
    let tolerance: Double
    let material: PileMaterial
    @FocusState private var pricing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Toggle(isOn: $bill.isOn.animation(.snappy)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Сверить с накладной").font(.headline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text("привезли столько, сколько оплатили?").font(.subheadline).foregroundStyle(Theme.muted)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            if bill.isOn {
                VStack(alignment: .leading, spacing: 12) {
                    WaybillButton(wants: [.cubic, .ton]) { found in withAnimation(.snappy) { bill.take(found, density: material.density) } }
                    if !bill.line.isEmpty {
                        Text(verbatim: "«" + bill.line + "»").font(.subheadline).foregroundStyle(Theme.muted).lineLimit(2)
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 6)
                MaketRulerPicker(title: "В накладной", value: Binding(get: { bill.ordered }, set: { bill.ordered = $0; bill.paper = nil }), scale: RulerScale(low: 0.5, high: max(100, bill.ordered), step: 0.1), text: { Units.volume($0) })
                cost.padding(.horizontal, 16)
                verdict.padding(.horizontal, 16).padding(.bottom, 16).padding(.top, 12)
            }
        }
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    /// Цену спрашиваем за ту же меру, что стоит у объёмов рядом.
    private var price: Binding<Double?> {
        let cube = Units.imperial ? 1.30795 : 1
        return Binding(get: { bill.price.map { ($0 / cube * 100).rounded() / 100 } }, set: { bill.price = $0.map { $0 * cube } })
    }

    private var cost: some View {
        HStack(spacing: 10) {
            Text(verbatim: "Цена за".tr + " " + (Units.imperial ? "yd³" : "м³".tr)).font(.subheadline).foregroundStyle(Theme.muted)
            Spacer(minLength: 8)
            TextField("Цена", value: price, format: .number).keyboardType(.numberPad).multilineTextAlignment(.trailing).focused($pricing)
                .font(.headline.weight(.semibold)).padding(.horizontal, 12).frame(maxWidth: 120, minHeight: 44).fieldSurface(12)
            Text(CalculationEngine.currencySymbol).font(.subheadline).foregroundStyle(Theme.muted)
        }
        .toolbar { ToolbarItemGroup(placement: .keyboard) { if pricing { Spacer(); Button("Готово") { pricing = false } } } }
    }

    private var verdict: some View {
        let result = PileDelivery(ordered: bill.ordered, counted: counted, tolerance: tolerance)
        let title: String, text: String, good: Bool
        switch result {
        case .matches: (title, text, good) = ("Сходится".tr, "Разница меньше точности замера.".tr, true)
        case .extra(let more): (title, text, good) = (String(format: "Больше на %@".tr, Units.volume(more)), "Проверьте размеры и форму кучи.".tr, true)
        case .short(let gap):
            let money = bill.shortage(counted: counted, tolerance: tolerance)?.money
            title = String(format: "Не хватает %@".tr, Units.volume(gap)) + (money.map { " · " + CalculationEngine.money($0) } ?? "")
            text = "Попросите водителя замерить кузов при вас или пересчитать цену.".tr
            good = false
        }
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: good ? "checkmark" : "exclamationmark").font(.subheadline.weight(.semibold))
                .foregroundStyle(good ? Theme.onAccent : Theme.danger)
                .frame(width: 32, height: 32).background(good ? Theme.fill : Theme.dangerTint, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title.held).font(.headline.weight(.semibold)).foregroundStyle(good ? Theme.ink : Theme.danger)
                Text(verbatim: text).font(.subheadline).foregroundStyle(Theme.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}
