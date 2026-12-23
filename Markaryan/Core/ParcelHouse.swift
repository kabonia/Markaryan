import Foundation

// MARK: - «Участок»: какой дом уже известен — снятый, собранный из комнат, посчитанный в смете
// Человек не вписывает размеры второй раз. Снятый дом с сервера даёт раздел «Дом снаружи» (`measured`).

@MainActor enum ParcelHouse {
    /// Готовый дом: откуда он (русский ключ) и постройка.
    struct Ready: Identifiable, Equatable {
        let title: String
        let building: ParcelBuilding
        var id: String { title + ParcelWords.size(building) }
    }

    /// Последний снятый дом объекта; связку ставит приложение при запуске.
    static var measured: (UUID?) -> HouseResult? = { _ in nil }

    static func known(_ store: AppStore, parcel: CadastralParcel?) -> [Ready] {
        var list: [Ready] = []
        func add(_ title: String, _ building: ParcelBuilding?) {
            guard let building, building.width >= 1, building.length >= 1, building.width <= 200, building.length <= 200 else { return }
            if !list.contains(where: { ParcelWords.size($0.building) == ParcelWords.size(building) }) { list.append(Ready(title: title, building: building)) }
        }
        if let house = measured(store.activeProjectID) { add("Снятый дом", self.building(house, parcel: parcel)) }
        for flat in store.apartments {
            if let house = HouseFromRoomsStore.house(for: flat.id) { add("Дом из комнат", self.building(house, parcel: parcel)) }
        }
        if let asked = OwnEstimate.form(HouseParams.self, from: UserDefaults.standard.string(forKey: "houseParams.v1")) {
            add("Из сметы дома", ParcelBuilding(kind: .house, width: asked.length, length: asked.width, source: .estimate))
        }
        return list
    }

    private static func building(_ house: HouseResult, parcel: CadastralParcel?) -> ParcelBuilding? {
        // Дом привязан к карте, а участок на ней стоит — дом сразу на своём месте.
        if let parcel, let site = house.siteBuilding(parcel: parcel), let anchor = parcel.layout?.anchor {
            let shift = GeoMath.local([[parcel.centroid.lat, parcel.centroid.lon]], origin: anchor).first ?? SIMD2(0, 0)
            return ParcelBuilding(contour: site.footprint.map { $0 + shift })
        }
        if let twin = HouseTwin.from(house), twin.polygon.count >= 3 {
            return ParcelBuilding(contour: twin.polygon.map { SIMD2($0.x, -$0.z) })
        }
        return nil
    }

    /// Смета забора откроется с этой длиной; высоту и заполнение человек уже выбирал — остаются.
    static func prepareFence(length: Double) {
        let key = "metalParams.v1"
        var form = OwnEstimate.form(MetalParams.self, from: UserDefaults.standard.string(forKey: key)) ?? MetalParams()
        if form.type != "fence" { form.height = 2 }
        form.type = "fence"
        form.length = length.rounded(.up)
        UserDefaults.standard.set(OwnEstimate.answers(form), forKey: key)
    }
}
