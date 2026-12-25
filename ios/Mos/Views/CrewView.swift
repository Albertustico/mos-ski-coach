import MosCoachCore
import MosFusion
import SwiftUI
import UniformTypeIdentifiers

/// Local ranking. Friends exchange a small JSON file over AirDrop, there is no server.
struct CrewView: View {
    /// No ranking by edge angle: nobody should tip further to beat a friend.
    enum Board: String, CaseIterable { case msi, moguls
        var title: String { self == .msi ? ScoreName.title : "Rough" }
    }
    @Environment(AppModel.self) private var model
    @State private var board = Board.msi
    @State private var period = CrewPeriod.all
    private var rough: Bool { board == .moguls }
    @State private var importing = false
    @State private var file: URL?
    @State private var message: String?
    /// Read and checked, waiting for the rider.
    @State private var checked: CrewImport?
    @State private var open: UUID?
    @State private var leaving: CrewEntry?
    @AppStorage("crewGroups") private var stored = Data()
    @State private var group: UUID?
    @State private var naming = false
    @State private var newName = ""
    private var groups: CrewGroups { (try? JSONDecoder().decode(CrewGroups.self, from: stored)) ?? CrewGroups() }
    private func change(_ edit: (inout CrewGroups) -> Void) {
        var list = groups
        edit(&list)
        if let data = try? JSONEncoder().encode(list) { stored = data }
    }

    private func scoreText(_ e: CrewEntry) -> String {
        let s = e.score(rough: rough, in: period)
        return s == 0 ? "--" : "\(s)"
    }

    var body: some View {
        @Bindable var model = model
        Screen(title: "Friends") {
            Text("Places only count for the same kind of turns and the same score version. A friend with an older file has to share again.").font(MosFont.of(13))
            HStack(spacing: 8) {
                ForEach(Board.allCases, id: \.self) { b in
                    Button(b.title) { board = b }.buttonStyle(BigButtonStyle(filled: board == b))
                }
            }
            HStack(spacing: 8) {
                ForEach(CrewPeriod.allCases, id: \.self) { p in
                    Button { period = p } label: {
                        Text(p.title).font(MosFont.of(13, .medium)).lineLimit(1).minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .foregroundStyle(period == p ? Color.white : MosColor.text)
                            .background(period == p ? MosColor.iceBlue : MosColor.tile, in: Capsule())
                    }.buttonStyle(.plain).accessibilityAddTraits(period == p ? .isSelected : [])
                }
            }
            Text(period == .all ? "Only the cards on this iPhone." : "Only the cards on this iPhone. The time is when the score was skied. A card does not know what was skied after it was shared.")
                .font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
            groupPicker
            ranking
            if let chosen = groups.groups.first(where: { $0.id == group }) { members(of: chosen) }
            Card {
                Text("Your name").font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
                // the stored default "Ich" is not a name: the field is empty and asks for one
                TextField("Name", text: Binding(get: { model.userName == "Ich" ? "" : model.userName }, set: { model.userName = $0 }))
                    .font(MosFont.of(20, .semibold))
                    .frame(minHeight: 64)
                    .onSubmit { refresh() }
            }
            if let file {
                ShareLink(item: file) { Text("Share my scores over AirDrop") }.buttonStyle(BigButtonStyle(filled: true))
            }
            Button("Import scores from friends") { importing = true }.buttonStyle(BigButtonStyle())
            if let checked { preview(checked) }
            if let message { Text(message).font(MosFont.of(15)).foregroundStyle(MosColor.secondary) }
        }
        .padding(.top, 16).background(MosColor.background).presentationDragIndicator(.visible)
        .onAppear {
            refresh()
            #if DEBUG
            if UserDefaults.standard.string(forKey: "review") == "73" { group = groups.groups.first?.id }
            #endif
        }
        .alert("New group", isPresented: $naming) {
            TextField("Name", text: $newName)
            Button("Cancel", role: .cancel) {}
            Button("Create") {
                var made: UUID?
                change { made = $0.add(newName) }
                if let made { group = made } else { message = "A group needs a new name. There can be \(CrewGroups.most) groups." }
            }
        }
        .confirmationDialog("Remove \(leaving?.name ?? "this friend")? They only come back if you import their file again.",
                            isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } }), titleVisibility: .visible) {
            Button("Remove", role: .destructive) { if let leaving { model.removeFromCrew(leaving); change { $0.forget(leaving.id) } }; leaving = nil }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            do {
                checked = nil
                message = nil
                checked = try model.readCrew(result.get())
            } catch {
                message = error.localizedDescription
            }
        }
        .scoreCurtain(.sheet)
    }

    /// Everybody in the file by name. Nothing is in the list before the button is pressed.
    private func preview(_ file: CrewImport) -> some View {
        let own = model.crew.first(where: model.isMe)
        return Card {
            Text("In this file").font(MosFont.of(18, .bold))
            ForEach(file.new) { person($0.name, "New. \($0.scoreSentence(beside: own)) From \(Show.shortDay($0.updated)).") }
            ForEach(file.updated) { person($0.name, "Newer values. \($0.scoreSentence(beside: own)) From \(Show.shortDay($0.updated)).") }
            ForEach(file.known) { person($0.name, "Already in your list with these values.") }
            ForEach(Array(file.refused.enumerated()), id: \.offset) { _, r in person(r.name, "Not imported. \(r.refusal.reason)") }
            Text("Shared scores from another phone. Alto cannot verify them.").font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
            if file.changes.isEmpty {
                Button("Close") { checked = nil }.buttonStyle(BigButtonStyle())
            } else {
                Button(file.new.isEmpty ? "Update" : "Add to friends") {
                    model.addFriends(file)
                    checked = nil
                    message = "Import finished."
                }.buttonStyle(BigButtonStyle(filled: true))
                Button("Cancel") { checked = nil }.buttonStyle(BigButtonStyle())
            }
        }
    }

    private func person(_ name: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).font(MosFont.of(16, .medium))
            Text(text).font(MosFont.of(14)).foregroundStyle(MosColor.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6).accessibilityElement(children: .combine)
    }

    private var groupPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("Everyone", selected: !groups.groups.contains { $0.id == group }) { group = nil }
                ForEach(groups.groups) { g in chip(g.name, selected: group == g.id) { group = g.id } }
                chip("New group", selected: false) { newName = ""; naming = true }
            }
        }
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(MosFont.of(13, .medium)).lineLimit(1).padding(.horizontal, 14).frame(minHeight: 44)
                .foregroundStyle(selected ? Color.white : MosColor.text)
                .background(selected ? MosColor.iceBlue : MosColor.tile, in: Capsule())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func members(of chosen: CrewGroup) -> some View {
        let friends = model.crew.filter { !model.isMe($0) }
        return Card {
            Text("In \(chosen.name)").font(MosFont.of(18, .bold))
            if friends.isEmpty { Text("Import a friend's file first.").font(MosFont.of(14)).foregroundStyle(MosColor.secondary) }
            ForEach(friends) { friend in
                Toggle(friend.name, isOn: Binding(get: { chosen.members.contains(friend.id) }, set: { _ in change { $0.toggle(friend.id, in: chosen.id) } }))
                    .font(MosFont.of(15)).frame(minHeight: 44)
            }
            Button("Delete group", role: .destructive) { change { $0.remove(chosen.id) }; group = nil }.font(MosFont.of(14, .medium)).frame(minHeight: 44)
        }
    }

    private var ranking: some View {
        let list = model.crewRanking(rough: rough, in: period, only: groups.filter(model.crew, to: group, me: model.crew.first(where: model.isMe)?.id ?? UUID()))
        return Card {
            if let style = list.style { Text(style.title).font(MosFont.of(14)).foregroundStyle(MosColor.secondary) }
            ForEach(Array(list.ranked.enumerated()), id: \.element.id) { i, e in
                row(e, place: i + 1)
                if open == e.id { details(e) }
            }
            if period != .all && list.ranked.isEmpty { Text("No score in this time on any card.").font(MosFont.of(14)).foregroundStyle(MosColor.secondary) }
            // no place without a value that compares
            ForEach(list.others) { e in
                row(e, place: nil)
                if open == e.id { details(e) }
            }
        }
    }

    private func row(_ e: CrewEntry, place: Int?) -> some View {
        HStack {
            Button { withAnimation(.spring(duration: 0.3)) { open = open == e.id ? nil : e.id } } label: { HStack {
            Text(place.map(String.init) ?? "--").font(MosFont.number(20)).foregroundStyle(MosColor.secondary).frame(width: 34)
            Text(model.isMe(e) ? model.riderName : e.name).font(MosFont.of(18, model.isMe(e) ? .bold : .regular))
            Spacer()
            Text(scoreText(e)).font(MosFont.number(26)).foregroundStyle(MosColor.text)
            }.contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityHint("Shows all values")
            if !model.isMe(e) {
                Button { leaving = e } label: { Image(systemName: "xmark").frame(width: 64, height: 64) }
                    .foregroundStyle(MosColor.secondary)
                    .accessibilityLabel("Remove \(e.name)")
            }
        }
        .frame(minHeight: 64)
    }

    private func details(_ e: CrewEntry) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let date = e.scoreDate(rough: rough, in: period) {
                Text("\(board.title) \(scoreText(e)) skied on \(Show.shortDay(date)).").font(MosFont.of(14))
            } else if e.score(rough: rough, in: period) == 0 {
                Text(e.missingScore(rough: rough, in: period)).font(MosFont.of(14))
            }
            HStack {
                Stat(title: "\(ScoreName.title), best run", value: e.msi > 0 ? String(e.msi) : "--")
                Stat(title: "Edge median", value: e.edge > 0 ? "\(e.edge)°" : "--")
                Stat(title: "Rough snow", value: e.moguls > 0 ? String(e.moguls) : "--")
            }
            if e.msi > 0 { Text(CrewRanking.style(e.msiGroup).map { "Score in \($0.title.lowercased())." } ?? "The kind of turns is unknown.").font(MosFont.of(12)).foregroundStyle(MosColor.secondary) }
            if period != .all { Text("All time on this card:").font(MosFont.of(12)).foregroundStyle(MosColor.secondary) }
            Text("Card from \(Show.shortDay(e.updated)). Unknown values show --.").font(MosFont.of(12)).foregroundStyle(MosColor.secondary)
        }.padding(.bottom, 10)
    }

    private func refresh() {
        model.updateCrew()
        file = nil
        do { file = try model.crewFile() } catch { message = "Your scores could not be prepared for sharing: \(error.localizedDescription)" }
    }
}
