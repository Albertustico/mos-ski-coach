import MosFusion
import MosMap
import MosMapCore
import SwiftUI

/// Map with its licence line.
struct CreditedMap: View {
    @Environment(AppModel.self) private var model
    var track: [TrackPoint] = []
    var follow = false
    var fit = false
    var colour = TrackColour.edge
    var turnPins: [MapPin] = []
    var cursor: ReplayPosition?
    var onTurn: ((String) -> Void)?
    @State private var tilted = false
    @AppStorage("lightMap") private var light = true

    var body: some View {
        MosMapView(track: track, tilted: tilted, follow: follow, fitTrack: fit, styleVersion: model.maps.version)
            .dayStyle(light).colour(colour).pins(turnPins).onSelection(onTurn).cursor(cursor)
            .overlay(alignment: .topTrailing) {
                Button { tilted.toggle() } label: {
                    Text(tilted ? "2D" : "3D").font(MosFont.of(14, .semibold)).foregroundStyle(MosColor.text)
                        .frame(width: 46, height: 46).floatingGlass(Circle())
                }
                .buttonStyle(.plain).padding(10)
                .accessibilityLabel(tilted ? "Show flat map" : "Tilt map")
            }
            .overlay(alignment: .bottomLeading) { MapCredit() }
    }
}
