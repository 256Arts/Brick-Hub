import BrickWorkspace
import Foundation

/// A segment can be both an exact location and a parent, and different exact names
/// can parse to the same path. Keep every exact value at the end of its path.
struct LocationSegment<Value>: Identifiable {
    let id: String
    let locations: [Value]
    let children: [Self]

    static func hierarchy(_ values: [Value], named name: KeyPath<Value, String>, layout: BrickLink.ShelfLayout) -> [Self] {
        grouped(values.map { (value: $0, path: layout.segments(of: $0[keyPath: name])[...]) })
    }

    private static func grouped(_ entries: [(value: Value, path: ArraySlice<String>)]) -> [Self] {
        let groups = Dictionary(grouping: entries) { $0.path.first! }
        return groups.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { segment in
            let group = groups[segment] ?? []
            return Self(id: segment,
                        locations: group.filter { $0.path.count == 1 }.map(\.value),
                        children: grouped(group.compactMap { entry in
                            entry.path.count > 1 ? (entry.value, entry.path.dropFirst()) : nil
                        }))
        }
    }
}
