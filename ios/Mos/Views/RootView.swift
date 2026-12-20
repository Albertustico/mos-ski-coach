import MosFusion
import MosMap
import SwiftUI

struct RootView: View {
    enum Tab { case you, activity, ski, crew, coach }
    @Environment(AppModel.self) private var model
    @State private var tab = Tab.you

    var body: some View {
        Group {
            switch tab {
            case .you: HomeView()
            case .activity: ActivityView()
            case .ski: SkiView()
            case .crew: CrewView()
            case .coach: CoachView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom, spacing: 0) { bar }
        .background(MosColor.background.ignoresSafeArea())
        #if DEBUG
        .onAppear {
            // launch arguments of .github/workflows/simulator.yml
            let d = UserDefaults.standard
            switch d.string(forKey: "startTab") {
            case "activity": tab = .activity
            case "ski": tab = .ski
            case "crew": tab = .crew
            case "coach": tab = .coach
            default: break
            }
            if d.bool(forKey: "startSession"), !model.active { model.toggleSession() }
        }
        #endif
    }

    private var bar: some View {
        HStack(alignment: .bottom, spacing: 0) {
            item(.you, "You", "person.fill")
            item(.activity, "Activity", "chart.bar.fill")
            Button { tab = .ski } label: {
                VStack(spacing: 2) {
                    Image(systemName: "figure.skiing.downhill").font(.system(size: 30, weight: .bold))
                    Text("Ski").font(MosFont.of(13, .bold))
                }
                .foregroundStyle(MosColor.background)
                .frame(width: 84, height: 84)
                .background(model.active ? AnyShapeStyle(MosColor.coaching) : AnyShapeStyle(MosColor.mint), in: Circle())
            }
            .accessibilityLabel("Ski")
            item(.crew, "Crew", "person.3.fill")
            item(.coach, "Coach", "bubble.left.fill")
        }
        .padding(.horizontal, 6)
        .padding(.top, 6)
        .background(MosColor.card.ignoresSafeArea(edges: .bottom))
    }

    private func item(_ t: Tab, _ title: String, _ icon: String) -> some View {
        Button { tab = t } label: {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 22))
                Text(title).font(MosFont.of(12, .medium))
            }
            .foregroundStyle(tab == t ? MosColor.mint : MosColor.secondary)
            .frame(maxWidth: .infinity, minHeight: 68)
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(tab == t ? .isSelected : [])
    }
}

/// Map with the licence line that the data sources require.
struct CreditedMap: View {
    @Environment(AppModel.self) private var model
    var track: [TrackPoint] = []
    var follow = false
    var fit = false
    var colour = TrackColour.edge
    @State private var tilted = false

    var body: some View {
        MosMapView(track: track, tilted: tilted, follow: follow, fitTrack: fit, styleVersion: model.maps.version)
            .colour(colour)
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
