import Foundation
@testable import Old

// Каждый вид записи прежней сборки — со всеми полями сразу. Имя → запись.
var out: [String: Any] = [:]
var problems = 0
/// Значения, которые код прежней сборки проверяет при чтении.
let given: [String: (Int) -> Any] = [
    "foundations": { _ in "slab" }, "walls": { _ in "brick" }, "slabs": { _ in "hollow" }, "roof": { _ in "hip" }, "roofCover": { _ in "softroof" },
    "facade": { _ in "clinker" }, "facadeInsulation": { _ in "wool" }, "basementWalls": { _ in "blocks" }, "roofInsulation": { _ in "roof" },
    "finish": { _ in "whitebox" }, "sewer": { _ in "bio" }, "heating": { _ in "electric" }, "pitch": { _ in 30.0 },
    "leaves": { _ in 2 }, "rotation": { n in Double(n % 360) }, "version": { _ in 1 },
]
func add<T: Codable>(_ name: String, _ type: T.Type, _ count: Int = 1) {
    do {
        var values: [Any] = []
        for i in 0..<count {
            let value = try Fill.make(type, seed: 1000 * (out.count + 1) + 300 * i, cases: enumCases, given: given)
            // Код прежней сборки сам читает то, что записал: в образце — только то, что у людей бывает.
            let once = try JSONEncoder().encode(value), again = try JSONEncoder().encode(JSONDecoder().decode(T.self, from: once))
            let gone = lost(tree(once), tree(again))
            if !gone.isEmpty { problems += 1; print("прежняя сборка сама теряет", name, gone.prefix(6)) }
            values.append(tree(again))
        }
        out[name] = count == 1 ? values[0] : values
    } catch { problems += 1; print("не собралось:", name, error) }
}
// Store/*.json
add("Store/calculations", [SavedCalculation].self)
add("Store/projectWorkspaces", [ProjectWorkspace].self)
add("Store/passport", ObjectPassport.self)
add("Store/lastInputs", [String: [String: String]].self)
add("Store/priceBook", PriceBook.self)
add("Store/userRegion", UserRegion.self)
// Настройки объекта и комнат
add("roomWorks", RoomWorks.self)
add("acceptance", [AcceptanceCheck].self, 2)
add("engineering", EngineeringSettings.Saved.self)
add("houseFromRooms", HouseAssemblyProgress.self)
add("houseResult", HouseResult.self)
add("twinObjects", [Int: TwinObjectState].self)
add("twinObjects.added", [TwinSceneController.SavedObject].self)
add("objectLinks", [ObjectLinks.Link].self)
add("customWorkRates", [WorkRate].self)
add("worksPriceOverrides", [String: WorkPriceOverride].self)
add("proposal.history", [ProposalRecord].self)
add("proposal.profile", ProposalProfile.self)
add("drawings.export", DrawingExportSettings.self)
add("houseParams", HouseParams.self)
add("metalParams", MetalParams.self)
add("aiConsent", AIConsentRecord.self)
add("pendingCall", PendingCall.self)
add("asBuiltTolerances", AsBuiltTolerances.self)
add("objectSetting", ObjectSetting.self)
add("doc-estimate-running", [DocEstimateCenter.Running].self)
add("doc-estimate-pending", [DocEstimateCenter.PendingStart].self)
// Файлы
add("doc-estimates/index", [DocEstimateCenter.Saved].self)
add("doc-estimates/result", DocEstimateResult.self)
add("doc-estimates/smeta", SmetaWorkspace.self)
add("contacts", [CraftContact].self)
add("shopping", ShoppingList.self, 2)
add("barcodes", ShoppingBarcodeMemory.self)
add("sketch", PlanSketch.self)
add("houseScan/state", HouseScanStore.State.self)
add("parcel", CadastralParcel.self)
add("ai-actions", [AIActionEntry].self)
add("assistant-memory", AssistantMemoryStore.self)
add("assistant-conversations", [AssistantConversation].self)
add("paid", [PaidArchiveItem].self)
add("ledger", [DataLedgerEntry].self, 3)
add("userMaterials", [UserMaterial].self)
add("importedModel", ImportedModels.Meta.self)
add("furniturePhoto", FurniturePhotos.Info.self)
add("panorama", PanoramaItem.self)
add("photoTour/meta", [PhotoTourStore.Meta].self)
add("photoTour/info", PhotoTourStore.Info.self)
add("cineWalk/keys", CineWalkPipeline.KeyFile.self)
add("cineWalk/track", CineTrack.self)
add("live360/meta", Live360Store.Meta.self)
add("live360/v2-meta", Live360Store.V2Meta.self)
add("live360/graph", CaptureGraph.self)
add("photoDesign", PhotoDesignRecord.self)
add("photoScan", PhotoScanItem.self)
add("marketEstimate", MarketEstimate.self)
add("houseDraft", HouseDraftStore.Meta.self)
add("studioPurge", [StudioPendingPurge.Entry].self)
add("roomModelShown", RoomScan3DStore.Shown.self)
add("roomModel", RoomModelManifest.self)
let data = try JSONSerialization.data(withJSONObject: out, options: [.sortedKeys, .withoutEscapingSlashes])
try data.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
print("видов записей:", out.count, "байт:", data.count, "замечаний:", problems)
