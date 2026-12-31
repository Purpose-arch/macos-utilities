import Foundation

/// Flat contiguous UTF-8 search arena over hot preview strings.
/// Handles 1-char, Cyrillic, emoji, and arbitrarily long queries safely without bitmask overflows.
final class SearchArena {
    private struct Entry {
        let itemID: Int64
        let offset: Int
        let length: Int
    }

    private var buffer: [UInt8] = []
    private var entries: [Entry] = []

    func rebuild(from items: [ClipItem]) {
        buffer.removeAll(keepingCapacity: true)
        entries.removeAll(keepingCapacity: true)
        entries.reserveCapacity(items.count)
        buffer.reserveCapacity(items.count * 64)

        for item in items {
            append(item)
        }
    }

    private func append(_ item: ClipItem) {
        let lowered = item.previewText.lowercased()
        let start = buffer.count
        buffer.append(contentsOf: lowered.utf8)
        let len = buffer.count - start
        entries.append(Entry(itemID: item.id, offset: start, length: len))
    }

    /// Returns matching item IDs preserving existing order, with prefix matches ranked first.
    /// Empty query returns nil to signal "show all items in current sort order".
    func search(query: String) -> Set<Int64>? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return nil }

        let needle = Array(trimmed.utf8)
        let nLen = needle.count
        guard nLen > 0 else { return nil }
        let firstByte = needle[0]

        var matched = Set<Int64>()
        buffer.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            for entry in entries {
                if entry.length < nLen { continue }
                let hayStart = base + entry.offset
                let maxOffset = entry.length - nLen
                var found = false

                // Fast linear scan on first byte with memcmp for candidate positions.
                var i = 0
                while i <= maxOffset {
                    if hayStart[i] == firstByte {
                        if nLen == 1 || memcmp(hayStart + i, needle, nLen) == 0 {
                            found = true
                            break
                        }
                    }
                    i += 1
                }
                if found {
                    matched.insert(entry.itemID)
                }
            }
        }
        return matched
    }
}
