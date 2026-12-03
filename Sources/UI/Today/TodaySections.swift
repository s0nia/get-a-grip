// SPDX-License-Identifier: MPL-2.0
// Original contributions Copyright 2026 s0nia.

import Foundation

/// Today's routines grouped under the climber's own categories ("Rehab", "Warmup", "Max").
///
/// A pure function of the routines in their existing order, so it is tested without a
/// store, and there is no category order to store or sync:
/// - a category's place is its FIRST routine's place, so "Make this the one Today opens
///   on" lifts its whole category to the top, and dragging a category moves its
///   routines as one block (`arranged`);
/// - inside a category the routines keep their order;
/// - names match without regard to case, and the first routine's spelling is the header;
/// - routines with no category form a section with no name — headed "Other" once any
///   category exists, and with no header at all while none does, so a climber who never
///   uses categories sees the plain list.
enum TodaySections {
    struct Section<Item>: Identifiable {
        /// nil for the routines with no category.
        let name: String?
        let items: [Item]
        var id: String { name.map { "category:" + $0.lowercased() } ?? "uncategorized" }
    }

    static func sections<Item>(_ items: [Item], category: (Item) -> String) -> [Section<Item>] {
        var keys: [String?] = []
        var spelling: [String: String] = [:]
        var grouped: [String?: [Item]] = [:]
        for item in items {
            let raw = category(item).trimmingCharacters(in: .whitespacesAndNewlines)
            let key: String? = raw.isEmpty ? nil : raw.lowercased()
            if grouped[key] == nil {
                keys.append(key)
                if let key { spelling[key] = raw }
            }
            grouped[key, default: []].append(item)
        }
        return keys.map { key in
            Section(name: key.flatMap { spelling[$0] }, items: grouped[key] ?? [])
        }
    }

    /// The same sections, each at its LOWEST `rank` (the routine order the climber set)
    /// rather than at its first routine on Today. Today leads with scheduled routines, so
    /// without this a category of "whenever" routines could never be dragged above one
    /// with a schedule. Inside a section the items keep the order they came in.
    static func sections<Item>(_ items: [Item], category: (Item) -> String,
                               rank: (Item) -> Int) -> [Section<Item>] {
        let found = sections(items, category: category)
        let lowest = found.map { $0.items.map(rank).min() ?? .max }
        return found.indices.sorted { a, b in
            lowest[a] != lowest[b] ? lowest[a] < lowest[b] : a < b
        }.map { found[$0] }
    }

    /// Every category name in Today's order, for the routine menu's list.
    static func names<Item>(_ items: [Item], category: (Item) -> String,
                            rank: (Item) -> Int) -> [String] {
        sections(items, category: category, rank: rank).compactMap(\.name)
    }

    /// The items regrouped so their sections come in `order` (`Section.id`s), each one a
    /// block that keeps its items' order. This is how a dragged category moves: there is
    /// no category order to store, only the routines' own. A section missing from `order`
    /// follows the rest, in place.
    static func arranged<Item>(_ items: [Item], category: (Item) -> String,
                               order: [String]) -> [Item] {
        let found = sections(items, category: category)
        let position = Dictionary(order.enumerated().map { ($1, $0) }) { first, _ in first }
        return found.indices.sorted { a, b in
            let pa = position[found[a].id] ?? order.count + a
            let pb = position[found[b].id] ?? order.count + b
            return pa != pb ? pa < pb : a < b
        }.flatMap { found[$0].items }
    }

    /// The routines whose name or category contains `query`, ignoring case and accents,
    /// in their order. An empty query matches every routine.
    static func matching<Item>(_ items: [Item], query: String,
                               fields: (Item) -> [String]) -> [Item] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return items }
        return items.filter { item in fields(item).contains { $0.localizedStandardContains(query) } }
    }

    /// Headers appear once any routine has a category.
    static func showsHeaders<Item>(_ sections: [Section<Item>]) -> Bool {
        sections.contains { $0.name != nil }
    }
}
