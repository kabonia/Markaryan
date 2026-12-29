#!/bin/sh
# Runs the calculation and plan tests (macOS with Xcode, or Linux with a Swift toolchain).
set -e
cd "$(dirname "$0")/.."
OUT="${TMPDIR:-/tmp}"
CORE=Markaryan/Core
PLAN_FILES="$CORE/Calculator.swift $CORE/PlanGeometry.swift $CORE/PlanWalls.swift $CORE/DesignProposal.swift $CORE/RoomKind.swift $CORE/FloorPlan.swift $CORE/PlanFeatures.swift $CORE/LayoutCheck.swift $CORE/DesignBrief.swift $CORE/LayoutEngine.swift $CORE/OfflineDesigner.swift $CORE/PlanMeasurements.swift $CORE/PlanEditor.swift $CORE/FurnitureEditor.swift $CORE/WallBody.swift $CORE/ElectricPlan.swift $CORE/TileLayout.swift $CORE/PlanDXF.swift $CORE/Apartment.swift $CORE/AIModels.swift $CORE/RoomMaterials.swift"
# Объект целиком (комнаты, работы, деньги, закупка): модели — из ProjectModels.swift и CommercialProposal.swift без экранной части.
{ echo 'import Foundation'; sed -e '/^import SwiftUI$/d' -e '/^import Combine$/d' -e '/^import UIKit$/d' "$CORE/ProjectModels.swift"; } > "$OUT/MarkaryanProjectModels.swift"
{ echo 'import Foundation'; awk '/^struct PaymentStage: /,/^}/' "$CORE/CommercialProposal.swift"; } > "$OUT/MarkaryanPaymentStage.swift"
OBJECT_FILES="$CORE/ProjectKind.swift $CORE/StudioPriceBook.swift $CORE/SurfaceShapes.swift $CORE/ObjectMoney.swift $CORE/ShopPrices.swift $CORE/ShoppingList.swift $CORE/ObjectPurchase.swift $CORE/MoneyLedger.swift $CORE/BudgetSources.swift $CORE/PaymentMoments.swift $CORE/ObjectWorks.swift $CORE/WorkContract.swift $CORE/AcceptanceMeasure.swift $CORE/RoomAcceptance.swift $CORE/RemarkFlow.swift $CORE/WorksPlan.swift $CORE/ScheduleShift.swift $CORE/Drying.swift $CORE/WorkWeather.swift $CORE/ObjectStages.swift $CORE/WorksWaiting.swift $CORE/WorksSync.swift $CORE/CrewLink.swift $OUT/MarkaryanProjectModels.swift $OUT/MarkaryanPaymentStage.swift"
# Кредиты, «Оплаченные» и удаление: один набор на несколько блоков.
CREDIT_FILES="$CORE/StoreFiles.swift $CORE/AIActionLog.swift $CORE/AIWork.swift $CORE/CreditsHistory.swift $CORE/PaidArchive.swift $CORE/DataDeletion.swift"

swiftc -swift-version 5 -O "$CORE/Calculator.swift" Tests/main.swift -o "$OUT/markaryan-calc-tests"
"$OUT/markaryan-calc-tests"

# Связки между разделами: код соберётся и без них, но заработает неверно (оплата дважды, «Отменить» без рендеров, две плашки).
if command -v python3 >/dev/null 2>&1; then
  python3 Tests/Wiring/check.py
fi

# Имена роликов, картинок и SF Symbols из кода существуют: опечатка не ломает сборку, а оставляет пустую плитку.
python3 tools/media_check.py

# Экран загрузки: складной метр складывается в замкнутый дом, звенья не растягиваются, приложение ждёт ролик и не дольше.
swiftc -swift-version 5 -O "$CORE/FoldingRuler.swift" Tests/Splash/main.swift -o "$OUT/markaryan-splash-tests"
"$OUT/markaryan-splash-tests"
# Запуск и снимки: итог самопроверки есть в файле и при зависании, маршруты — с чистого листа, макет помещается в плитку.
swiftc -swift-version 5 -O "$CORE/SelfTestLog.swift" "$CORE/MaketFit.swift" "$CORE/AppPlaces.swift" Tests/Launch/main.swift -o "$OUT/markaryan-launch-tests"
"$OUT/markaryan-launch-tests"

# Строительный уровень: режим сам и без дрожания, углы и нужный уклон, что поднять, сглаживание, настройка в два положения.
swiftc -swift-version 5 -O "$CORE/LevelMath.swift" "$CORE/LevelCamera.swift" Tests/Level/main.swift -o "$OUT/markaryan-level-tests"
"$OUT/markaryan-level-tests"

# Комната в камере: план ложится на стены, которые видит телефон; место на стене, метки, что построено не там.
swiftc -swift-version 5 -O $PLAN_FILES "$CORE/RoomWalls.swift" "$CORE/PlanLocator.swift" Tests/PlanLocator/main.swift -o "$OUT/markaryan-plan-locator-tests"
"$OUT/markaryan-plan-locator-tests"

# Поверхности любой формы: свод, полукруг, купол, конус, шатёр, волна, контур; арочный навес и листы по дуге.
swiftc -swift-version 5 -O "$CORE/Calculator.swift" "$CORE/SurfaceShapes.swift" Tests/SurfaceShapes/main.swift -o "$OUT/markaryan-surface-tests"
"$OUT/markaryan-surface-tests"
# Обмер формы камерой: дуга по пятам и точкам, купол и круг по краю, шатёр, контур в любой плоскости, площадь по сетке лидара.
swiftc -swift-version 5 -O "$CORE/Calculator.swift" "$CORE/SurfaceShapes.swift" "$CORE/SurfaceCapture.swift" "$CORE/Parcel.swift" "$CORE/HouseResult.swift" "$CORE/HouseTwin.swift" "$CORE/MeshMeasure.swift" "$CORE/LidarMesher.swift" Tests/SurfaceCapture/main.swift -o "$OUT/markaryan-surface-capture-tests"
"$OUT/markaryan-surface-capture-tests"
# Эталоны FreeCAD 26.3 (Tests/Fixtures/surfaces-golden.json, tools/freecad/surfaces_golden.py): площади, дуги, торцы, объёмы, раскрой листов.
swiftc -swift-version 5 -O "$CORE/Calculator.swift" "$CORE/SurfaceShapes.swift" Tests/SurfaceGolden/main.swift -o "$OUT/markaryan-surface-golden-tests"
"$OUT/markaryan-surface-golden-tests"

# Очередь кадров прогулки и фото 360°: что уходит без приложения, оплаченное не теряется, темп сервера, честные слова.
swiftc -swift-version 5 -O "$CORE/FrameQueue.swift" Tests/FrameQueue/main.swift -o "$OUT/markaryan-frame-queue-tests"
"$OUT/markaryan-frame-queue-tests"

# «Дизайн по фото»: чего не хватает до запуска, новый снимок — новый вопрос, чем станет главная кнопка.
# shellcheck disable=SC2086
swiftc -swift-version 5 -O $PLAN_FILES "$CORE/DesignStyles.swift" "$CORE/PhotoDesignFlow.swift" Tests/PhotoDesign/main.swift -o "$OUT/markaryan-photo-design-tests"
"$OUT/markaryan-photo-design-tests"

# shellcheck disable=SC2086
swiftc -swift-version 5 -O $PLAN_FILES Tests/Plan/main.swift -o "$OUT/markaryan-plan-tests"
"$OUT/markaryan-plan-tests"
# Обмер комнаты: буквы стен, сверка рулеткой, «пора заканчивать скан», стена по трём точкам. Цены ИИ из файла обмера тесту не нужны.
sed '/^\/\/\/ Цены ИИ/,$d' "$CORE/MaketMeasureCore.swift" > "$OUT/MaketMeasureShapes.swift"
# shellcheck disable=SC2086
swiftc -swift-version 5 -O $PLAN_FILES "$CORE/ProjectKind.swift" "$OUT/MaketMeasureShapes.swift" "$CORE/RoomMeasure.swift" "$CORE/MeasurementGeometry.swift" "$CORE/AppPlaces.swift" "$CORE/ReturnPlace.swift" Tests/Measure/main.swift -o "$OUT/markaryan-measure-tests"
"$OUT/markaryan-measure-tests"
# Рулетка: прилипание к углу и краю по кусочку кадра.
swiftc -swift-version 5 -O "$CORE/EdgeSnap.swift" Tests/EdgeSnap/main.swift -o "$OUT/markaryan-edge-snap-tests"
"$OUT/markaryan-edge-snap-tests"
# Рулетка: длины из речи, подпись голосом, размеры на одном фото, краска на стену без окон.
swiftc -swift-version 5 -O "$CORE/SpokenSizes.swift" "$CORE/RulerBoard.swift" Tests/Ruler/main.swift -o "$OUT/markaryan-ruler-tests"
"$OUT/markaryan-ruler-tests"
# «План пальцем»: линия пальца → ровная комната, магниты, стены по размерам, пристройка, двери между комнатами, раздел линией.
# shellcheck disable=SC2086
swiftc -swift-version 5 -O $PLAN_FILES "$CORE/StoreFiles.swift" "$CORE/PlanSketch.swift" "$CORE/SpokenSizes.swift" "$CORE/RoomSpeech.swift" Tests/PlanSketch/main.swift -o "$OUT/markaryan-plan-sketch-tests"
"$OUT/markaryan-plan-sketch-tests"
# Страница комнаты: выбранный вариант дизайна (и у старых данных), следующий шаг и кнопки вкладок, стены и мебель макета,
# сводка квартиры, трубы и провода в стене. Задача объекта и отметка правки комнаты — из ProjectModels.swift без экранной части.
{ echo 'import Foundation'; awk '/^enum ProjectTaskStatus/,/^}/; /^struct ProjectTask:/,/^}/; /^enum LossyDecoding/,/^}/; /^extension ProjectTask /,/^}/; /^enum PlanChange/,/^}/' "$CORE/ProjectModels.swift"; } > "$OUT/MarkaryanTaskModels.swift"
# shellcheck disable=SC2086
swiftc -swift-version 5 -O $PLAN_FILES "$CORE/WallLens.swift" "$CORE/MorningBrief.swift" "$CORE/HandsFree.swift" "$CORE/HandsFreeAsk.swift" "$CORE/AppPlaces.swift" "$CORE/RoomDesigns.swift" "$CORE/RoomSteps.swift" "$CORE/RoomWalls.swift" "$CORE/RoomMaketFaces.swift" "$CORE/RoomRetake.swift" "$CORE/ApartmentSummary.swift" "$CORE/WallTiling.swift" "$CORE/FurnitureShop.swift" "$CORE/StoreFiles.swift" "$CORE/PaidArchive.swift" "$CORE/DesignArchive.swift" "$CORE/RoomTaste.swift" "$OUT/MarkaryanTaskModels.swift" Tests/Room/main.swift -o "$OUT/markaryan-room-tests"
"$OUT/markaryan-room-tests"
# Комната у двоих: слияние объекта с двух телефонов (ProjectModels.swift без импортов экрана, график платежей — из
# CommercialProposal.swift): оплаченный вариант дизайна и рендеры не пропадают, удалённый вариант не возвращается.
# Слияние работ и денег считают их разделы: их файлы берём, как только они есть.
SYNC_FILES=""; for file in AcceptanceMeasure CrewLink WorkContract WorksSync WorksPlan WorksWaiting ObjectStages RoomAcceptance RemarkFlow ObjectPurchase MoneyLedger BudgetSources ShopPrices ShoppingList; do [ -f "$CORE/$file.swift" ] && SYNC_FILES="$SYNC_FILES $CORE/$file.swift"; done
{ echo 'import Foundation'; echo 'extension String { var tr: String { self }; var trNumbers: String { self } }'; echo 'enum AppLanguage { static let isRussian = true }'; echo 'enum Units { static let imperial = false }'; sed '/^import /d' "$CORE/ProjectModels.swift"; awk '/^struct PaymentStage/,/^}/; /^extension PaymentStage/,/^}/' "$CORE/CommercialProposal.swift"; } > "$OUT/MarkaryanWorkspaceModels.swift"
# shellcheck disable=SC2086
swiftc -swift-version 5 -O $PLAN_FILES "$CORE/WallLens.swift" "$CORE/MorningBrief.swift" "$CORE/HandsFree.swift" "$CORE/HandsFreeAsk.swift" "$CORE/AppPlaces.swift" "$CORE/RoomDesigns.swift" "$CORE/RoomSteps.swift" "$CORE/RoomWalls.swift" "$CORE/RoomMove.swift" "$CORE/FurnitureShop.swift" "$CORE/ProjectKind.swift" "$CORE/ObjectWorks.swift" "$CORE/ObjectMoney.swift" "$CORE/StudioPriceBook.swift" $SYNC_FILES "$OUT/MarkaryanWorkspaceModels.swift" Tests/Room/Sync/main.swift Tests/Room/Sync/Move.swift -o "$OUT/markaryan-room-sync-tests"
"$OUT/markaryan-room-sync-tests"
# Pro-экспорт (CAD): стены комнат → стены здания для plan.json — общие стены, наружные, частичные перекрытия.
# shellcheck disable=SC2086
swiftc -swift-version 5 -O $PLAN_FILES "$CORE/CADWalls.swift" Tests/CAD/main.swift -o "$OUT/markaryan-cad-tests"
"$OUT/markaryan-cad-tests"

swiftc -swift-version 5 -O "$CORE/Parcel.swift" "$CORE/ParcelShape.swift" "$CORE/ParcelDocument.swift" "$CORE/ParcelWords.swift" "$CORE/ParcelDrawing.swift" "$CORE/SiteFix.swift" Tests/Parcel/main.swift -o "$OUT/markaryan-parcel-tests"
"$OUT/markaryan-parcel-tests"

# Солнце на участке: тень построек, часы солнца за день, самое солнечное место.
swiftc -swift-version 5 -O "$CORE/Parcel.swift" "$CORE/ParcelShape.swift" "$CORE/HouseResult.swift" "$CORE/HouseTwin.swift" "$CORE/ParcelSun.swift" "$CORE/ParcelWords.swift" "$CORE/ParcelDocument.swift" "$CORE/ParcelAdvice.swift" Tests/ParcelSun/main.swift -o "$OUT/markaryan-parcel-sun-tests"
"$OUT/markaryan-parcel-sun-tests"

swiftc -swift-version 5 -O "$CORE/Parcel.swift" "$CORE/HouseResult.swift" "$CORE/HouseTwin.swift" "$CORE/HouseWear.swift" Tests/House/main.swift -o "$OUT/markaryan-house-tests"

# Дом обводится, пока идёте: куски стен вместе, забор и сосед не в счёт, скаты по сетке, черновой размер.
swiftc -swift-version 5 -O "$CORE/HouseOutline.swift" Tests/HouseOutline/main.swift -o "$OUT/markaryan-house-outline-tests"
"$OUT/markaryan-house-outline-tests"

# Сканы дома: макет на диске без связи, список сервера поверх своего, ожидание, отделка одна на дом.
swiftc -swift-version 5 -O "$CORE/Parcel.swift" "$CORE/HouseResult.swift" "$CORE/HouseTwin.swift" "$CORE/HouseScanBook.swift" "$CORE/HouseFinish.swift" Tests/HouseScans/main.swift -o "$OUT/markaryan-house-scans-tests"
"$OUT/markaryan-house-scans-tests"
"$OUT/markaryan-house-tests"

swiftc -swift-version 5 -O "$CORE/Parcel.swift" "$CORE/HouseResult.swift" "$CORE/HouseTwin.swift" "$CORE/MeshMeasure.swift" Tests/Mesh/main.swift -o "$OUT/markaryan-mesh-tests"
"$OUT/markaryan-mesh-tests"

swiftc -swift-version 5 -O "$CORE/FloorPlan.swift" "$CORE/PlanFeatures.swift" "$CORE/PlanGeometry.swift" "$CORE/DesignProposal.swift" "$CORE/RoomKind.swift" "$CORE/LayoutCheck.swift" "$CORE/PlanWalls.swift" "$CORE/Walkthrough.swift" "$CORE/WalkSite.swift" Tests/Walk/main.swift -o "$OUT/markaryan-walk-tests"
"$OUT/markaryan-walk-tests"

# LiDAR‑скан: куски сетки в мире, цвет из кадров, закрытые кадры не красят.
swiftc -swift-version 5 -O "$CORE/LidarMesher.swift" Tests/Lidar/main.swift -o "$OUT/markaryan-lidar-tests"
"$OUT/markaryan-lidar-tests"
# «3D‑модель как есть»: сетка лидара + план + кадры → комната по слоям (мебель, техника, часть здания), без людей и «призраков».
swiftc -swift-version 5 -O "$CORE/LidarMesher.swift" "$CORE/RoomModel.swift" "$CORE/RoomModelBuilder.swift" "$CORE/ScanMirrors.swift" "$CORE/ScanArrow.swift" Tests/RoomModel/main.swift -o "$OUT/markaryan-room-model-tests"
"$OUT/markaryan-room-model-tests"
# План комнаты → вход сборщика; модель остаётся на стенах, когда план поворачивают и сдвигают.
# shellcheck disable=SC2086
swiftc -swift-version 5 -O $PLAN_FILES "$CORE/LidarMesher.swift" "$CORE/RoomModel.swift" "$CORE/RoomModelBuilder.swift" "$CORE/ScanMirrors.swift" "$CORE/RoomModelPlan.swift" Tests/RoomModel/Plan/main.swift -o "$OUT/markaryan-room-model-plan-tests"
"$OUT/markaryan-room-model-plan-tests"

# Готовые комнаты: строятся, мебель стоит по правилам (проходы, двери, окна), отделка и материалы читаются.
swiftc -swift-version 5 -O "$CORE/FloorPlan.swift" "$CORE/PlanFeatures.swift" "$CORE/PlanGeometry.swift" "$CORE/DesignProposal.swift" "$CORE/RoomKind.swift" "$CORE/LayoutCheck.swift" "$CORE/PlanWalls.swift" "$CORE/RoomTemplates.swift" Tests/Templates/main.swift -o "$OUT/markaryan-templates-tests"
"$OUT/markaryan-templates-tests"

# Этажи: квартира по этажам в общих координатах, этаж сохраняется, лестница в каталоге.
swiftc -swift-version 5 -O "$CORE/FloorPlan.swift" "$CORE/PlanFeatures.swift" "$CORE/PlanGeometry.swift" "$CORE/DesignProposal.swift" "$CORE/RoomKind.swift" "$CORE/LayoutCheck.swift" "$CORE/PlanWalls.swift" "$CORE/Apartment.swift" "$CORE/FurnitureEditor.swift" "$CORE/WallBody.swift" "$CORE/PlanEditor.swift" Tests/Levels/main.swift -o "$OUT/markaryan-levels-tests"
"$OUT/markaryan-levels-tests"

# Скан → точный план: прямые углы, стены точно в углах, колонны и пилоны (PlanCleanup, ColumnFinder).
swiftc -swift-version 5 -O "$CORE/FloorPlan.swift" "$CORE/PlanFeatures.swift" "$CORE/PlanGeometry.swift" "$CORE/DesignProposal.swift" "$CORE/RoomKind.swift" "$CORE/LayoutCheck.swift" "$CORE/PlanWalls.swift" "$CORE/LidarMesher.swift" "$CORE/PlanCleanup.swift" "$CORE/ColumnFinder.swift" "$CORE/ScanFeatureFinder.swift" "$CORE/ScanMirrors.swift" "$CORE/ScanOpenings.swift" "$CORE/ScanDoors.swift" "$CORE/ScanSurvey.swift" "$CORE/ScanDetailsClient.swift" "$CORE/ScanPairing.swift" "$CORE/AIConsent.swift" "$CORE/PlanFeaturePlacing.swift" Tests/Scan/main.swift Tests/Scan/PlacingTests.swift -o "$OUT/markaryan-scan-tests"
"$OUT/markaryan-scan-tests"
# Детали помещения в расчёте: стены, потолок, плинтус, уголки, карниз, арки (PlanFeatures.extras, RoomMaterials, PlanWalls).
# shellcheck disable=SC2086
swiftc -swift-version 5 -O $PLAN_FILES Tests/Scan/Materials/main.swift -o "$OUT/markaryan-scan-materials-tests"
"$OUT/markaryan-scan-materials-tests"

# Места приложения: номера вкладок, чем открывается, шаги окон, прежние id, цепочка страниц и «Назад».
swiftc -swift-version 5 -O "$CORE/AppPlaces.swift" Tests/AppPlaces/main.swift -o "$OUT/markaryan-places-tests"
"$OUT/markaryan-places-tests"

# Ссылки smetapro://… (Siri, виджеты) и ответы Siri: суммы «как говорят», бюджет, перерасход.
swiftc -swift-version 5 -O "$CORE/ResultAddress.swift" "$CORE/DeepLinks.swift" Tests/DeepLinks/main.swift -o "$OUT/markaryan-deeplinks-tests"
"$OUT/markaryan-deeplinks-tests"

# Ролик для клиента: сценарий, тайминги, субтитры и голос за кадром.
swiftc -swift-version 5 -O "$CORE/ReelScript.swift" Tests/Reel/main.swift -o "$OUT/markaryan-reel-tests"
"$OUT/markaryan-reel-tests"

# Дела Ники: срок из слов, человек по имени, покупка, замечание, отметка — нужны разбору фраз везде.
NIKA="$CORE/AppPlaces.swift $CORE/ParcelAsk.swift $CORE/NikaWhen.swift $CORE/TaskPhrase.swift $CORE/NikaPeople.swift $CORE/NikaDeed.swift $CORE/NikaTongues.swift"
NIKA="$CORE/AppPlaces.swift $CORE/NikaWhen.swift $CORE/TaskPhrase.swift $CORE/NikaPeople.swift $CORE/NikaDeed.swift $CORE/NikaLook.swift $CORE/FingerPath.swift $CORE/NikaPocket.swift $CORE/NikaTongues.swift"
NIKA="$CORE/AppPlaces.swift $CORE/NikaWhen.swift $CORE/TaskPhrase.swift $CORE/TaskSplit.swift $CORE/NikaPeople.swift $CORE/NikaDeed.swift $CORE/NikaTongues.swift"

# Голосовой помощник: фраза → план шагов (вкладки, функции, студия, калькуляторы, объект, вопросы; русский и английский).
swiftc -swift-version 5 -O "$CORE/AppGuide.swift" $NIKA "$CORE/AssistantCommands.swift" Tests/Assistant/main.swift -o "$OUT/markaryan-assistant-tests"
"$OUT/markaryan-assistant-tests"

# Помощник 2.0: каталог инструментов → команды, терпимый разбор ответа сервера, память о человеке, речь кусками.
swiftc -swift-version 5 -O "$CORE/AppGuide.swift" $NIKA "$CORE/AssistantCommands.swift" "$CORE/AssistantBrain.swift" Tests/AssistantBrain/main.swift -o "$OUT/markaryan-assistantbrain-tests"
"$OUT/markaryan-assistantbrain-tests"

# Карта приложения: что где лежит — для Ники, поддержки и голоса; сводка объекта и готовые вопросы; слова звонка; переводы имён.
swiftc -swift-version 5 -O "$CORE/AppGuide.swift" $NIKA "$CORE/AssistantCommands.swift" "$CORE/AssistantBrain.swift" "$CORE/NikaFacts.swift" "$CORE/NikaCall.swift" "$CORE/NikaWish.swift" "$CORE/SupportGuide.swift" Tests/AppGuide/main.swift -o "$OUT/markaryan-appguide-tests"
"$OUT/markaryan-appguide-tests"
# Помощь показывает пальцем: дороги — те же, что на экранах (читает сами экраны), вопросы «как…?» и какая кнопка светится сейчас.
swiftc -swift-version 5 -O "$CORE/AppGuide.swift" $NIKA "$CORE/AssistantCommands.swift" Tests/FingerPath/main.swift -o "$OUT/markaryan-finger-tests"
"$OUT/markaryan-finger-tests"

# Дела: фраза и ответ сервера → что именно записать в объект.
swiftc -swift-version 5 -O "$CORE/AppGuide.swift" $NIKA "$CORE/AssistantCommands.swift" "$CORE/AssistantBrain.swift" Tests/NikaDeed/main.swift -o "$OUT/markaryan-nikadeed-tests"

# Простые просьбы без сети на испанском и китайском: каждый показанный пример понимается на своём языке.
swiftc -swift-version 5 -O "$CORE/AppGuide.swift" $NIKA "$CORE/AssistantCommands.swift" "$CORE/AssistantBrain.swift" "$CORE/NikaFacts.swift" Tests/NikaTongues/main.swift -o "$OUT/markaryan-nikatongues-tests"
"$OUT/markaryan-nikatongues-tests"
"$OUT/markaryan-nikadeed-tests"

# …и как оно меняет задачи, замечания, закупку и оплаты и как это вернуть.
swiftc -swift-version 5 $PLAN_FILES $OBJECT_FILES "$CORE/TaskMoments.swift" Tests/Works/Stubs.swift "$CORE/AppGuide.swift" $NIKA "$CORE/AssistantCommands.swift" "$CORE/NikaBook.swift" Tests/NikaBook/main.swift -o "$OUT/markaryan-nikabook-tests"
"$OUT/markaryan-nikabook-tests"
"$OUT/markaryan-nikabook-tests"

# Просьбы к самой Нике: «сверни», «закройся», «не слушай», «назад» — на телефоне, без перехода на другой экран.
swiftc -swift-version 5 -O "$CORE/NikaWish.swift" Tests/NikaWish/main.swift -o "$OUT/markaryan-nikawish-tests"

# Какого размера Ника, слушает ли и что показывает: таблица переходов, 20 000 случайных разговоров, место плашки на семи экранах.
swiftc -swift-version 5 -O "$CORE/AppGuide.swift" $NIKA "$CORE/AssistantCommands.swift" "$CORE/AssistantBrain.swift" "$CORE/NikaWish.swift" "$CORE/NikaCall.swift" "$CORE/NikaStage.swift" "$CORE/NikaPlacement.swift" "$CORE/NikaDiary.swift" Tests/NikaStage/main.swift -o "$OUT/markaryan-nikastage-tests"
"$OUT/markaryan-nikastage-tests"
"$OUT/markaryan-nikawish-tests"

# Приёмка по LiDAR: повторный скан готовой комнаты против проекта (AsBuiltCheck).
swiftc -swift-version 5 -O "$CORE/FloorPlan.swift" "$CORE/PlanFeatures.swift" "$CORE/PlanGeometry.swift" "$CORE/DesignProposal.swift" "$CORE/RoomKind.swift" "$CORE/LayoutCheck.swift" "$CORE/PlanWalls.swift" "$CORE/PlanCleanup.swift" "$CORE/AsBuiltCheck.swift" "$CORE/ScreenText.swift" "$CORE/BuiltImpact.swift" Tests/AsBuilt/main.swift -o "$OUT/markaryan-asbuilt-tests"
"$OUT/markaryan-asbuilt-tests"

# shellcheck disable=SC2086
swiftc -swift-version 5 -O $PLAN_FILES "$CORE/ShopPrices.swift" "$CORE/ShoppingList.swift" "$CORE/MaterialFit.swift" "$CORE/BarcodeAnswer.swift" "$CORE/ShoppingTrip.swift" Tests/Shopping/main.swift -o "$OUT/markaryan-shopping-tests"
"$OUT/markaryan-shopping-tests"
# Деньги объекта: список трат внутри статей (правки, «Отменить», старые суммы и файлы), закупка без двойного счёта с чеком,
# платежи с удержанием и актами, когда придёт напоминание, бюджет и смета, статьи по типу объекта, слияние двух участников.
# ProjectBudgetItem и PaymentStage — настоящие: вынимаем их из файлов с экранной частью.
{ echo 'import Foundation'
  awk '/^struct ProjectBudgetItem/{f=1} /^struct ProjectPhoto/{f=0} f' "$CORE/ProjectModels.swift"
  awk '/^struct PaymentStage/{f=1} /^\/\/\/ Шаблоны графика платежей/{f=0} f' "$CORE/CommercialProposal.swift"; } > "$OUT/MarkaryanMoneyModels.swift"
# shellcheck disable=SC2086
swiftc -swift-version 5 -O $PLAN_FILES "$CORE/ProjectKind.swift" "$CORE/ShopPrices.swift" "$CORE/ShoppingList.swift" "$CORE/ObjectMoney.swift" "$CORE/ObjectPurchase.swift" "$CORE/MoneyLedger.swift" "$CORE/BudgetSources.swift" "$CORE/PaymentMoments.swift" "$CORE/PaymentSplit.swift" "$CORE/Contributions.swift" "$CORE/Leftovers.swift" "$CORE/ReceiptText.swift" "$CORE/MoneyForecast.swift" "$OUT/MarkaryanMoneyModels.swift" Tests/Money/main.swift -o "$OUT/markaryan-money-tests"
"$OUT/markaryan-money-tests"

# «Сравнить магазины»: магазин по адресу и имени, фасовки, чеки, один магазин и набор из нескольких, устаревшие цены, «Купить здесь».
# Чеки и покупки объекта — теми же файлами, что в блоке «Деньги» (берём те, что есть), модели бюджета вынимаем так же.
SHOP_MONEY=""; for f in ProjectKind ObjectMoney ObjectPurchase MoneyLedger BudgetSources PaymentMoments; do [ ! -f "$CORE/$f.swift" ] || SHOP_MONEY="$SHOP_MONEY $CORE/$f.swift"; done
{ echo 'import Foundation'
  awk '/^struct ProjectBudgetItem/{f=1} /^struct ProjectPhoto/{f=0} f' "$CORE/ProjectModels.swift"
  awk '/^struct PaymentStage/{f=1} /^\/\/\/ Шаблоны графика платежей/{f=0} f' "$CORE/CommercialProposal.swift"; } > "$OUT/MarkaryanShopModels.swift"
# shellcheck disable=SC2086
swiftc -swift-version 5 -O $PLAN_FILES "$CORE/ShopPrices.swift" "$CORE/ShoppingList.swift" $SHOP_MONEY "$OUT/MarkaryanShopModels.swift" "$CORE/ShopCompare.swift" "$CORE/ShopWords.swift" "$CORE/NearRadar.swift" "$CORE/ShopRoad.swift" Tests/ShopCompare/main.swift -o "$OUT/markaryan-shop-compare-tests"
"$OUT/markaryan-shop-compare-tests"

# Студия 2D: привязки, размеры, проёмы и колонны на плане.
swiftc -swift-version 5 -O $PLAN_FILES "$CORE/StudioPlanMath.swift" Tests/StudioPlan/main.swift -o "$OUT/markaryan-studioplan-tests"
"$OUT/markaryan-studioplan-tests"

# Студия: живая смета по ценам, отделка и мебель; настоящая мебель — магазины, ссылки, «встанет ли» (FurnitureShop).
swiftc -swift-version 5 -O $PLAN_FILES "$CORE/StudioPriceBook.swift" "$CORE/FurnitureShop.swift" "$CORE/RoomBudget.swift" Tests/Studio/main.swift -o "$OUT/markaryan-studio-tests"
"$OUT/markaryan-studio-tests"
# «Сколько стоит ремонт»: сумма «от … до …» по комнатам или площади сходится со сметой студии, что не вошло, город для цен, деньги словами,
# сохранённые сметы без документов, куда ведёт «Смета», размеры комнаты для калькуляторов.
# shellcheck disable=SC2086
swiftc -swift-version 5 -O $PLAN_FILES "$CORE/StudioPriceBook.swift" "$CORE/MoneyText.swift" "$CORE/RepairQuote.swift" "$CORE/OwnHands.swift" "$CORE/RoomPriceSpots.swift" "$CORE/OwnEstimate.swift" "$CORE/CalculatorRoom.swift" "$CORE/CalculatorPicture.swift" "$CORE/CostTower.swift" "$CORE/RoomWalls.swift" Tests/RepairQuote/main.swift -o "$OUT/markaryan-repair-quote-tests"
swiftc -swift-version 5 -O $PLAN_FILES "$CORE/StudioPriceBook.swift" "$CORE/MoneyText.swift" "$CORE/RepairQuote.swift" "$CORE/OwnEstimate.swift" "$CORE/CalculatorRoom.swift" "$CORE/CalculatorPicture.swift" "$CORE/CalculatorVoice.swift" "$CORE/ScreenText.swift" "$CORE/CostTower.swift" "$CORE/RoomWalls.swift" Tests/RepairQuote/main.swift -o "$OUT/markaryan-repair-quote-tests"
"$OUT/markaryan-repair-quote-tests"
# Тот же расчёт, сохранённый сметой: суммы, «от и до», «что надо, что не надо». Модели — без экранной части, как в ScopeDoc.
{ echo 'import Foundation'; awk '/^struct DocPrice/{f=1} /^struct DocJobStatus/{f=0} f' "$CORE/DocEstimate.swift"; awk '/^extension StudioEstimate \{/{f=1} f' "$CORE/CommercialProposal.swift"; awk '/^extension RepairQuote \{/{f=1} f' "$CORE/RepairQuote+App.swift"; } > "$OUT/MarkaryanQuoteDoc.swift"
# shellcheck disable=SC2086
swiftc -swift-version 5 -O $PLAN_FILES "$CORE/StudioPriceBook.swift" "$CORE/MoneyText.swift" "$CORE/RepairQuote.swift" "$CORE/DocReading.swift" "$CORE/EstimateScope.swift" "$CORE/ScopeCommand.swift" "$CORE/XLSXWriter.swift" "$CORE/EstimateWorkbook.swift" "$CORE/SupplySplit.swift" "$CORE/EstimateChecks.swift" "$CORE/ContractSchedule.swift" "$CORE/SmetaWorkspace.swift" "$CORE/EstimateScope+Doc.swift" "$CORE/EstimateOwn.swift" "$CORE/OwnEstimate.swift" "$CORE/EstimateForms.swift" "$CORE/EstimateNotes.swift" "$CORE/Parcel.swift" "$CORE/HouseResult.swift" "$CORE/HouseTwin.swift" "$CORE/HouseForm.swift" "$OUT/MarkaryanQuoteDoc.swift" Tests/ScopeDoc/Stubs.swift Tests/RepairQuote/Doc/main.swift -o "$OUT/markaryan-repair-quote-doc-tests"
"$OUT/markaryan-repair-quote-doc-tests"

# «Смета сама следит за ценами»: за чем следим, когда говорим «подешевело», смена города, старая запись.
# shellcheck disable=SC2086
swiftc -swift-version 5 -O $PLAN_FILES "$CORE/StudioPriceBook.swift" "$CORE/PriceWatch.swift" Tests/PriceWatch/main.swift -o "$OUT/markaryan-price-watch-tests"
"$OUT/markaryan-price-watch-tests"

# «Красное прямо на бумаге» и «откуда эта цифра»: строка сметы на снимке листа. Забытые работы с ценой.
# shellcheck disable=SC2086
swiftc -swift-version 5 -O $PLAN_FILES "$CORE/StudioPriceBook.swift" "$CORE/DocReading.swift" "$CORE/PaperMarks.swift" "$CORE/ForgottenWorks.swift" Tests/PaperMarks/main.swift -o "$OUT/markaryan-paper-marks-tests"
"$OUT/markaryan-paper-marks-tests"

# Пример «Дом в соснах»: 19 комнат на 2 этажах, дом не поворачивается, расстановка без замечаний, двери парами, тур из холла.
swiftc -swift-version 5 -O "$CORE/FloorPlan.swift" "$CORE/PlanFeatures.swift" "$CORE/PlanGeometry.swift" "$CORE/DesignProposal.swift" "$CORE/RoomKind.swift" "$CORE/LayoutCheck.swift" "$CORE/PlanWalls.swift" "$CORE/Apartment.swift" "$CORE/FurnitureEditor.swift" "$CORE/WallBody.swift" "$CORE/PlanEditor.swift" "$CORE/Walkthrough.swift" "$CORE/RoomMaterials.swift" "$CORE/Calculator.swift" "$CORE/TileLayout.swift" "$CORE/StudioPriceBook.swift" "$CORE/DemoVilla.swift" "$CORE/LivedIn.swift" Tests/DemoVilla/main.swift -o "$OUT/markaryan-demovilla-tests"
"$OUT/markaryan-demovilla-tests"
# Модели мебели на заглушках SceneKit: весь каталог строится, в габарите, в бюджете сцены, мелочи стоят на полках.
sh Tests/Furniture/run.sh

# «Вау»‑эффекты: кривые, очередь появления, морф контура скана, галочки углов, падение предмета (WowMath).
swiftc -swift-version 5 -O "$CORE/WowMath.swift" Tests/Wow/main.swift -o "$OUT/markaryan-wow-tests"
"$OUT/markaryan-wow-tests"

# Бюджет на экране блокировки: сравнение с бюджетом, задачи на сегодня и ближайшая, модель карточки.
swiftc -swift-version 5 -O "$CORE/BudgetActivityAttributes.swift" Tests/BudgetActivity/main.swift -o "$OUT/markaryan-budget-activity-tests"
"$OUT/markaryan-budget-activity-tests"
# История кредитов и архив «Оплаченные»: ответ сервера, статусы, фильтры, дни, итоги, «Открыть» → файл или архив.
swiftc -swift-version 5 -O "$CORE/AIActionLog.swift" "$CORE/AIWork.swift" "$CORE/CreditsHistory.swift" "$CORE/StoreFiles.swift" "$CORE/PaidArchive.swift" Tests/Credits/Stubs.swift Tests/CreditsHistory/main.swift -o "$OUT/markaryan-credits-history-tests"
"$OUT/markaryan-credits-history-tests"
# Кредиты: ответ нынешнего и прежнего сервера, цены функций словами, наборы и пакет сметы, «перед запуском ИИ», подарок,
# согласие на платные вопросы Нике, запуск (потолок цены, ключ повтора, комната) и переводы всех этих слов.
swiftc -swift-version 5 -O "$CORE/AIWork.swift" "$CORE/AIPrices.swift" "$CORE/AILaunch.swift" "$CORE/BillingModel.swift" "$CORE/CreditOffers.swift" "$CORE/StoreOffers.swift" "$CORE/NikaPay.swift" "$CORE/ServerAccount.swift" Tests/Credits/Stubs.swift Tests/Credits/main.swift -o "$OUT/markaryan-credits-tests"
"$OUT/markaryan-credits-tests"
# Вход по номеру и почте: что набрали и вставили, отказы сервера, объекты аккаунта на нескольких телефонах.
swiftc -swift-version 5 -O "$CORE/SignIn.swift" "$CORE/PhoneCountries.swift" "$CORE/AccountObjects.swift" Tests/Credits/Stubs.swift Tests/SignIn/main.swift -o "$OUT/markaryan-sign-in-tests"
"$OUT/markaryan-sign-in-tests"
# Первый запуск: кому показать знакомство, что советовать на этом iPhone, код приглашения, экскурсия, уведомления и тихие часы,
# частые вопросы «Помощи», имена в архиве «Выгрузить всё».
swiftc -swift-version 5 -O "$CORE/FirstRun.swift" "$CORE/OnboardingGoal.swift" "$CORE/AIWork.swift" "$CORE/AppTour.swift" "$CORE/NotifyPrefs.swift" "$CORE/AccountArchive.swift" "$CORE/DataFacts.swift" "$CORE/HelpContent.swift" "$CORE/UserName.swift" Tests/Credits/Stubs.swift Tests/FirstRun/main.swift -o "$OUT/markaryan-first-run-tests"
"$OUT/markaryan-first-run-tests"
# «Подписки и кредиты»: загрузка → загружено или «не удалось» с «Повторить», встроенный список ID, итог «Восстановить покупки».
swiftc -swift-version 5 -O "$CORE/StoreOffers.swift" Tests/StoreOffers/main.swift -o "$OUT/markaryan-store-offers-tests"
"$OUT/markaryan-store-offers-tests"
# «Что делал ИИ»: журнал действий помощника на устройстве — порядок, 90 дней / 500 строк, отмена, файл, удаление.
swiftc -swift-version 5 -O "$CORE/StoreFiles.swift" "$CORE/AIActionLog.swift" Tests/AIActionLog/main.swift -o "$OUT/markaryan-ai-action-log-tests"
"$OUT/markaryan-ai-action-log-tests"
# Голос Ники: реплика одним запросом и одним куском, только голос помощника, прежние готовые фразы не звучат после смены
# метки, обрыв связи — тот же звук продолжается, оборванная фраза не сходит за целую. Плеер, AVFoundation, Combine и CryptoKit
# — заглушки: из копии файла убираем их import; из AssistantBrain.swift нужна только нарезка речи.
mkdir -p "$OUT/voice"
sed -e '/^import AVFoundation$/d' -e '/^import CryptoKit$/d' -e '/^import Combine$/d' "$CORE/HumanVoice.swift" > "$OUT/voice/HumanVoice.swift"
{ echo 'import Foundation'; awk '/^enum SpeechChunker /,/^}/' "$CORE/AssistantBrain.swift"; } > "$OUT/voice/SpeechChunker.swift"
swiftc -swift-version 5 "$OUT/voice/HumanVoice.swift" "$OUT/voice/SpeechChunker.swift" Tests/HumanVoice/Stubs.swift Tests/HumanVoice/main.swift -o "$OUT/markaryan-voice-tests"
"$OUT/markaryan-voice-tests"
# Звук голоса: mp3 из сети любыми кусками → кадры, одна громкость, когда начинать и ждать.
swiftc -swift-version 5 -O "$CORE/SpeechAudio.swift" Tests/SpeechAudio/main.swift -o "$OUT/markaryan-speech-audio-tests"
"$OUT/markaryan-speech-audio-tests"
# Плеер голоса на поддельном движке с ручными часами: заминки сети, наушники посреди фразы, перебивание, паузы — ничего не
# теряется и не повторяется.
mkdir -p "$OUT/speech-player"
sed -e '/^import AVFoundation$/d' "$CORE/SpeechPlayer.swift" > "$OUT/speech-player/SpeechPlayer.swift"
swiftc -swift-version 5 -O "$CORE/SpeechAudio.swift" "$OUT/speech-player/SpeechPlayer.swift" Tests/SpeechPlayer/Fake.swift Tests/SpeechPlayer/main.swift -o "$OUT/markaryan-speech-player-tests"
"$OUT/markaryan-speech-player-tests"
# Тот же плеер с настоящей AVFoundation (движок считает звук в память) — только на Mac.
if [ "$(uname)" = Darwin ]; then
  swiftc -swift-version 5 -O "$CORE/SpeechAudio.swift" "$CORE/SpeechPlayer.swift" Tests/SpeechEngine/main.swift -o "$OUT/markaryan-speech-engine-tests"
  "$OUT/markaryan-speech-engine-tests"
fi
# Кто держит звук телефона: режим звонка один, чужой экран его не глушит, диктовка берёт на время, закрытие не держит экран.
mkdir -p "$OUT/voice-session"
sed -e '/^import AVFoundation$/d' "$CORE/VoiceSession.swift" > "$OUT/voice-session/VoiceSession.swift"
swiftc -swift-version 5 -O "$OUT/voice-session/VoiceSession.swift" Tests/VoiceSession/Fake.swift Tests/VoiceSession/main.swift -o "$OUT/markaryan-voice-session-tests"
"$OUT/markaryan-voice-session-tests"
# Слух Ники на поддельном микрофоне: включили и сразу закрыли — микрофон не остаётся; шум не перебивает, слово перебивает;
# фраза с паузой склеена; эхо её слов — не человек; наушники, звонок, диктовка. И разговор целиком — вместе с настоящей
# таблицей видов: «Слушаю» написано, только когда микрофон правда слушает.
mkdir -p "$OUT/nika-ear"
for file in NikaEar VoiceSession; do
  sed -E '/^import (AVFoundation|Speech|Network|UIKit)$/d' "$CORE/$file.swift" > "$OUT/nika-ear/$file.swift"
done
{ echo 'import Foundation'; awk '/^enum AssistantPhraseEnd /,/^}/' "$CORE/AssistantBrain.swift"; } > "$OUT/nika-ear/PhraseEnd.swift"
awk '/^extension AppGuide/{exit} {print}' "$CORE/NikaCall.swift" > "$OUT/nika-ear/NikaCall.swift"
swiftc -swift-version 5 "$OUT/nika-ear/NikaEar.swift" "$OUT/nika-ear/VoiceSession.swift" "$OUT/nika-ear/PhraseEnd.swift" "$OUT/nika-ear/NikaCall.swift" "$CORE/NikaWish.swift" "$CORE/NikaStage.swift" Tests/NikaEar/Fake.swift Tests/NikaEar/Talk.swift Tests/NikaEar/main.swift -o "$OUT/markaryan-nika-ear-tests"
"$OUT/markaryan-nika-ear-tests"
# Согласие на обработку нейросетью: какие запросы его требуют, одно окно на все ждущие, «Не сейчас», отзыв, версия.
swiftc -swift-version 5 -O "$CORE/AIConsent.swift" Tests/AIConsent/main.swift -o "$OUT/markaryan-ai-consent-tests"
"$OUT/markaryan-ai-consent-tests"
# Долгие рендеры ИИ: срок по активному времени, повторы и возврат из фона, ключ задачи ↔ плашка, ход по этапам (RenderPolicy).
swiftc -swift-version 5 -O "$CORE/RenderPolicy.swift" "$CORE/RenderRecipe.swift" "$CORE/RenderVerifier.swift" "$CORE/PerfLog.swift" Tests/Render/main.swift -o "$OUT/markaryan-render-tests"
"$OUT/markaryan-render-tests"
echo "== HouseStack (whole house: floors, stairs) =="
swiftc -swift-version 5 -O \
  Markaryan/Core/FloorPlan.swift Markaryan/Core/PlanFeatures.swift Markaryan/Core/PlanGeometry.swift Markaryan/Core/DesignProposal.swift Markaryan/Core/RoomKind.swift \
  Markaryan/Core/LayoutCheck.swift Markaryan/Core/PlanWalls.swift Markaryan/Core/Apartment.swift Markaryan/Core/FurnitureEditor.swift \
  Markaryan/Core/WallBody.swift Markaryan/Core/PlanEditor.swift Markaryan/Core/Walkthrough.swift Markaryan/Core/RoomMaterials.swift \
  Markaryan/Core/Calculator.swift Markaryan/Core/TileLayout.swift Markaryan/Core/StudioPriceBook.swift Markaryan/Core/DemoVilla.swift \
  Markaryan/Core/HouseStack.swift Tests/HouseStack/main.swift -o "$OUT/markaryan-housestack-tests"
"$OUT/markaryan-housestack-tests"
echo "== Capture (Live 360 capture points, cube stitch) =="
swiftc -swift-version 5 -O \
  Markaryan/Core/FloorPlan.swift Markaryan/Core/PlanFeatures.swift Markaryan/Core/PlanGeometry.swift Markaryan/Core/DesignProposal.swift Markaryan/Core/RoomKind.swift \
  Markaryan/Core/LayoutCheck.swift Markaryan/Core/PlanWalls.swift Markaryan/Core/Apartment.swift Markaryan/Core/FurnitureEditor.swift \
  Markaryan/Core/WallBody.swift Markaryan/Core/PlanEditor.swift Markaryan/Core/Walkthrough.swift Markaryan/Core/RoomMaterials.swift \
  Markaryan/Core/Calculator.swift Markaryan/Core/TileLayout.swift Markaryan/Core/StudioPriceBook.swift Markaryan/Core/DemoVilla.swift \
  Markaryan/Core/HouseStack.swift Markaryan/Core/WalkSite.swift Markaryan/Core/CapturePoints.swift Markaryan/Core/CubeStitch.swift \
  Tests/Capture/main.swift -o "$OUT/markaryan-capture-tests"
"$OUT/markaryan-capture-tests"
echo "== Cine (keyframes along the real tour) =="
swiftc -swift-version 5 -O "$CORE/FloorPlan.swift" "$CORE/PlanFeatures.swift" "$CORE/PlanGeometry.swift" "$CORE/DesignProposal.swift" "$CORE/RoomKind.swift" "$CORE/LayoutCheck.swift" "$CORE/PlanWalls.swift" "$CORE/Walkthrough.swift" "$CORE/WalkSite.swift" "$CORE/CinePath.swift" Tests/Cine/main.swift -o "$OUT/markaryan-cine-tests"
"$OUT/markaryan-cine-tests"
# Связь вернулась: одно событие на обрыв, мигание в лифте не в счёт (AppNetwork).
swiftc -swift-version 5 -O "$CORE/AppNetwork.swift" Tests/AppNetwork/main.swift -o "$OUT/markaryan-app-network-tests"
"$OUT/markaryan-app-network-tests"
# Удаление: что принадлежит объекту, оплаченное — в «Оплаченные», журнал «кто что сделал», скрытые сканы, сводка подтверждения.
# shellcheck disable=SC2086
swiftc -swift-version 5 -O $CREDIT_FILES "$CORE/ObjectTrash.swift" "$CORE/PhoneSpace.swift" Tests/DataDeletion/main.swift -o "$OUT/markaryan-data-deletion-tests"
"$OUT/markaryan-data-deletion-tests"
# Корзина отмены: удалённое уходит сразу и возвращается по «Отменить»; вышло время — оплаченное в «Оплаченных» (UndoTrash).
# shellcheck disable=SC2086
swiftc -swift-version 5 -O $CREDIT_FILES "$CORE/UndoTrash.swift" Tests/UndoTrash/main.swift -o "$OUT/markaryan-undo-trash-tests"
"$OUT/markaryan-undo-trash-tests"
# Сообщения об ошибках (вид, кнопки, слова, стопка — сами не исчезают) и плашка «Удалено · Отменить» (AppNotice, AppToast).
swiftc -swift-version 5 -O "$CORE/AppNotice.swift" "$CORE/AppToast.swift" Tests/Notices/main.swift -o "$OUT/markaryan-notices-tests"
"$OUT/markaryan-notices-tests"

# Адрес результата: из номера задачи и уведомления, ссылка туда и обратно, полка готового переживает перезапуск.
swiftc -swift-version 5 -O "$CORE/ResultAddress.swift" Tests/ResultAddress/main.swift -o "$OUT/markaryan-result-address-tests"
"$OUT/markaryan-result-address-tests"

# Оплаченный ответ ИИ не теряется: приложение закрыли, связь оборвалась, повтор — без второй оплаты; слова ожидания ИИ.
swiftc -swift-version 5 -O "$CORE/AIWait.swift" "$CORE/PaidAnswers.swift" "$CORE/FrameKeys.swift" Tests/PaidAnswers/main.swift -o "$OUT/markaryan-paid-answers-tests"
"$OUT/markaryan-paid-answers-tests"
swiftc -swift-version 5 -O "$CORE/AIWait.swift" Tests/AIWait/main.swift -o "$OUT/markaryan-ai-wait-tests"
"$OUT/markaryan-ai-wait-tests"

# Место шара Ники и плашек: шар не стоит на закреплённых кнопках, «Удалено · Отменить» — над шаром.
swiftc -swift-version 5 -O "$CORE/OrbPlacement.swift" Tests/OrbPlacement/main.swift -o "$OUT/markaryan-orb-placement-tests"
"$OUT/markaryan-orb-placement-tests"
# Кнопки в ряд по длине подписи, название в шапке, высота листа по содержимому (ButtonRow).
swiftc -swift-version 5 -O "$CORE/ButtonRow.swift" Tests/ButtonRow/main.swift -o "$OUT/markaryan-button-row-tests"
"$OUT/markaryan-button-row-tests"
# Дом из сканов комнат: комнаты по дверям и стенам, этажи, контур, фасад, крыша, скан с улицы (HouseAssembly).
swiftc -swift-version 5 -O "$CORE/FloorPlan.swift" "$CORE/PlanFeatures.swift" "$CORE/PlanGeometry.swift" "$CORE/DesignProposal.swift" "$CORE/RoomKind.swift" "$CORE/LayoutCheck.swift" "$CORE/PlanWalls.swift" "$CORE/Apartment.swift" "$CORE/FurnitureEditor.swift" "$CORE/WallBody.swift" "$CORE/PlanEditor.swift" "$CORE/Walkthrough.swift" "$CORE/RoomMaterials.swift" "$CORE/Calculator.swift" "$CORE/TileLayout.swift" "$CORE/StudioPriceBook.swift" "$CORE/DemoVilla.swift" "$CORE/Parcel.swift" "$CORE/HouseResult.swift" "$CORE/HouseTwin.swift" "$CORE/HouseAssembly.swift" "$CORE/HouseRooms.swift" Tests/HouseAssembly/main.swift -o "$OUT/markaryan-houseassembly-tests"
"$OUT/markaryan-houseassembly-tests"
# Вся квартира: комнаты, снятые по одной, встают сами; пустое место между ними — забытая комната.
swiftc -swift-version 5 -O "$CORE/FloorPlan.swift" "$CORE/PlanFeatures.swift" "$CORE/PlanGeometry.swift" "$CORE/DesignProposal.swift" "$CORE/RoomKind.swift" "$CORE/LayoutCheck.swift" "$CORE/PlanWalls.swift" "$CORE/Apartment.swift" "$CORE/FurnitureEditor.swift" "$CORE/WallBody.swift" "$CORE/PlanEditor.swift" "$CORE/Walkthrough.swift" "$CORE/RoomMaterials.swift" "$CORE/Calculator.swift" "$CORE/TileLayout.swift" "$CORE/StudioPriceBook.swift" "$CORE/DemoVilla.swift" "$CORE/Parcel.swift" "$CORE/HouseResult.swift" "$CORE/HouseTwin.swift" "$CORE/HouseAssembly.swift" "$CORE/FlatPuzzle.swift" Tests/FlatPuzzle/main.swift -o "$OUT/markaryan-flat-puzzle-tests"
"$OUT/markaryan-flat-puzzle-tests"
# «План по фото»: линии на снимке, непонятные цифры, несколько листов — этажи одного дома.
swiftc -swift-version 5 -O "$CORE/FloorPlan.swift" "$CORE/PlanFeatures.swift" "$CORE/PlanGeometry.swift" "$CORE/DesignProposal.swift" "$CORE/RoomKind.swift" "$CORE/LayoutCheck.swift" "$CORE/PlanWalls.swift" "$CORE/Apartment.swift" "$CORE/FurnitureEditor.swift" "$CORE/WallBody.swift" "$CORE/PlanEditor.swift" "$CORE/Walkthrough.swift" "$CORE/RoomMaterials.swift" "$CORE/Calculator.swift" "$CORE/TileLayout.swift" "$CORE/StudioPriceBook.swift" "$CORE/DemoVilla.swift" "$CORE/Parcel.swift" "$CORE/HouseResult.swift" "$CORE/HouseTwin.swift" "$CORE/HouseAssembly.swift" "$CORE/PlanReading.swift" Tests/PlanReading/main.swift -o "$OUT/markaryan-plan-reading-tests"
"$OUT/markaryan-plan-reading-tests"
# Правила 3D‑студии: сколько видно сообщение, угол обзора у глаз, кадр рендера, мебель на плане, какой дом «Снаружи».
swiftc -swift-version 5 -O "$CORE/StudioRules.swift" Tests/StudioRules/main.swift -o "$OUT/markaryan-studiorules-tests"
"$OUT/markaryan-studiorules-tests"

# Дизайн: студия (качество 3D, место предмета), фото, ролик и прогулка — правила без экрана.
swiftc -swift-version 5 -O $PLAN_FILES "$CORE/SceneQuality.swift" "$CORE/PlacementHint.swift" "$CORE/WallPlanes.swift" "$CORE/FinishNeeds.swift" "$CORE/PhotoAlive.swift" "$CORE/ReelMusic.swift" "$CORE/StudioPriceBook.swift" "$CORE/DesignStyles.swift" "$CORE/StyleQuote.swift" "$CORE/PhotoThings.swift" "$CORE/PhotoWish.swift" "$CORE/Walkthrough.swift" "$CORE/WalkGaze.swift" "$CORE/WalkPeople.swift" Tests/Dizain/main.swift -o "$OUT/markaryan-dizain-tests"
"$OUT/markaryan-dizain-tests"

# «Внутри» в студии: где встать, чтобы видеть комнату, а не стену.
swiftc -swift-version 5 -O "$CORE/StudioRules.swift" "$CORE/StudioStand.swift" Tests/StudioStand/main.swift -o "$OUT/markaryan-studiostand-tests"
"$OUT/markaryan-studiostand-tests"

# Готовое ИИ на диске: проверка сметы мастера (по 40 строк, самые дорогие первыми; против своей сметы), счёт по фото, размеры, цены материалов
# комнаты; старые записи, черновики, повтор с тем же ключом, архив. Строки рынка (название, вилка цен, ссылки) описаны рядом
# с экраном сметы — берём только их, без самого экрана.
sed -n '/^struct MarketEstimateSource/,/^\/\/\/ What goes to the price search/p' Markaryan/Views/MarketEstimateView.swift > "$OUT/MarketEstimateRows.swift"
SAVED_FILES="$CORE/Calculator.swift $CREDIT_FILES $CORE/SavedResults.swift $CORE/FoundPrices.swift $CORE/QuoteCheck.swift $CORE/QuoteCompare.swift $CORE/PhotoCount.swift $CORE/Waybill.swift"
# shellcheck disable=SC2086
swiftc -swift-version 5 -O $SAVED_FILES "$OUT/MarketEstimateRows.swift" Tests/SavedResults/main.swift -o "$OUT/markaryan-saved-results-tests"
"$OUT/markaryan-saved-results-tests"
# «Фото и файлы» и «Мои файлы» одним списком: кто чей, одна картинка — один раз, полки, поиск, удаление с копиями.
# shellcheck disable=SC2086
swiftc -swift-version 5 -O $SAVED_FILES "$CORE/FilesLibrary.swift" "$OUT/MarketEstimateRows.swift" Tests/FilesLibrary/main.swift -o "$OUT/markaryan-files-library-tests"
"$OUT/markaryan-files-library-tests"
# То же от нажатия до записи на диске: счёт по фото, проверка сметы, цены и размеры против сервера, который считает списания и
# обрывает связь, — второй раз за то же не платят, удалённое не возвращается. Экран — заглушки: из копий файлов убираем import.
for name in "PhotoCount+App" "SavedResults+App"; do
  sed -e 's/^import SwiftUI$/import Foundation/' -e '/^import UIKit$/d' -e '/^import PDFKit$/d' "$CORE/$name.swift" > "$OUT/Paid$name.swift"
done
# shellcheck disable=SC2086
swiftc -swift-version 5 -O $SAVED_FILES "$CORE/FilesLibrary.swift" "$OUT/MarketEstimateRows.swift" "$OUT/PaidPhotoCount+App.swift" "$OUT/PaidSavedResults+App.swift" Tests/PaidWork/Stubs.swift Tests/PaidWork/main.swift -o "$OUT/markaryan-paid-work-tests"
"$OUT/markaryan-paid-work-tests"
# Комната по фото: окна и двери от ИИ — на своих стенах, стены считаются без них, стиль из «Дизайна по фото» — вариантом комнаты.
# Calculator.swift есть в обоих списках: из второго берём всё после него.
# shellcheck disable=SC2086
swiftc -swift-version 5 -O $PLAN_FILES ${SAVED_FILES#* } "$CORE/DesignStyles.swift" "$CORE/ProjectKind.swift" "$CORE/MaketMeasureCore.swift" "$CORE/RoomMeasure.swift" "$CORE/PhotoRoom.swift" "$OUT/MarketEstimateRows.swift" Tests/PhotoRoom/main.swift -o "$OUT/markaryan-photo-room-tests"
"$OUT/markaryan-photo-room-tests"
# Управление видом студии: орбита, щипок к точке, «резинка», пол и стены, инерция, кадр, 2D‑холст (CameraRigMath).
swiftc -swift-version 5 -O "$CORE/CameraRigMath.swift" Tests/CameraRig/main.swift -o "$OUT/markaryan-camerarig-tests"
"$OUT/markaryan-camerarig-tests"
# Квартира или дом: распознавание типа объекта, вид из окна по этажу, чтение старых сохранений (ProjectKind).
# shellcheck disable=SC2086
swiftc -swift-version 5 -O $PLAN_FILES "$CORE/ProjectKind.swift" Tests/ProjectKind/main.swift -o "$OUT/markaryan-projectkind-tests"
"$OUT/markaryan-projectkind-tests"
# Вид из окна квартиры: точки у окон, балкон и лоджия, панорама по этажу, солнце и поворот фона (WindowView).
# shellcheck disable=SC2086
swiftc -swift-version 5 -O $PLAN_FILES "$CORE/Walkthrough.swift" "$CORE/ProjectKind.swift" "$CORE/WindowView.swift" Tests/Window/main.swift -o "$OUT/markaryan-window-tests"
"$OUT/markaryan-window-tests"
# Мастера и магазины: телефоны и ссылки, специальности по работам, книга контактов, запрос мастеру без цены рынка, ИНН, итог разговора (Craftsmen).
swiftc -swift-version 5 -O "$CORE/Craftsmen.swift" "$CORE/TroubleFinder.swift" Tests/Contacts/main.swift -o "$OUT/markaryan-contacts-tests"
"$OUT/markaryan-contacts-tests"
# Объект целиком: задачи со своим часом, журнал, команда и «Работы» двух участников, копия, шаблон и файл объекта; когда
# напомнить о задаче, запрос цен до отправки.
# shellcheck disable=SC2086
swiftc -swift-version 5 $PLAN_FILES $OBJECT_FILES "$CORE/TaskMoments.swift" "$CORE/TenderDraft.swift" Tests/Works/Stubs.swift Tests/WorksObject/main.swift -o "$OUT/markaryan-works-object-tests"
"$OUT/markaryan-works-object-tests"
"$OUT/markaryan-works-object-tests"
# Приёмка в мм: допуски СП, «в норме» как на сервере, пункты для рейтинга подрядчика, мм и дюймы.
swiftc -swift-version 5 -O "$CORE/AcceptanceMeasure.swift" Tests/Acceptance/main.swift -o "$OUT/markaryan-acceptance-tests"
"$OUT/markaryan-acceptance-tests"
# «Работы и приёмка»: старые сохранения, проверка → замечание → акт → подписи, путь замечания, этапы объекта, «Ждёт вас»,
# график, скан после ремонта и слияние двух участников (Fixtures/works-284.json записан кодом прошлой версии).
swiftc -swift-version 5 -O "$CORE/FloorPlan.swift" "$CORE/PlanFeatures.swift" "$CORE/PlanGeometry.swift" "$CORE/DesignProposal.swift" "$CORE/RoomKind.swift" "$CORE/LayoutCheck.swift" "$CORE/PlanWalls.swift" "$CORE/AcceptanceMeasure.swift" "$CORE/ObjectWorks.swift" "$CORE/WorkContract.swift" "$CORE/RoomAcceptance.swift" "$CORE/RemarkFlow.swift" "$CORE/WorksPlan.swift" "$CORE/MasterFacts.swift" "$CORE/ScheduleShift.swift" "$CORE/Drying.swift" "$CORE/WorkWeather.swift" "$CORE/SitePlan.swift" "$CORE/CrewPulse.swift" "$CORE/ScheduleRush.swift" "$CORE/ObjectStages.swift" "$CORE/WorksWaiting.swift" "$CORE/WorksSync.swift" "$CORE/CrewLink.swift" "$CORE/BarcodeSession.swift" Tests/Works/Stubs.swift Tests/Works/main.swift -o "$OUT/markaryan-works-tests"
"$OUT/markaryan-works-tests"
# «Ссылка мастеру»: ответы из браузера — записями объекта ровно один раз, что видит мастер, два телефона. Тело ссылки
# пишет приложение, принимает и отвечает на него настоящий код сервера (server/src/crew.js).
swiftc -swift-version 5 -O "$CORE/FloorPlan.swift" "$CORE/PlanFeatures.swift" "$CORE/PlanGeometry.swift" "$CORE/DesignProposal.swift" "$CORE/RoomKind.swift" "$CORE/LayoutCheck.swift" "$CORE/PlanWalls.swift" "$CORE/AcceptanceMeasure.swift" "$CORE/ObjectWorks.swift" "$CORE/WorkContract.swift" "$CORE/RoomAcceptance.swift" "$CORE/RemarkFlow.swift" "$CORE/WorksPlan.swift" "$CORE/ObjectStages.swift" "$CORE/WorksWaiting.swift" "$CORE/WorksSync.swift" "$CORE/CrewLink.swift" "$CORE/BarcodeSession.swift" Tests/Works/Stubs.swift Tests/CrewLink/main.swift -o "$OUT/markaryan-crew-tests"
if command -v node >/dev/null 2>&1; then
  # NODE_ENV=test — сервер при загрузке не ходит в сеть; DATA_DIR — его файлы не попадают в репозиторий.
  "$OUT/markaryan-crew-tests" body "$OUT/markaryan-crew-body.json"
  NODE_ENV=test DATA_DIR="$OUT/markaryan-crew-server-data" node Tests/CrewLink/server-cases.mjs "$OUT/markaryan-crew-body.json" "$OUT/markaryan-crew-cases.json"
  "$OUT/markaryan-crew-tests" "$OUT/markaryan-crew-cases.json"
else
  echo "CrewLink: договор с сервером не проверен — нужен node"
  "$OUT/markaryan-crew-tests"
fi
# «3D‑модель ссылкой»: порядок отправки, повтор после обрыва без второй ссылки, прежний сервер, отмена, честные слова.
swiftc -swift-version 5 -O "$CORE/ModelLink.swift" Tests/ModelLink/main.swift -o "$OUT/markaryan-model-link-tests"
"$OUT/markaryan-model-link-tests"
# «Договор с мастером»: сумма словами, заполнение из сметы и графика, платежи и сроки, черновик → отправлен → подписан, связь с
# «Платежами», слияние двух телефонов, паспорта только на iPhone, текст документа на четырёх языках по каталогу приложения.
swiftc -swift-version 5 -O "$CORE/FloorPlan.swift" "$CORE/PlanFeatures.swift" "$CORE/PlanGeometry.swift" "$CORE/DesignProposal.swift" "$CORE/RoomKind.swift" "$CORE/LayoutCheck.swift" "$CORE/PlanWalls.swift" "$CORE/AcceptanceMeasure.swift" "$CORE/ObjectWorks.swift" "$CORE/WorkContract.swift" "$CORE/RoomAcceptance.swift" "$CORE/RemarkFlow.swift" "$CORE/WorksPlan.swift" "$CORE/ObjectStages.swift" "$CORE/WorksWaiting.swift" "$CORE/WorksSync.swift" "$CORE/CrewLink.swift" "$CORE/AmountWords.swift" "$CORE/WorkContractText.swift" "$CORE/ContractCheck.swift" "$CORE/WorkContractFiles.swift" Tests/WorkContract/Stubs.swift Tests/WorkContract/main.swift -o "$OUT/markaryan-contract-tests"
"$OUT/markaryan-contract-tests"
# Комплект объекта и ссылка подрядчику: без бюджета, смет и итогов; мастеру — только своё; что обещано до создания кода.
swiftc -swift-version 5 -O "$CORE/ContractorKit.swift" "$CORE/ObjectAccess.swift" Tests/ContractorKit/main.swift -o "$OUT/markaryan-contractor-kit-tests"
"$OUT/markaryan-contractor-kit-tests"
# Оплаченные файлы IFC и STEP: «готовится → готов», файл остаётся в телефоне после правки плана (CADJobBook).
swiftc -swift-version 5 -O "$CORE/CADJobBook.swift" Tests/CADJobs/main.swift -o "$OUT/markaryan-cad-jobs-tests"
"$OUT/markaryan-cad-jobs-tests"
# «Кто видит объект»: люди и ссылки из ответов нового и прежнего сервера, отказы, очередь «Закроем, когда появится связь»,
# вход по коду без порчи чужого объекта.
swiftc -swift-version 5 -O "$CORE/ObjectPeople.swift" "$CORE/SharedObject.swift" "$CORE/AccessHistory.swift" Tests/ObjectPeople/Stubs.swift Tests/ObjectPeople/main.swift -o "$OUT/markaryan-object-people-tests"
"$OUT/markaryan-object-people-tests"
# Смета по документам без сети: вопросы до расчёта, архив проекта, лист строки, чтение документов, давальческое, проверка сметы, ГПР и риск неустойки, хранение настроек и черновика.
swiftc -swift-version 5 -O "$CORE/DocReading.swift" "$CORE/SupplySplit.swift" "$CORE/EstimateChecks.swift" "$CORE/ContractSchedule.swift" "$CORE/EstimateScope.swift" "$CORE/SmetaWorkspace.swift" "$CORE/DocDraft.swift" "$CORE/DocAsk.swift" Tests/Smeta/main.swift -o "$OUT/markaryan-smeta-tests"
"$OUT/markaryan-smeta-tests"
# Состав сметы: «в смете / опция / не надо», пересчёт итогов на устройстве, команда словами, книга Excel (.xlsx).
swiftc -swift-version 5 -O "$CORE/DocReading.swift" "$CORE/EstimateScope.swift" "$CORE/ScopeCommand.swift" "$CORE/XLSXWriter.swift" "$CORE/EstimateWorkbook.swift" Tests/Scope/main.swift -o "$OUT/markaryan-scope-tests"
"$OUT/markaryan-scope-tests"
# То же на моделях приложения (DocEstimateResult). Эталон пишет код сервера (server/src/smeta.js): та же смета без части
# позиций и в другом налоге — приложение должно прийти к тем же цифрам. Модели — из DocEstimate.swift без экранной части.
if command -v node >/dev/null 2>&1; then
  # NODE_ENV=test — сервер при загрузке не ходит в сеть за ценами моделей; DATA_DIR — его файлы не попадают в репозиторий.
  NODE_ENV=test DATA_DIR="$OUT/markaryan-scope-server-data" node Tests/ScopeDoc/server-cases.mjs server/src/smeta.js "$OUT/markaryan-scope-server-cases.json"
  { echo 'import Foundation'; awk '/^struct DocPrice/{f=1} /^struct DocJobStatus/{f=0} f' "$CORE/DocEstimate.swift"; } > "$OUT/MarkaryanDocModels.swift"
  swiftc -swift-version 5 -O "$CORE/Calculator.swift" "$CORE/DocReading.swift" "$CORE/EstimateScope.swift" "$CORE/ScopeCommand.swift" "$CORE/XLSXWriter.swift" "$CORE/EstimateWorkbook.swift" "$CORE/SupplySplit.swift" "$CORE/EstimateChecks.swift" "$CORE/ContractSchedule.swift" "$CORE/SmetaWorkspace.swift" "$CORE/EstimateScope+Doc.swift" "$CORE/EstimateOwn.swift" "$OUT/MarkaryanDocModels.swift" Tests/ScopeDoc/Stubs.swift Tests/ScopeDoc/main.swift -o "$OUT/markaryan-scopedoc-tests"
  "$OUT/markaryan-scopedoc-tests" "$OUT/markaryan-scope-server-cases.json"
else
  echo "ScopeDoc tests skipped: нужен node (эталон считает код сервера)"
fi
# Предложение заказчику: черновик переживает закрытый лист и пересчитанную смету, выданное меняют и выдают заново. Модели — без PDF и экранов.
{ echo 'import Foundation'; awk '/^struct DocPrice/{f=1} /^struct DocJobStatus/{f=0} f' "$CORE/DocEstimate.swift"; awk '/^struct ProposalProfile:/{f=1} /^final class ProposalProfileStore/{f=0} /^struct ProposalDetails:/{f=1} /^final class ProposalHistoryStore/{f=0} /^struct PaymentStage:/{f=1} /^enum PaymentPlan/{f=0} /^struct ProposalSchedule:/{f=1} /^enum RussianAmount/{f=0} /^struct ProposalEdits:/{f=1} /^enum ProposalCSV/{f=0} /^private extension String/{f=1} f' "$CORE/CommercialProposal.swift"; } > "$OUT/MarkaryanProposal.swift"
swiftc -swift-version 5 -O "$CORE/Calculator.swift" "$CORE/DocReading.swift" "$CORE/EstimateScope.swift" "$CORE/ScopeCommand.swift" "$CORE/XLSXWriter.swift" "$CORE/EstimateWorkbook.swift" "$CORE/SupplySplit.swift" "$CORE/EstimateChecks.swift" "$CORE/ContractSchedule.swift" "$CORE/SmetaWorkspace.swift" "$CORE/EstimateScope+Doc.swift" "$CORE/EstimateOwn.swift" "$CORE/ProposalDraft.swift" "$CORE/ProposalTiers.swift" "$OUT/MarkaryanProposal.swift" Tests/ScopeDoc/Stubs.swift Tests/Proposal/main.swift -o "$OUT/markaryan-proposal-tests"
"$OUT/markaryan-proposal-tests"
# Инженерные сети: трассы кабеля от щита по зонам, вода и канализация от стояка с уклонами, проверки по нормам РФ (MEP).
# shellcheck disable=SC2086
swiftc -swift-version 5 -O $PLAN_FILES "$CORE/ProjectKind.swift" "$CORE/MEPModel.swift" "$CORE/MEPElectric.swift" "$CORE/MEPChecks.swift" "$CORE/MEPPlumbing.swift" Tests/MEP/main.swift -o "$OUT/markaryan-mep-tests"
"$OUT/markaryan-mep-tests"
# Инженерные сети объекта: трассы по нормам между комнатами, щит и группы, зоны ванной, газ, вода от коллектора, отопление,
# вентиляция, проверка по нормам и спецификация (Engineering*); что уточнить, советы к замечаниям и «где сверлить» (GuideTests);
# «В смету» — та же сумма, что под схемой (EstimateTests).
# shellcheck disable=SC2086
swiftc -swift-version 5 -O $PLAN_FILES "$CORE/ProjectKind.swift" "$CORE/MEPModel.swift" "$CORE/MEPElectric.swift" "$CORE/MEPChecks.swift" "$CORE/MEPPlumbing.swift" "$CORE/EngineeringModel.swift" "$CORE/EngineeringBuilder.swift" "$CORE/EngineeringSystems.swift" "$CORE/PanelStrip.swift" "$CORE/EngineeringChecks.swift" "$CORE/EngineeringCodes.swift" "$CORE/EngineeringExport.swift" "$CORE/ScreenText.swift" "$CORE/EngineeringGuide.swift" "$CORE/EngineeringReview.swift" "$CORE/EngineeringMoney.swift" "$CORE/StudioPriceBook.swift" "$CORE/WallGuide.swift" "$CORE/DemoVilla.swift" "$CORE/Walkthrough.swift" Tests/Engineering/main.swift Tests/Engineering/GuideTests.swift Tests/Engineering/EstimateTests.swift -o "$OUT/markaryan-engineering-tests"
# Живая студия: дом и двор → живая сцена, слова сцены переведены, ответ ИИ с постройкой проверяется.
# shellcheck disable=SC2086
swiftc -swift-version 5 -O $PLAN_FILES "$CORE/ProjectKind.swift" "$CORE/MEPModel.swift" "$CORE/MEPElectric.swift" "$CORE/MEPChecks.swift" "$CORE/MEPPlumbing.swift" "$CORE/EngineeringModel.swift" "$CORE/EngineeringBuilder.swift" "$CORE/EngineeringSystems.swift" "$CORE/PanelStrip.swift" "$CORE/EngineeringChecks.swift" "$CORE/EngineeringCodes.swift" "$CORE/EngineeringExport.swift" "$CORE/ScreenText.swift" "$CORE/EngineeringGuide.swift" "$CORE/EngineeringReview.swift" "$CORE/EngineeringMoney.swift" "$CORE/StudioPriceBook.swift" "$CORE/WallGuide.swift" "$CORE/DemoVilla.swift" "$CORE/Walkthrough.swift" "$CORE/WalkSite.swift" "$CORE/LiveHouse.swift" Tests/LiveHouse/main.swift -o "$OUT/markaryan-livehouse-tests"
"$OUT/markaryan-livehouse-tests"
swiftc -swift-version 5 -O $PLAN_FILES "$CORE/ProjectKind.swift" "$CORE/MEPModel.swift" "$CORE/MEPElectric.swift" "$CORE/MEPChecks.swift" "$CORE/MEPPlumbing.swift" "$CORE/EngineeringModel.swift" "$CORE/EngineeringBuilder.swift" "$CORE/EngineeringSystems.swift" "$CORE/PanelStrip.swift" "$CORE/SocketAdvice.swift" "$CORE/LineLoad.swift" "$CORE/PanelPhoto.swift" "$CORE/EngineeringChecks.swift" "$CORE/EngineeringCodes.swift" "$CORE/EngineeringExport.swift" "$CORE/ScreenText.swift" "$CORE/EngineeringGuide.swift" "$CORE/EngineeringReview.swift" "$CORE/EngineeringMoney.swift" "$CORE/StudioPriceBook.swift" "$CORE/WallGuide.swift" "$CORE/DemoVilla.swift" "$CORE/Walkthrough.swift" Tests/Engineering/main.swift Tests/Engineering/GuideTests.swift Tests/Engineering/HomePowerTests.swift Tests/Engineering/EstimateTests.swift -o "$OUT/markaryan-engineering-tests"
"$OUT/markaryan-engineering-tests"
# «Спроси перед дрелью»: снимок стены на самой стене, обведённые провода, куда отступить — и ни одного «можно».
# shellcheck disable=SC2086
swiftc -swift-version 5 -O $PLAN_FILES "$CORE/ProjectKind.swift" "$CORE/MEPModel.swift" "$CORE/MEPElectric.swift" "$CORE/MEPChecks.swift" "$CORE/MEPPlumbing.swift" "$CORE/EngineeringModel.swift" "$CORE/EngineeringBuilder.swift" "$CORE/EngineeringSystems.swift" "$CORE/PanelStrip.swift" "$CORE/EngineeringChecks.swift" "$CORE/EngineeringCodes.swift" "$CORE/EngineeringExport.swift" "$CORE/ScreenText.swift" "$CORE/EngineeringGuide.swift" "$CORE/EngineeringReview.swift" "$CORE/EngineeringMoney.swift" "$CORE/StudioPriceBook.swift" "$CORE/WallGuide.swift" "$CORE/WallProbe.swift" Tests/WallProbe/main.swift -o "$OUT/markaryan-wall-probe-tests"
"$OUT/markaryan-wall-probe-tests"

# Сумма под схемой сетей = «Электрика» и «Сантехника» в «Сколько стоит ремонт».
# shellcheck disable=SC2086
swiftc -swift-version 5 -O $PLAN_FILES "$CORE/ProjectKind.swift" "$CORE/MEPModel.swift" "$CORE/MEPElectric.swift" "$CORE/MEPChecks.swift" "$CORE/MEPPlumbing.swift" "$CORE/EngineeringModel.swift" "$CORE/EngineeringBuilder.swift" "$CORE/EngineeringSystems.swift" "$CORE/EngineeringChecks.swift" "$CORE/EngineeringCodes.swift" "$CORE/EngineeringExport.swift" "$CORE/ScreenText.swift" "$CORE/EngineeringGuide.swift" "$CORE/EngineeringReview.swift" "$CORE/EngineeringMoney.swift" "$CORE/StudioPriceBook.swift" "$CORE/MoneyText.swift" "$CORE/RepairQuote.swift" "$CORE/WallGuide.swift" "$CORE/DemoVilla.swift" "$CORE/Walkthrough.swift" Tests/Engineering/RepairPrice/main.swift -o "$OUT/markaryan-engineering-price-tests"
"$OUT/markaryan-engineering-price-tests"

# «Дом» объекта: шесть этапов и готовность по‑честному, одно «Дальше», что с комнатой, макет с этажами, старые
# сохранения.
HOME_FILES="$CORE/MoneyText.swift $CORE/RepairPath.swift $CORE/FurnitureShop.swift $CORE/RoomDesigns.swift $CORE/RoomSteps.swift $CORE/RoomWorkState.swift $CORE/NextStep.swift $CORE/NextStep+Works.swift $CORE/ObjectStart.swift $CORE/MaketLayout.swift $CORE/RoomWalls.swift $CORE/RoomMaketFaces.swift $CORE/MaketScene.swift $CORE/AppPlaces.swift $CORE/AppCatalog.swift Tests/HomePath/Stubs.swift"
# shellcheck disable=SC2086
swiftc -swift-version 5 -O $PLAN_FILES $OBJECT_FILES $HOME_FILES Tests/HomePath/main.swift -o "$OUT/markaryan-home-path-tests"
# Дом с окнами на «Главной»: куда попал палец, как загорается свет и ходит огонёк, новости мастеров.
# shellcheck disable=SC2086
swiftc -swift-version 5 -O $PLAN_FILES $OBJECT_FILES $HOME_FILES "$CORE/HomeHouse.swift" Tests/HomeHouse/main.swift -o "$OUT/markaryan-home-house-tests"
"$OUT/markaryan-home-house-tests"

# «Добавить своё»: размеры, рамка на фото, ровный свет, стык без шва, доски вразбежку, цвет краски.
swiftc -swift-version 5 -O "$CORE/OwnTexture.swift" Tests/OwnTexture/main.swift -o "$OUT/markaryan-own-texture-tests"
"$OUT/markaryan-own-texture-tests"

# Excel и Word словами на телефоне: архив, распаковка, листы и таблицы, испорченные файлы.
swiftc -swift-version 5 -O "$CORE/SheetText.swift" Tests/SheetText/main.swift -o "$OUT/markaryan-sheet-text-tests"
"$OUT/markaryan-sheet-text-tests"

# Что видит Ника: загруженное, функция и её задание, надписи экрана — слова и пределы.
swiftc -swift-version 5 -O "$CORE/NikaSight.swift" Tests/NikaSight/main.swift -o "$OUT/markaryan-nika-sight-tests"
"$OUT/markaryan-nika-sight-tests"

# Башня сметы и линейка‑ползунок: проекция, порядок, куда нажали, деления.
swiftc -swift-version 5 -O "$CORE/CostTower.swift" Tests/CostTower/main.swift -o "$OUT/markaryan-cost-tower-tests"
"$OUT/markaryan-cost-tower-tests"

# Рисунок дома, навеса, ангара и забора по размерам.
swiftc -swift-version 5 -O "$CORE/BuildSketch.swift" "$CORE/HouseStages.swift" "$CORE/FenceLine.swift" Tests/BuildSketch/main.swift -o "$OUT/markaryan-build-sketch-tests"
"$OUT/markaryan-build-sketch-tests"

# «Сколько кубов в куче» без скана: откос, вал, кузов, яма, сверка с накладной — и то же тело, что считает скан.
swiftc -swift-version 5 -O "$CORE/Parcel.swift" "$CORE/HouseResult.swift" "$CORE/HouseTwin.swift" "$CORE/MeshMeasure.swift" "$CORE/PileCount.swift" "$CORE/PileLive.swift" "$CORE/Waybill.swift" "$CORE/ItemBox.swift" "$CORE/ScreenText.swift" "$CORE/SimilarGoods.swift" Tests/Pile/main.swift -o "$OUT/markaryan-pile-tests"
"$OUT/markaryan-pile-tests"

# «Кто что делал»: чужие правки после обмена — чьи, что именно и «Вернуть», пока запись не трогали.
swiftc -swift-version 5 $PLAN_FILES $OBJECT_FILES "$CORE/ObjectPeople.swift" "$CORE/SharedObject.swift" "$CORE/AccessHistory.swift" "$CORE/SharedChanges.swift" Tests/Works/Stubs.swift Tests/SharedChanges/main.swift -o "$OUT/markaryan-shared-changes-tests"
"$OUT/markaryan-shared-changes-tests"

# «Наклейка на щиток»: комнаты, снимки поровну, без лишних полей; ответ сервера.
swiftc -swift-version 5 "$CORE/WallPassport.swift" Tests/WallPassport/main.swift -o "$OUT/markaryan-wall-passport-tests"
"$OUT/markaryan-wall-passport-tests"

# Фото словами: без подписей — по тому, что телефон увидел, комнате, дню и работам графика.
swiftc -swift-version 5 -O "$CORE/PhotoFinder.swift" Tests/PhotoFinder/main.swift -o "$OUT/markaryan-photo-finder-tests"
"$OUT/markaryan-photo-finder-tests"

# Дневник: «кто обещал дверь?» — по основам слов, дни новые сверху.
{ echo 'import Foundation'; awk '/^struct DiaryEntry: /,/^}/' "$CORE/ProjectModels.swift"; } > "$OUT/MarkaryanDiaryEntry.swift"
swiftc -swift-version 5 -O "$OUT/MarkaryanDiaryEntry.swift" "$CORE/DiarySearch.swift" Tests/Diary/main.swift -o "$OUT/markaryan-diary-tests"
"$OUT/markaryan-diary-tests"

# Цены мастеров по‑честному: к дешёвой прибавлены работы, которые мастер не посчитал.
{ echo 'import Foundation'; for name in TenderLine TenderRating TenderBid Tender; do awk "/^struct $name: /,/^}/" "$CORE/Tenders.swift"; done; } > "$OUT/MarkaryanTender.swift"
swiftc -swift-version 5 -O "$OUT/MarkaryanTender.swift" "$CORE/TenderHonest.swift" "$CORE/TenderAsk.swift" Tests/TenderHonest/main.swift -o "$OUT/markaryan-tender-honest-tests"
"$OUT/markaryan-tender-honest-tests"
"$OUT/markaryan-home-path-tests"
# Напоминания: одна пересборка на всё приложение — перенос срока у второго участника, архив, копия, 64 места, перевод часов, фото
# дня и советы. Новости, пока приложение закрыто: ответ сервера, прежний сервер, повтор, мастера, запасное «наверное, готово».
NOTIFY_FILES="$CORE/DayReport.swift $CORE/MorningBrief.swift $CORE/ResultAddress.swift $CORE/NotifyPrefs.swift $CORE/TaskMoments.swift $CORE/ReminderPlan.swift $CORE/NikaTips.swift $CORE/NewsRules.swift"
NOTIFY_FILES="$CORE/ResultAddress.swift $CORE/NotifyPrefs.swift $CORE/TaskMoments.swift $CORE/ReminderPlan.swift $CORE/Leftovers.swift $CORE/MoneyForecast.swift $CORE/NikaTips.swift $CORE/NewsRules.swift"
NOTIFY_FILES="$CORE/ResultAddress.swift $CORE/NotifyPrefs.swift $CORE/TaskMoments.swift $CORE/ReminderPlan.swift $CORE/AmountWords.swift $CORE/WorkContractFiles.swift $CORE/WorkContractText.swift $CORE/NikaTips.swift $CORE/NewsRules.swift"
# shellcheck disable=SC2086
swiftc -swift-version 5 $PLAN_FILES $OBJECT_FILES $HOME_FILES $NOTIFY_FILES Tests/Reminders/main.swift -o "$OUT/markaryan-reminder-tests"
"$OUT/markaryan-reminder-tests"
# shellcheck disable=SC2086
swiftc -swift-version 5 $PLAN_FILES $OBJECT_FILES $HOME_FILES $NOTIFY_FILES Tests/News/main.swift -o "$OUT/markaryan-news-tests"
"$OUT/markaryan-news-tests"
# Поиск обычными словами и список всех функций: «сколько стоит ремонт», «чертёж», «приемка» без «ё», опечатки, языки, ролики.
# shellcheck disable=SC2086
swiftc -swift-version 5 -O $PLAN_FILES $OBJECT_FILES $HOME_FILES "$CORE/AIWork.swift" "$CORE/FirstRun.swift" "$CORE/AppCatalogPrices.swift" "$CORE/AppSearch.swift" "$CORE/FunctionAdvice.swift" Tests/Search/main.swift -o "$OUT/markaryan-search-tests"
"$OUT/markaryan-search-tests"
# Записи объекта: поиск по своему («Олегу», «чек Леруа») и перенос сделанного «Без объекта» в объект с «Отменить».
# shellcheck disable=SC2086
swiftc -swift-version 5 -O $PLAN_FILES $OBJECT_FILES $HOME_FILES "$CORE/AmountWords.swift" "$CORE/WorkContractText.swift" "$CORE/WorkContractFiles.swift" "$CORE/AppSearch.swift" "$CORE/LooseMove.swift" "$CORE/RecordSearch.swift" "$CORE/SearchBoard.swift" Tests/HomeRecords/main.swift -o "$OUT/markaryan-home-records-tests"
"$OUT/markaryan-home-records-tests"

# Чертежи как у архитектора: форматы, штампы, шрифт, оси, цепочки, отметки, масштабы, PDF и DXF (Tests/Drawings);
# список листов с обычными названиями, выбор комнаты, имена файлов и настройки оформления (ListTests).
. Tests/DrawingSamples/files.sh
# shellcheck disable=SC2086
swiftc -swift-version 5 -O $DRAWING_FILES "$CORE/DrawingRuler.swift" "$CORE/DrawingHandout.swift" Tests/Drawings/main.swift Tests/Drawings/ListTests.swift Tests/Drawings/RulerTests.swift -o "$OUT/markaryan-drawings-tests"
"$OUT/markaryan-drawings-tests"
# «Отправить» и «Документы»: кому → что уйдёт, мастерам без цен и бюджета, причина у серой плитки, остановка сборки,
# отчёт сообщением, что открывается на просмотр (SendKit, ObjectDocs).
# shellcheck disable=SC2086
swiftc -swift-version 5 -O $DRAWING_FILES "$CORE/EngineeringReview.swift" "$CORE/ContractorKit.swift" "$CORE/Craftsmen.swift" "$CORE/SendRecipient.swift" "$CORE/SendKit.swift" "$CORE/SendRunner.swift" "$CORE/ObjectReport.swift" "$CORE/ObjectDocs.swift" Tests/SendKit/main.swift -o "$OUT/markaryan-send-kit-tests"
"$OUT/markaryan-send-kit-tests"

# Обновление поверх прежней сборки: данные, которые записал код сборки 282 (образцы рядом с тестом), читаются без потерь,
# переносятся один раз, а непрочитанное не стирается. Типы из файлов с экранами достаёт models.py.
if command -v python3 >/dev/null 2>&1; then
  UPGRADE="$OUT/markaryan-upgrade"; mkdir -p "$UPGRADE"
  # shellcheck disable=SC2046
  python3 Tests/Upgrade/models.py Markaryan $(cat Tests/Upgrade/types.txt) > "$UPGRADE/Types.swift"
  python3 Tests/Upgrade/models.py --cases Markaryan > "$UPGRADE/Cases.swift"
  { echo 'import Foundation'; echo 'extension ProjectWorkspace {'; awk '/^    var isBlank: Bool \{/,/^    \}/' "$CORE/ObjectStart.swift"; echo '}'
    awk '/^extension ProjectWorkspace \{/,/^}/' "$CORE/AppStore+Works.swift"; } > "$UPGRADE/Moves.swift"
  UPGRADE_FILES=""; for f in SavedObjects FirstRun Craftsmen ContractorKit DocReading SupplySplit EstimateChecks ContractSchedule EstimateScope SmetaWorkspace PlanSketch Parcel HouseResult HouseTwin HouseAssembly Walkthrough WalkSite DemoVilla CapturePoints CinePath AsBuiltCheck PlanCleanup ColumnFinder RoomModel RoomModelBuilder ScanMirrors LidarMesher OwnEstimate; do UPGRADE_FILES="$UPGRADE_FILES $CORE/$f.swift"; done
  # shellcheck disable=SC2086
  swiftc -swift-version 5 -Onone $PLAN_FILES $OBJECT_FILES $CREDIT_FILES $UPGRADE_FILES "$UPGRADE/Types.swift" "$UPGRADE/Cases.swift" "$UPGRADE/Moves.swift" Tests/Upgrade/Stubs.swift Tests/Upgrade/Fill.swift Tests/Upgrade/main.swift -o "$OUT/markaryan-upgrade-tests"
  "$OUT/markaryan-upgrade-tests" Tests/Upgrade
fi
