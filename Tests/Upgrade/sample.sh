#!/bin/bash
# Образец данных прошлой сборки — её же кодом: Tests/Upgrade/sample.sh <коммит сборки> <номер>, например 8d7b3958 282.
# Кладёт рядом с тестом records-<номер>.json (каждый вид записи со всеми полями) и phone-<номер>.json (папки и настройки телефона
# с двумя объектами). Личных данных нет: имена, адреса и телефоны выдуманы. Перед следующим выпуском: собрать образец из коммита,
# который ушёл людям, и добавить его проверку в main.swift. Списки ниже — для кода сборки 282: в новой к ним добавятся её файлы.
set -e
cd "$(dirname "$0")/../.."
W="${TMPDIR:-/tmp}/markaryan-sample-$2"; rm -rf "$W"; mkdir -p "$W/src" "$W/app"
git archive "$1" Markaryan/Core Markaryan/Views | tar -x -C "$W/src"
APP="$W/src/Markaryan"; CORE="$APP/Core"; M="$W/app"
plain() { sed -e '/^import SwiftUI$/d' -e '/^import Combine$/d' -e '/^import UIKit$/d' "$1"; }
{ echo 'import Foundation'; plain "$CORE/ProjectModels.swift"; awk '/^struct PaymentStage: /,/^}/' "$CORE/CommercialProposal.swift"; } > "$M/ProjectModels.swift"
plain "$CORE/AIActionLog.swift" > "$M/AIActionLog.swift"
# shellcheck disable=SC2046
python3 Tests/Upgrade/models.py "$APP" $(sed 's/+LocalAcceptance//' Tests/Upgrade/types.txt) DocEstimateCenter.Saved AcceptanceCheck > "$M/Types.swift"
python3 Tests/Upgrade/models.py --cases "$APP" > "$W/Cases.swift"
FILES=""; for f in Calculator PlanGeometry PlanWalls DesignProposal RoomKind FloorPlan PlanFeatures LayoutCheck DesignBrief LayoutEngine OfflineDesigner PlanFlow PlanEditor FurnitureEditor WallBody ElectricPlan TileLayout PlanDXF Apartment AIModels RoomMaterials ProjectKind StudioPriceBook SurfaceShapes ObjectMoney ShoppingList ObjectWorks AcceptanceMeasure Craftsmen DocReading SupplySplit EstimateChecks ContractSchedule SmetaWorkspace PlanSketch CreditsHistory PaidArchive DataDeletion Parcel HouseResult HouseTwin HouseAssembly Walkthrough WalkSite DemoVilla CapturePoints CinePath AsBuiltCheck PlanCleanup ColumnFinder RoomModel RoomModelBuilder ScanMirrors LidarMesher; do FILES="$FILES $CORE/$f.swift"; done
# shellcheck disable=SC2086
swiftc -swift-version 5 -Onone -enable-testing -parse-as-library -module-name Old -emit-module -emit-module-path "$W/Old.swiftmodule" -emit-library -static -o "$W/libOld.a" $FILES "$M"/*.swift Tests/Upgrade/Stubs.swift
for name in records phone; do
  mkdir -p "$W/$name"; cp "Tests/Upgrade/Sample/$name.swift" "$W/$name/main.swift"
  swiftc -swift-version 5 -Onone -I "$W" "$W/$name/main.swift" Tests/Upgrade/Fill.swift "$W/Cases.swift" "$W/libOld.a" -o "$W/$name/make"
  SWIFT_DETERMINISTIC_HASHING=1 "$W/$name/make" "Tests/Upgrade/$name-$2.json"
done
