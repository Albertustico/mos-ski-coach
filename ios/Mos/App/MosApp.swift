import MosStore
import SwiftData
import SwiftUI

@main
struct MosApp: App {
    @State private var model = CoachDevice.model

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .modelContainer(model.store.container)
                .preferredColorScheme(.light)
                .tint(Color(hex:0x096CCA))
        }
    }
}
