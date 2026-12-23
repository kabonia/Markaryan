import ARKit

extension FirstRun.Phone {
    /// Этот iPhone: датчик глубины — для скана, слежение за полом — почти у всех, кроме симулятора и самых старых.
    @MainActor static var this: FirstRun.Phone {
        FirstRun.Phone(scans: RoomScanView.lidarAvailable, tracks: ARWorldTrackingConfiguration.isSupported)
    }
}
