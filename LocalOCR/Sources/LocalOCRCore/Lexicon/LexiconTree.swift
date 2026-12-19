import Foundation

/// One folder of the Finder-column lexicon tree.
public struct LexiconTreeNode: Identifiable, Hashable, Sendable {
    public let path: [String]
    public let name: String
    public internal(set) var childKeys: [String]
    /// Indices into `LexiconTree.entries` of every entry at or below this node.
    public internal(set) var entryIndices: [Int]
    /// Indices of entries that sit directly in this folder.
    public internal(set) var directEntryIndices: [Int]

    public var id: String { LexiconSelection.nodeKey(path) }
}

/// Immutable index over a lexicon snapshot. Built off the main thread when packs change.
public struct LexiconTree: Sendable {
    public let entries: [LexiconEntry]
    public private(set) var nodes: [String: LexiconTreeNode] = [:]
    public private(set) var rootKeys: [String] = []
    private let displayNames: [String: String]

    public init(entries: [LexiconEntry], displayNames: [String: String] = [:]) {
        self.entries = entries
        self.displayNames = displayNames
        for (idx, entry) in entries.enumerated() {
            var parentKey: String?
            for depth in 1...max(1, entry.path.count) where !entry.path.isEmpty {
                let path = Array(entry.path.prefix(depth))
                let key = LexiconSelection.nodeKey(path)
                if nodes[key] == nil {
                    let raw = path.last ?? ""
                    nodes[key] = LexiconTreeNode(
                        path: path,
                        name: displayNames[key] ?? displayNames[raw] ?? Self.prettyName(raw),
                        childKeys: [],
                        entryIndices: [],
                        directEntryIndices: []
                    )
                    if let parentKey {
                        nodes[parentKey]?.childKeys.append(key)
                    } else {
                        rootKeys.append(key)
                    }
                }
                nodes[key]?.entryIndices.append(idx)
                if depth == entry.path.count {
                    nodes[key]?.directEntryIndices.append(idx)
                }
                parentKey = key
            }
        }
    }

    public func node(_ key: String) -> LexiconTreeNode? { nodes[key] }

    public func children(of key: String?) -> [LexiconTreeNode] {
        let keys = key.flatMap { nodes[$0]?.childKeys } ?? (key == nil ? rootKeys : [])
        return keys.compactMap { nodes[$0] }
    }

    public func entries(in key: String, recursive: Bool) -> [LexiconEntry] {
        guard let node = nodes[key] else { return [] }
        return (recursive ? node.entryIndices : node.directEntryIndices).map { entries[$0] }
    }

    public func counts(of key: String, selection: LexiconSelection) -> (selected: Int, total: Int) {
        guard let node = nodes[key] else { return (0, 0) }
        var selected = 0
        for idx in node.entryIndices where selection.isSelected(entries[idx]) {
            selected += 1
        }
        return (selected, node.entryIndices.count)
    }

    public func state(of key: String, selection: LexiconSelection) -> LexiconNodeState {
        let c = counts(of: key, selection: selection)
        if c.total == 0 || c.selected == 0 { return .none }
        return c.selected == c.total ? .all : .partial
    }

    public func selectedEntries(_ selection: LexiconSelection, scope: LexiconScope? = nil) -> [LexiconEntry] {
        entries.filter { entry in
            (scope == nil || entry.scope.contains(scope!)) && selection.isSelected(entry)
        }
    }

    private static func prettyName(_ raw: String) -> String {
        if let colon = raw.firstIndex(of: ":") {
            return String(raw[raw.index(after: colon)...])
        }
        return raw
    }
}
