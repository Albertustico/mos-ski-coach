import Foundation

/// Groups of friends, only on this iPhone. A group filters the local leaderboard, the own entry is always in it.
public struct CrewGroup: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var members: Set<UUID>
}

public struct CrewGroups: Codable, Equatable, Sendable {
    public static let most = 12
    public private(set) var groups: [CrewGroup] = []
    public init() {}

    /// The new group. nil if the name is empty or taken, or there are too many groups.
    @discardableResult public mutating func add(_ name: String, id: UUID = UUID()) -> UUID? {
        let name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(24))
        guard !name.isEmpty, groups.count < Self.most,
              !groups.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { return nil }
        groups.append(CrewGroup(id: id, name: name, members: []))
        return id
    }

    public mutating func remove(_ group: UUID) { groups.removeAll { $0.id == group } }

    public mutating func toggle(_ friend: UUID, in group: UUID) {
        guard let i = groups.firstIndex(where: { $0.id == group }) else { return }
        if groups[i].members.remove(friend) == nil { groups[i].members.insert(friend) }
    }

    /// A removed friend leaves all groups, so that a later import does not put them back unasked.
    public mutating func forget(_ friend: UUID) {
        for i in groups.indices { groups[i].members.remove(friend) }
    }

    /// The entries of the group and the own one. nil or an unknown group means everybody.
    public func filter(_ crew: [CrewEntry], to group: UUID?, me: UUID) -> [CrewEntry] {
        guard let chosen = groups.first(where: { $0.id == group }) else { return crew }
        return crew.filter { $0.id == me || chosen.members.contains($0.id) }
    }
}
