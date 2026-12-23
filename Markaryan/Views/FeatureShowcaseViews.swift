import SwiftUI
import UIKit

// MARK: - Цена функции по id её ролика: «Помощь» и «Добавить комнату»
// Имена, места и цены «Всех функций» и «Поиска» — Core/AppCatalog.

/// Сколько стоит функция — для метки в каталоге.
enum CatalogPrice: Hashable {
    /// Ничего не тратит: считается на iPhone или по ценам города.
    case free
    /// Платная задача сервера (`BillingCenter.credits(for:)`); несколько — сумма (проверка сметы: разбор фото и цены).
    case kinds([String])
    /// Кадры рендера (`GeometryLockedRender`): 1 — визуализация, 6 — одна точка 360°.
    case frames(Int)
    /// Цена зависит от задачи — её покажет кнопка внутри функции; в каталоге метки нет.
    case unknown
}

/// Готовая метка цены: текст на чипе, текст для VoiceOver и вид чипа.
struct CatalogPriceLabel: Equatable {
    enum Style: Equatable { case free, credits, pack }
    let text: String
    let spoken: String
    let style: Style
}

enum FeatureCatalog {
    /// Цена функции витрины по её id. Платное — тот же вид задачи, что и у кнопки внутри функции (`PaidNote`).
    static func price(of id: String) -> CatalogPrice {
        switch id {
        case "scan", "ar", "photoScan", "parcel", "apartment", "houseRooms", "studio", "reel", "finish",
             "houseEstimate", "fullEstimate", "metal", "calculators", "roomMaterials", "purchase",
             "project", "lidarAcceptance", "siri", "engineering":
            return .free
        case "photoRoom", "materials", "count", "receipt", "acceptance": return .kinds(["vision"])
        case "house": return .kinds(["houseScan"])
        case "design", "facade": return .kinds(["imageEdit"])
        case "roomDesign": return .kinds(["json"])
        case "docs": return .kinds(["smeta"])
        case "market": return .kinds(["priceEstimate25"])
        case "quoteCheck": return .kinds(["vision", "priceEstimate25"])
        case "live360": return .frames(6)
        // «walk» — по числу кадров своей прогулки, «helper» — бесплатные вопросы в день: цену покажет сама функция.
        default: return .unknown
        }
    }

    /// Метка цены: «4 кр.», «≈ 4 кр.», «от 12 кр.», «Из пакета» или «бесплатно»; nil — цена ещё не пришла с сервера
    /// или зависит от задачи (тогда метки нет). Оплата выключена — всё «бесплатно», как в «Тарифах».
    @MainActor static func label(_ price: CatalogPrice, billing: BillingCenter) -> CatalogPriceLabel? {
        switch price {
        case .unknown:
            return nil
        case .free:
            return freeLabel
        case .frames(let frames):
            let top = GeometryLockedRender.credits(frames: frames) ?? (frames == 1 ? billing.credits(for: "imageEdit") : nil)
            switch StudioRenderPricing.price(frames: frames, credits: top) {
            case .loading: return nil
            case .free: return freeLabel
            case .pack: return packLabel
            case .credits(let credits):
                let approx = GeometryLockedRender.approxCredits(frames: frames)
                return creditsLabel(approx ?? credits, approx: approx != nil, from: frames > 1)
            }
        case .kinds(let kinds):
            if kinds.contains(where: { !AIFeatures.shared.isEnabled($0 == "priceEstimate25" ? "priceEstimate" : $0) }) {
                let off = "временно не работает".tr
                return CatalogPriceLabel(text: off, spoken: off, style: .credits)
            }
            guard let me = billing.me else { return StudioRenderPricing.billingUnavailable ? freeLabel : nil }
            guard me.enabled else { return freeLabel }
            if kinds.contains(where: { (me.packs?[BillingView.packKey($0)] ?? 0) > 0 }) { return packLabel }
            let known = kinds.compactMap { billing.credits(for: $0) }
            guard !known.isEmpty else { return nil }
            // Цены рынка — за лист до 25 позиций, смета по документам — по числу позиций: «от N».
            let from = kinds.contains("priceEstimate25") || (kinds.contains("smeta") && billing.smetaByContent)
            let approx = !from && kinds.contains { billing.isEstimate($0) }
            return creditsLabel(known.reduce(0, +), approx: approx, from: from)
        }
    }

    private static func creditsLabel(_ credits: Int, approx: Bool, from: Bool) -> CatalogPriceLabel {
        if from {
            let text = String(format: "от %@".tr, CreditsText.count(credits))
            return CatalogPriceLabel(text: text, spoken: text, style: .credits)
        }
        let exact = CreditsText.count(credits)
        return CatalogPriceLabel(text: approx ? "≈ " + exact : exact,
                                 spoken: approx ? "≈ " + CreditsText.count(credits) : CreditsText.count(credits),
                                 style: .credits)
    }

    private static var freeLabel: CatalogPriceLabel {
        CatalogPriceLabel(text: "бесплатно".tr, spoken: "бесплатно".tr, style: .free)
    }

    private static var packLabel: CatalogPriceLabel {
        CatalogPriceLabel(text: "Из пакета".tr, spoken: "Из пакета".tr, style: .pack)
    }

    /// «33 функции — по шагам проекта. …»: русские формы по числу (1 функция, 3 функции, 25 функций);
    /// на других языках — строка из каталога переводов.
    static func countLine(_ count: Int) -> String {
        if AppLanguage.isRussian {
            return String(format: ShoppingText.plural(count,
                                                      "%lld функция — по шагам проекта. «Открыть» — запустить, «Пример» — посмотреть вживую.",
                                                      "%lld функции — по шагам проекта. «Открыть» — запустить, «Пример» — посмотреть вживую.",
                                                      "%lld функций — по шагам проекта. «Открыть» — запустить, «Пример» — посмотреть вживую."), count)
        }
        return String(format: "%lld функций — по шагам проекта. «Открыть» — запустить, «Пример» — посмотреть вживую.".tr, count)
    }
}

// MARK: - Каталог целиком

// MARK: - Раздел и строка функции

/// Цена функции меткой: жёлтая «4 кредита», чёрная «бесплатно», тихая «Из пакета».
struct CatalogPriceChip: View {
    let label: CatalogPriceLabel

    var body: some View {
        MaketTag(label.text, kind: kind, icon: label.style == .pack ? "shippingbox.fill" : nil, price: true)
            .fixedSize()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label.spoken)
    }

    /// «бесплатно» — чёрная метка, кредиты — жёлтая, «Из пакета» — тихая.
    private var kind: MaketTag.Kind {
        switch label.style {
        case .free: return .dark
        case .credits: return .action
        case .pack: return .quiet
        }
    }
}

// MARK: - «Лучшее»: настоящие результаты
