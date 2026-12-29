import SwiftUI

// MARK: - «Что внутри стены»
// Комнаты, где есть фото до отделки и после: касание открывает лупу (RoomWallLens). Таких ещё нет — лупа на примере и что снять.

struct WallLensPlace: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openPlace) private var open
    @State private var chosen: Pair?

    private struct Pair: Identifiable {
        let id: UUID
        let room: String
        let opened: ProjectPhoto
        let now: ProjectPhoto
    }

    private var pairs: [Pair] {
        store.floorPlans.compactMap { plan in
            store.wallLens(plan.id).map { Pair(id: plan.id, room: plan.name.tr, opened: $0.open, now: $0.now) }
        }
    }

    var body: some View {
        Group { if pairs.isEmpty { sample } else { rooms(pairs) } }
            .pageTitle("Что внутри стены")
            .helperScreen("Что внутри стены")
            .fullScreenCover(item: $chosen) { pair in RoomWallLens(room: pair.room, opened: pair.opened, now: pair.now) }
    }

    private func rooms(_ list: [Pair]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Ведите лупой по стене: внутри круга — как было до отделки.").font(.body).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(list) { pair in
                    MaketPhotoRow(title: pair.room, note: String(format: "фото %@".tr, NextStep.day(pair.opened.date)), url: store.projectPhotoURL(pair.opened)) { chosen = pair }
                }
            }
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 92)
            .readableWidth()
        }
        .scrollIndicators(.hidden)
        .screenBackground()
    }

    /// Своих фото нет: лупа живая, под ней — что сделать.
    private var sample: some View {
        VStack(spacing: 0) {
            WallLensDemo(active: true, lowest: 0.84)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.hero, style: .continuous))
                .overlay(alignment: .topLeading) { MaketTag("Пример", kind: .photo).padding(14) }
            VStack(spacing: 8) {
                Text("Снимите стены до отделки").maketFont(28, .semibold, relativeTo: .title).tracking(-0.8).foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader)
                Text("Потом лупа покажет, где кабели и трубы").font(.body).foregroundStyle(Theme.muted)
            }
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 18)
        }
        .padding(.horizontal, 20).padding(.top, 8)
        .readableWidth(720)
        .screenBackground()
        .maketPinned {
            if let room = AppNavigator.shared.latestRoom {
                PrimaryButton(title: "Снять стену", icon: "camera") { open(.room(room, .photos)) }
            } else {
                PrimaryButton(title: "Сначала снять комнату", icon: "camera") { open(AppPlace(FirstRun.advised(.this))) }
            }
        }
    }
}

/// Комната строкой: снимок открытой стены, имя и день.
private struct MaketPhotoRow: View {
    let title: String
    let note: String
    let url: URL?
    let action: () -> Void

    var body: some View {
        Button { Haptics.tap(); action() } label: {
            HStack(spacing: 14) {
                Color.clear.frame(width: 84, height: 84)
                    .overlay { if let url { LocalThumbnail(url: url, maxPixel: 300) } else { Theme.panelRaised } }
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title).font(.title3.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(verbatim: note).font(.subheadline).foregroundStyle(Theme.muted)
                }
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.headline.weight(.semibold)).foregroundStyle(Theme.accent).accessibilityHidden(true)
            }
            .padding(12).softCard().contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
    }
}

// MARK: - Лупа на примере

/// Одна и та же комната «Дома в соснах» до отделки и после: лупа ходит сама, пока её не взяли пальцем.
struct WallLensDemo: View {
    let active: Bool
    var touched: () -> Void = {}
    /// До какой высоты лупу можно увести вниз: ниже — слова экрана.
    var lowest = 0.56
    /// Середина лупы — в долях сцены.
    @State private var spot = CGPoint(x: 0.34, y: 0.4)
    @State private var own = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { box in
            let side = min(box.size.width * 0.46, 260), at = CGPoint(x: spot.x * box.size.width, y: spot.y * box.size.height)
            ZStack {
                CarouselPhoto(name: "live-wall-done", maxPixel: 1400)
                CarouselPhoto(name: "live-wall", maxPixel: 1400).mask { Circle().frame(width: side, height: side).position(at) }
                Circle().strokeBorder(Theme.sceneAccent, lineWidth: 4).frame(width: side + 8, height: side + 8)
                    .shadow(color: Color.black.opacity(0.35), radius: 12)
                    .contentShape(Circle())
                    .position(at)
                    // Только сама лупа ловит палец: рядом экран листается.
                    .highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("wall")).onChanged { drag in
                        if !own { own = true; touched() }
                        spot = CGPoint(x: min(max(drag.location.x / box.size.width, 0.1), 0.9), y: min(max(drag.location.y / box.size.height, 0.16), lowest))
                    })
            }
            .coordinateSpace(name: "wall")
        }
        .task(id: active && !own) {
            guard active, !own, !reduceMotion else { return }
            let path = [CGPoint(x: 0.3, y: 0.34), CGPoint(x: 0.62, y: 0.42), CGPoint(x: 0.44, y: 0.52), CGPoint(x: 0.24, y: 0.46)]
            var step = 0
            while !Task.isCancelled {
                withAnimation(.easeInOut(duration: 1.7)) { spot = path[step % path.count] }
                step += 1
                try? await Task.sleep(for: .seconds(1.75))
            }
        }
        .accessibilityElement()
        .accessibilityLabel(Text("Лупа по стене"))
    }
}
