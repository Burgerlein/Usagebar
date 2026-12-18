import Testing
@testable import UsagebarCore

struct HighlightStateTests {
    @Test func nothingHighlightedDimsNothing() {
        let state = HighlightState<String>()
        #expect(!state.isDimmed("a"))
        #expect(!state.isHighlighted("a"))
    }

    @Test func toggleHighlightsOneAndDimsTheOthers() {
        var state = HighlightState<String>()
        state.toggle("a")
        #expect(state.isHighlighted("a"))
        #expect(!state.isDimmed("a"))
        #expect(state.isDimmed("b"))
    }

    @Test func severalCanBeHighlighted() {
        var state = HighlightState<String>()
        state.toggle("a")
        state.toggle("b")
        #expect(!state.isDimmed("a"))
        #expect(!state.isDimmed("b"))
        #expect(state.isDimmed("c"))
    }

    @Test func toggleAgainRemovesTheHighlight() {
        var state = HighlightState<String>()
        state.toggle("a")
        state.toggle("b")
        state.toggle("a")
        #expect(state.isDimmed("a"))
        state.toggle("b")
        #expect(state.keys.isEmpty)
        #expect(!state.isDimmed("a"))
    }
}
