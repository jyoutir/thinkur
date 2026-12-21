import SwiftUI

@MainActor
final class DiffCache {
    static let shared = DiffCache()

    private struct CacheKey: Hashable {
        let raw: String
        let processed: String
    }

    private var cache: [CacheKey: AttributedString] = [:]
    private var accessOrder: [CacheKey] = []
    private let maxSize = 500

    private init() {}

    func cachedDiff(raw: String, processed: String) -> AttributedString? {
        let key = CacheKey(raw: raw, processed: processed)
        return cache[key]
    }

    func getDiff(raw: String, processed: String) -> AttributedString {
        let key = CacheKey(raw: raw, processed: processed)
        if let cached = cache[key] {
            touch(key)
            return cached
        }

        let diff = TextDiffBuilder.buildGhostDiff(raw: raw, processed: processed)
        store(diff, for: key)
        return diff
    }

    func getDiffAsync(raw: String, processed: String) async -> AttributedString {
        let key = CacheKey(raw: raw, processed: processed)
        if let cached = cache[key] {
            touch(key)
            return cached
        }

        if raw == processed || !TextDiffBuilder.canComputeDetailedDiff(raw: raw, processed: processed) {
            let fallback = AttributedString(processed)
            store(fallback, for: key)
            return fallback
        }

        let diff = await Task.detached(priority: .userInitiated) {
            TextDiffBuilder.buildGhostDiff(raw: raw, processed: processed)
        }.value

        store(diff, for: key)
        return diff
    }

    func clear() {
        cache.removeAll()
        accessOrder.removeAll()
    }

    private func touch(_ key: CacheKey) {
        accessOrder.removeAll { $0 == key }
        accessOrder.append(key)
    }

    private func store(_ diff: AttributedString, for key: CacheKey) {
        if cache[key] == nil && cache.count >= maxSize, let oldest = accessOrder.first {
            cache.removeValue(forKey: oldest)
            accessOrder.removeFirst()
        }
        cache[key] = diff
        touch(key)
    }
}
