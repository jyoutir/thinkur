import Testing
import Foundation
@testable import thinkur

@Suite("TextDiffBuilder & DiffCache")
struct TextDiffBuilderTests {

    @Test func shortDiffMarksRemovedWords() {
        let diff = TextDiffBuilder.buildGhostDiff(raw: "um hello world", processed: "hello world")
        let plainText = String(diff.characters)
        #expect(plainText == "um hello world")

        let hasStrikethrough = diff.runs.contains { $0.strikethroughStyle == .single }
        #expect(hasStrikethrough)
    }

    @Test func identicalTextSkipsDiffAndMatchesProcessed() {
        let text = "This matches verbatim."
        let diff = TextDiffBuilder.buildGhostDiff(raw: text, processed: text)
        #expect(String(diff.characters) == text)
        #expect(!diff.runs.contains { $0.strikethroughStyle == .single })
    }

    @Test func longTranscriptFallsBackWithoutMyersDiff() {
        let repeated = Array(repeating: "word", count: 600).joined(separator: " ") // ~3,000 chars
        let raw = "um " + repeated
        #expect(!TextDiffBuilder.canComputeDetailedDiff(raw: raw, processed: repeated))

        let diff = TextDiffBuilder.buildGhostDiff(raw: raw, processed: repeated)
        #expect(String(diff.characters) == repeated)
        #expect(!diff.runs.contains { $0.strikethroughStyle == .single })
    }

    @Test @MainActor func diffCacheAsyncComputesAndCaches() async {
        let cache = DiffCache.shared
        cache.clear()

        let raw = "uh testing async diff"
        let processed = "testing async diff"
        #expect(cache.cachedDiff(raw: raw, processed: processed) == nil)

        let computed = await cache.getDiffAsync(raw: raw, processed: processed)
        #expect(String(computed.characters) == "uh testing async diff")
        #expect(cache.cachedDiff(raw: raw, processed: processed) != nil)

        let longProcessed = String(repeating: "a", count: TextDiffBuilder.maxDiffCharacterCount + 50)
        let longRaw = "um " + longProcessed
        let fallback = await cache.getDiffAsync(raw: longRaw, processed: longProcessed)
        #expect(String(fallback.characters) == longProcessed)

        cache.clear()
    }
}
