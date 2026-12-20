import MosFusion
import MosMap
import SwiftUI

struct RootView: View {
    @Environment(\.scenePhase) private var phase
    @Environment(AppModel.self) private var model
    @State private var tab = MainTab.piste

    var body: some View {
        Group {
            switch tab {
            case .piste: SkiView()
            case .runs: ActivityView()
            case .analysis: ProgramView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack(spacing: 6) {
                ForEach(MainTab.allCases, id: \.self) { item in
                    Button { tab = item } label: {
                        VStack(spacing: 4) {
                            Image(systemName: icon(item)).font(.system(size: 23,weight: .semibold))
                            Text(item.rawValue).font(MosFont.of(14,.bold))
                        }
                        .frame(maxWidth: .infinity, minHeight: 66)
                        .foregroundStyle(tab == item ? MosColor.text : MosColor.secondary)
                        .background(tab == item ? MosColor.text.opacity(0.10) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 18))
                        .contentShape(Rectangle())
                    }
                    .accessibilityAddTraits(tab == item ? .isSelected : [])
                }
            }.animation(.spring(response: 0.26, dampingFraction: 0.9), value: tab).padding(6).instrumentCard().padding(.horizontal,10)
        }
        .background(MosColor.background.ignoresSafeArea())
        .onChange(of: phase) { _, value in
            if value == .background { model.assistant.finish(cancel: true) }
        }
        #if DEBUG
        .onAppear {
            let d = UserDefaults.standard
            if d.string(forKey: "startTab") == "activity" { tab = .runs }
            if d.string(forKey: "startTab") == "analysis" { tab = .analysis }
            if d.bool(forKey: "startSession"), !model.active { model.toggleSession() }
        }
        #endif
    }

    private func icon(_ item: MainTab) -> String {
        switch item {
        case .piste: return "figure.skiing.downhill"
        case .runs: return "map.fill"
        case .analysis: return "headphones"
        }
    }
}

/// Map with the licence line that the data sources require.
struct CreditedMap: View {
    @Environment(AppModel.self) private var model
    var track: [TrackPoint] = []
    var follow = false
    var fit = false
    var colour = TrackColour.edge
    var turnPins: [MapPin] = []
    var onTurn: ((String) -> Void)?
    @State private var tilted = false

    var body: some View {
        MosMapView(track: track, tilted: tilted, follow: follow, fitTrack: fit, styleVersion: model.maps.version)
            .colour(colour).pins(turnPins).onSelection(onTurn)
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
