import MosCoachCore
import SwiftUI

/// The deletion asked for in the settings runs here, once per start and before the app model exists.
enum ErasureAtLaunch {
    /// Empty if nothing was asked for or everything is gone.
    static let failed: [String] = run()

    static func run() -> [String] {
        DataErasure().perform {
            if let id = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: id) }
        }
    }
}

/// In the settings, apart from the raw data and from single runs.
struct DeleteAllCard: View {
    @Environment(AppModel.self) private var model
    @State private var confirm = false
    @State private var waiting = false
    @State private var error = ""
    private let erasure = DataErasure()

    var body: some View {
        Card {
            Text("All Alto data").font(MosFont.of(18, .semibold))
            Text("Runs, raw data, day photos, notes, friends, the learning profile and all settings. Downloaded maps and your voice recordings stay. Your photo library, files you saved elsewhere and Apple Health are not touched.")
                .font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
            Button("Delete all Alto data", role: .destructive) { confirm = true }.buttonStyle(BigButtonStyle())
                .disabled(model.active || RawDataCleaner.shared.working)
            if model.active { Text("Not possible while recording.").font(MosFont.of(13)).foregroundStyle(MosColor.secondary) }
            if !error.isEmpty { Text(error).font(MosFont.of(13)).foregroundStyle(MosColor.warning) }
        }
        .confirmationDialog("Delete all Alto data for good? This cannot be undone. Ski days already in Apple Health stay there; remove them in the Health app.",
                            isPresented: $confirm, titleVisibility: .visible) {
            Button("Delete everything", role: .destructive) {
                guard !model.active else { return }
                do { try erasure.request(); error = ""; waiting = true } catch { self.error = error.localizedDescription }
            }
        }
        .onAppear { waiting = erasure.isRequested }
        .fullScreenCover(isPresented: $waiting) {
            VStack(spacing: 18) {
                Text("Close Alto to finish").font(MosFont.of(23, .bold))
                Text("Swipe Alto away in the app switcher and open it again. Your data is deleted as it starts. Do not record until then.")
                    .font(MosFont.of(15)).multilineTextAlignment(.center)
                Button("Keep my data") {
                    do { try erasure.cancel(); waiting = false } catch { self.error = error.localizedDescription }
                }.buttonStyle(BigButtonStyle())
                if !error.isEmpty { Text(error).font(MosFont.of(13)).foregroundStyle(MosColor.warning) }
            }
            .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity).background(MosColor.background)
        }
    }
}

/// Shown instead of the app as long as a requested deletion is not complete, so that old and new data never mix.
struct ErasureFailedView: View {
    @Binding var failed: [String]
    @State private var error = ""
    var body: some View {
        VStack(spacing: 18) {
            Text("Not everything was deleted").font(MosFont.of(23, .bold))
            Text("Left: \(failed.joined(separator: ", "))").font(MosFont.of(15)).multilineTextAlignment(.center)
            Button("Try again") { failed = ErasureAtLaunch.run() }.buttonStyle(BigButtonStyle(filled: true))
            Button("Open Alto and keep the rest") {
                do { try DataErasure().cancel(); failed = [] } catch { self.error = error.localizedDescription }
            }.buttonStyle(BigButtonStyle())
            Text("Deleting the app removes everything it has stored.").font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
            if !error.isEmpty { Text(error).font(MosFont.of(13)).foregroundStyle(MosColor.warning) }
        }
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity).background(MosColor.background)
    }
}
