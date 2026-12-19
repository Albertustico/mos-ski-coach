import MosFusion
import MosMap
import SwiftUI

/// Map with the licence line that the data sources require.
struct CreditedMap: View {
    @Environment(AppModel.self) private var model
    var track: [TrackPoint] = []
    var follow = false
    var fit = false
    var colour = TrackColour.edge
    var pins: [MapPin] = []
    var onPress: ((Double, Double) -> Void)?
    @State private var tilted = false

    var body: some View {
        MosMapView(track: track, tilted: tilted, follow: follow, fitTrack: fit, styleVersion: model.maps.version)
            .colour(colour)
            .pins(pins, onPress: onPress)
            .overlay(alignment: .topTrailing) {
                Button { tilted.toggle() } label: {
                    Text(tilted ? "2D" : "3D").font(MosFont.of(18, .bold))
                        .foregroundStyle(MosColor.text)
                        .frame(width: 64, height: 64)
                        .background(MosColor.card.opacity(0.9), in: Circle())
                }
                .padding(10)
                .accessibilityLabel(tilted ? "Karte flach zeigen" : "Karte neigen")
            }
            .overlay(alignment: .bottomTrailing) {
                Text(MosMapView.attribution)
                    .font(.system(size: 8))
                    .multilineTextAlignment(.trailing)
                    .foregroundStyle(MosColor.text.opacity(0.85))
                    .padding(4)
                    .background(MosColor.background.opacity(0.6))
                    .frame(maxWidth: 260, alignment: .trailing)
                    .allowsHitTesting(false)
            }
    }
}
