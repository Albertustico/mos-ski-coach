import MosCoachCore
import MosStore
import SwiftUI
import UniformTypeIdentifiers

/// The move to another iPhone: one file out, and files in. Everything stays on the phones, Alto sends nothing.
struct DataTransferCard: View {
    @Environment(AppModel.self) private var model
    @State private var backup: URL?
    @State private var choosing = false
    @State private var working = ""
    @State private var found: Found?
    @State private var message = ""

    /// A file that was checked completely. Nothing has changed yet.
    private struct Found {
        let transfer: DataTransfer, new: Int, deleted: Int, replacing: Bool
    }

    var body: some View {
        Card {
            Text("Move to another iPhone").font(MosFont.of(18, .semibold))
            Text("The backup holds your runs with tracks and turns, notes, day photos, imported tracks, trophies, training and settings. Raw sensor data, maps, videos and voice recordings are not in it. It contains your location, so share it only with yourself.")
                .font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
            if let backup {
                ShareLink(item: backup) { Text("Share \(backup.lastPathComponent)") }.buttonStyle(BigButtonStyle(filled: true))
            }
            Button(backup == nil ? "Create backup" : "Create a new backup") { create() }.buttonStyle(BigButtonStyle()).disabled(busy)
            if let found { preview(found) } else {
                Button("Add data from another iPhone") { choosing = true }.buttonStyle(BigButtonStyle()).disabled(busy)
                Text("Choose the backup. From an older Alto choose both files at once: “Export journal” and “Data export”.")
                    .font(MosFont.of(13)).foregroundStyle(MosColor.secondary)
            }
            if !working.isEmpty { HStack { ProgressView(); Text(working).font(MosFont.of(14)) } }
            if working.isEmpty, let waits = model.transferWaits { Text(waits).font(MosFont.of(13)).foregroundStyle(MosColor.secondary) }
            if !message.isEmpty { Text(message).font(MosFont.of(14)) }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): check(urls)
            case .failure(let error): message = error.localizedDescription
            }
        }
        .fullScreenCover(isPresented: Binding(get: { model.settingsWait }, set: { _ in })) {
            VStack(spacing: 18) {
                Text("Close Alto to finish").font(MosFont.of(23, .bold))
                Text(message).font(MosFont.of(15)).multilineTextAlignment(.center)
                Text("Swipe Alto away in the app switcher and open it again. Your settings are taken over as it starts.")
                    .font(MosFont.of(15)).multilineTextAlignment(.center)
            }
            .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity).background(MosColor.background)
        }
    }

    private var busy: Bool { !working.isEmpty || model.transferWaits != nil }

    private func preview(_ f: Found) -> some View {
        let t = f.transfer, days = t.runs.map(\.start)
        return VStack(alignment: .leading, spacing: 9) {
            Text("In this file").font(MosFont.of(16, .bold))
            if let first = days.min(), let last = days.max() {
                Text("\(count(t.runs.count, "run")) from \(day(first)) to \(day(last)). \(f.new) \(f.new == 1 ? "is" : "are") new here.")
            }
            if t.complete < t.runs.count {
                Text("\(count(t.runs.count - t.complete, "run")) without track and turns. Add the journal export to get them.")
            }
            if f.deleted > 0 { Text("\(count(f.deleted, "run")) deleted on this iPhone \(f.deleted == 1 ? "stays" : "stay") deleted.") }
            if t.leftOut > 0 { Text("\(count(t.leftOut, "run")) deleted on the other iPhone \(t.leftOut == 1 ? "is" : "are") left out.") }
            if t.onlyInJournal + t.onlyInList > 0 {
                Text("The two files differ: \(count(t.onlyInJournal, "run")) only in the journal, \(count(t.onlyInList, "run")) only in the data export. If they are not from the same iPhone and day, cancel and export both again.")
            }
            if t.unclear > 0 { Text("\(count(t.unclear, "run")) of the data export \(t.unclear == 1 ? "fits" : "fit") only by time. Answers and notes of \(t.unclear == 1 ? "it" : "them") are not used.") }
            if t.isInUse { Text("This journal was not made with “Export journal”. The last runs may be missing.") }
            if t.unreadable > 0 { Text("\(count(t.unreadable, "record")) cannot be read and will be left out.") }
            if t.photos + t.tracks > 0 { Text("\(count(t.photos, "day photo")), \(count(t.tracks, "imported track")).") }
            if !t.hasSettings {
                Text("No settings, training levels or trophies: this kind of file does not hold them.")
            } else if f.replacing {
                Text("This iPhone has no other runs, so its settings are replaced by those in the file.")
            } else {
                Text("This iPhone has runs of its own, so its settings stay. Only what is missing here is added.")
            }
            Text("Runs that are already here keep everything that can be read. Sensors have to be paired again.").foregroundStyle(MosColor.secondary)
            Button("Add to this iPhone") { take(f.transfer) }.buttonStyle(BigButtonStyle(filled: true)).disabled(busy)
            Button("Cancel") { forget() }.buttonStyle(BigButtonStyle()).disabled(!working.isEmpty)
        }.font(MosFont.of(14))
    }
    private func day(_ d: Date) -> String { d.formatted(.dateTime.day().month(.abbreviated).year().locale(Locale(identifier: "en_GB"))) }
    private func count(_ n: Int, _ one: String) -> String { "\(n) \(one)\(n == 1 ? "" : "s")" }

    private func create() {
        working = "Creating the backup"
        message = ""
        Task {
            do { let made = try await model.backup(); backup = made.file; message = made.missing } catch { backup = nil; message = "The backup could not be made. \(error.localizedDescription)" }
            working = ""
        }
    }

    private func check(_ urls: [URL]) {
        working = "Checking the file"
        message = ""
        Task {
            do {
                let transfer = try await Task.detached {
                    // the original stays untouched, and it can disappear while Alto reads
                    try DataTransfer(urls.map { url in
                        let access = url.startAccessingSecurityScopedResource()
                        defer { if access { url.stopAccessingSecurityScopedResource() } }
                        return try ExportFiles.shared.copy(url, stem: "transfer", kind: .transfer)
                    })
                }.value
                let c = try model.store.compare(transfer)
                found = Found(transfer: transfer, new: c.new, deleted: c.deleted, replacing: c.replacing)
            } catch {
                message = error.localizedDescription
                forget()
            }
            working = ""
        }
    }

    private func take(_ t: DataTransfer) {
        working = "Adding the runs"
        Task {
            do { message = try await model.take(t) { working = "\($0) of \(t.runs.count) runs" } } catch { message = error.localizedDescription }
            forget()
            working = ""
        }
    }

    private func forget() {
        found = nil
        try? ExportFiles.shared.removeAll([.transfer])
    }
}
