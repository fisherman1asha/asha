import Foundation

// Run: swiftc -parse-as-library TabDropTests.swift AshaSessionStore.swift -o /tmp/tab-drop && /tmp/tab-drop
@main struct TabDropTests {
    static func main() {
        let (a, b, c, d, e) = (UUID(), UUID(), UUID(), UUID(), UUID())
        let work = AshaTabFolder(id: UUID(), name: "Work", collapsed: false)
        let fresh = AshaTabFolder(id: UUID(), name: "youtube.com", collapsed: false)
        // Rows: a, [Work], b, c, d, e
        let tabs: [(id: UUID, folder: UUID?)] = [(a, nil), (b, work.id), (c, work.id), (d, nil), (e, nil)]
        func drop(_ id: UUID, _ where_: AshaTabDrop, in list: [(id: UUID, folder: UUID?)] = tabs, folders: [AshaTabFolder] = [work]) -> AshaTabDropResult? {
            ashaTabDropResult(list, folders: folders, moving: id, drop: where_, newFolder: fresh)
        }

        // Reordering among top-level tabs.
        precondition(drop(e, .insert(beforeRow: 0))?.order == [e, a, b, c, d])
        precondition(drop(a, .insert(beforeRow: 6))?.order == [b, c, d, e, a])
        precondition(drop(d, .insert(beforeRow: 4)) == nil, "dropping a tab where it is changes nothing")
        precondition(drop(d, .insert(beforeRow: 5)) == nil)

        // Into a folder through a gap: above a member, or right under the heading.
        let between = drop(e, .insert(beforeRow: 3))
        precondition(between?.order == [a, b, e, c, d] && between?.folders == [e: .some(work.id)])
        let underHeading = drop(a, .insert(beforeRow: 2))
        precondition(underHeading?.order == [a, b, c, d, e] && underHeading?.folders == [a: .some(work.id)])

        // Out of a folder: the gap under its last member is outside it.
        let out = drop(b, .insert(beforeRow: 4))
        precondition(out?.order == [a, c, b, d, e] && out?.folders == [b: UUID?.none])
        let above = drop(c, .insert(beforeRow: 1))
        precondition(above?.order == [a, c, b, d, e] && above?.folders == [c: UUID?.none])

        // Onto a folder heading: joins at the end; already inside: nothing.
        let onFolder = drop(d, .onFolder(work.id))
        precondition(onFolder?.order == [a, b, c, d, e] && onFolder?.folders == [d: .some(work.id)])
        precondition(drop(b, .onFolder(work.id)) == nil)

        // Onto a tab without a folder: both go into a new one, next to each other.
        let paired = drop(a, .onTab(e))
        precondition(paired?.order == [b, c, d, e, a])
        precondition(paired?.folders == [a: .some(fresh.id), e: .some(fresh.id)] && paired?.newFolder == fresh)
        // Onto a tab in a folder: joins that folder after it.
        let joined = drop(e, .onTab(b))
        precondition(joined?.order == [a, b, e, c, d] && joined?.folders == [e: .some(work.id)])
        precondition(drop(a, .onTab(a)) == nil)

        // A collapsed folder hides its members; a gap under it is outside it.
        let closed = AshaTabFolder(id: work.id, name: "Work", collapsed: true)
        // Rows: a, [Work], d, e
        let past = drop(a, .insert(beforeRow: 2), folders: [closed])
        precondition(past?.order == [b, c, a, d, e] && past?.folders.isEmpty == true)

        // Every result keeps folder members together.
        for target in [AshaTabDrop.insert(beforeRow: 0), .insert(beforeRow: 3), .insert(beforeRow: 6), .onTab(b), .onTab(d), .onFolder(work.id)] {
            for id in [a, b, c, d, e] {
                guard let result = drop(id, target) else { continue }
                var folderOf = Dictionary(uniqueKeysWithValues: tabs.map { ($0.id, $0.folder) })
                for (tab, folder) in result.folders { folderOf[tab] = folder }
                let groups = result.order.map { folderOf[$0] ?? nil }
                for group in Set(groups.compactMap { $0 }) {
                    let at = groups.indices.filter { groups[$0] == group }
                    precondition(at.last! - at.first! == at.count - 1, "folder members stay together")
                }
                precondition(Set(result.order) == Set([a, b, c, d, e]) && result.order.count == 5)
            }
        }
        print("tab drop: ok")
    }
}
