import Testing
@testable import UsagebarCore

struct LabelLayoutTests {
    @Test func separatedLabelsStayPut() {
        #expect(LabelLayout.nudge([10, 50, 90], minGap: 12, range: 0...100) == [10, 50, 90])
    }

    @Test func twoOverlappingLabelsMoveApartAroundTheirMiddle() {
        #expect(LabelLayout.nudge([50, 54], minGap: 12, range: 0...100) == [46, 58])
    }

    @Test func resultKeepsTheInputOrder() {
        #expect(LabelLayout.nudge([54, 50], minGap: 12, range: 0...100) == [58, 46])
    }

    @Test func labelsAreClampedIntoTheRange() {
        #expect(LabelLayout.nudge([-5, 105], minGap: 12, range: 0...100) == [0, 100])
    }

    @Test func aClusterAtTheEdgeIsPushedInside() {
        // Both near the top bound: the pair cannot be centered at 99, so it sits at 88 / 100.
        #expect(LabelLayout.nudge([99, 100], minGap: 12, range: 0...100) == [88, 100])
    }

    @Test func chainedOverlapsMergeIntoOneCluster() {
        let ys = LabelLayout.nudge([50, 52, 54, 80], minGap: 10, range: 0...100)
        #expect(ys == [42, 52, 62, 80])
    }

    @Test func mergingCanPushIntoTheNextLabel() {
        let ys = LabelLayout.nudge([50, 50, 60], minGap: 10, range: 0...100)
        // Mean 53.33 -> 43.33, 53.33, 63.33.
        #expect(zip(ys, [43.333, 53.333, 63.333]).allSatisfy { abs($0 - $1) < 0.01 })
    }

    @Test func tooManyLabelsSpreadEvenlyOverTheRange() {
        #expect(LabelLayout.nudge([5, 5, 5], minGap: 100, range: 0...100) == [0, 50, 100])
    }

    @Test func emptyAndSingle() {
        #expect(LabelLayout.nudge([], minGap: 10, range: 0...100) == [])
        #expect(LabelLayout.nudge([30], minGap: 10, range: 0...100) == [30])
    }
}
