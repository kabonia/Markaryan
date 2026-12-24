#!/bin/sh
# Модели мебели на заглушках SceneKit. Картинки каталога: Tests/Furniture/run.sh <папка>.
set -e
cd "$(dirname "$0")/../.."
OUT="${TMPDIR:-/tmp}"
CORE=Markaryan/Core
COPY="$OUT/markaryan-furniture-src"
rm -rf "$COPY"; mkdir -p "$COPY"
for f in FurnitureKit FurnitureSoft FurnitureCase FurnitureModels; do
  # На Mac точки и размеры приходят из CoreGraphics; раньше его приносил UIKit.
  { printf '#if canImport(CoreGraphics)\nimport CoreGraphics\n#endif\n'; sed -e '/^import SceneKit$/d' -e '/^import UIKit$/d' -e 's/^import simd$/import Foundation/' "Markaryan/Views/$f.swift"; } > "$COPY/$f.swift"
done
swiftc -swift-version 5 -O "$CORE/FloorPlan.swift" "$CORE/PlanFeatures.swift" "$CORE/PlanGeometry.swift" "$CORE/DesignProposal.swift" "$CORE/RoomKind.swift" "$CORE/LayoutCheck.swift" "$CORE/PlanWalls.swift" "$CORE/Apartment.swift" "$CORE/FurnitureEditor.swift" "$CORE/WallBody.swift" "$CORE/PlanEditor.swift" "$CORE/Walkthrough.swift" "$CORE/RoomMaterials.swift" "$CORE/Calculator.swift" "$CORE/TileLayout.swift" "$CORE/StudioPriceBook.swift" "$CORE/DemoVilla.swift" "$CORE/LivedIn.swift" "$COPY"/*.swift Tests/Furniture/Stubs.swift Tests/Furniture/Pictures.swift Tests/Furniture/main.swift -o "$OUT/markaryan-furniture-tests"
"$OUT/markaryan-furniture-tests" "$@"
