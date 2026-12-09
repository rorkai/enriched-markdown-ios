import CoreText
import Foundation

/// Shaped lines of every code block, up to an estimated number of bytes. When
/// it is full it drops the lines used longest ago. A line that would take more
/// than the whole budget is not kept. A block's lines leave with the block.
final class CodeBlockLineCache {
    static let shared = CodeBlockLineCache(budget: 8 << 20)

    struct Key: Hashable {
        let owner: Int
        let line: Int
        let piece: Int
    }

    private struct Entry {
        let line: CTLine
        let cost: Int
        var lastUse: UInt64
    }

    let budget: Int
    private var entries: [Key: Entry] = [:]
    /// The keys of each block's lines, so a block that goes away finds its lines without visiting the others.
    private var keysByOwner: [Int: Set<Key>] = [:]
    private var total = 0
    private var clock: UInt64 = 0
    private var owners = 0
    private let lock = NSLock()

    init(budget: Int) {
        self.budget = budget
    }

    /// The estimated bytes the cache holds.
    var cost: Int {
        lock.lock()
        defer { lock.unlock() }
        return total
    }

    /// An estimate of the heap a shaped line keeps, from its glyph and run
    /// counts. It came out 15 to 75 percent above the heap that lines of
    /// plain, highlighted, and CJK and emoji code kept on iOS 26.5 and 27.2
    /// (measured 2026-12-08).
    static func cost(of line: CTLine) -> Int {
        let runs = CFArrayGetCount(CTLineGetGlyphRuns(line))
        return 1024 + CTLineGetGlyphCount(line) * 48 + runs * 640
    }

    func makeOwner() -> Int {
        lock.lock()
        defer { lock.unlock() }
        owners += 1
        return owners
    }

    func line(for key: Key) -> CTLine? {
        lock.lock()
        defer { lock.unlock() }
        guard var entry = entries[key] else { return nil }
        clock += 1
        entry.lastUse = clock
        entries[key] = entry
        return entry.line
    }

    func insert(_ line: CTLine, for key: Key) {
        let cost = Self.cost(of: line)
        guard cost <= budget else { return }
        lock.lock()
        defer { lock.unlock() }
        clock += 1
        if let replaced = entries.updateValue(Entry(line: line, cost: cost, lastUse: clock), forKey: key) {
            total -= replaced.cost
        }
        keysByOwner[key.owner, default: []].insert(key)
        total += cost
        guard total > budget else { return }
        for (oldKey, entry) in entries.sorted(by: { $0.value.lastUse < $1.value.lastUse }) {
            guard total > budget * 3 / 4 else { break }
            guard oldKey != key else { continue }
            remove(oldKey, cost: entry.cost)
        }
    }

    func removeAll(owner: Int) {
        lock.lock()
        defer { lock.unlock() }
        for key in keysByOwner.removeValue(forKey: owner) ?? [] {
            if let entry = entries.removeValue(forKey: key) {
                total -= entry.cost
            }
        }
    }

    private func remove(_ key: Key, cost: Int) {
        entries[key] = nil
        total -= cost
        keysByOwner[key.owner]?.remove(key)
        if keysByOwner[key.owner]?.isEmpty == true {
            keysByOwner[key.owner] = nil
        }
    }
}
