import Foundation

enum MenuBarInstanceOrdering {
    static func applyingDefaultGroupOrder(
        to instances: [MenuBarInstance],
        groups: MenuBarGroupsConfiguration
    ) -> [MenuBarInstance] {
        guard let defaultGroup = groups.group(id: MenuBarGroup.defaultID) else { return instances }
        let groupedIDs = Set(defaultGroup.members.compactMap(\.instanceID))
        let instancesByID = Dictionary(uniqueKeysWithValues: instances.map { ($0.id, $0) })
        var orderedMembers = defaultGroup.members.compactMap { member in
            member.instanceID.flatMap { instancesByID[$0] }
        }.makeIterator()
        return instances.map { instance in
            groupedIDs.contains(instance.id) ? orderedMembers.next() ?? instance : instance
        }
    }
}
