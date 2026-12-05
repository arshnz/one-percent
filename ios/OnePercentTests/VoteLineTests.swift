import Testing
@testable import One_Percent

// What a Today card leads with: the action from the habit sentence, with the
// day's amount beside it. The action must never vanish just because the amount
// happens to start with the same word.
struct VoteLineTests {
    @Test func actionLeadsWithAmountBeside() {
        let l = TodayState.voteLine(action: "Meditate", target: "8 minutes")
        #expect(l.main == "Meditate")
        #expect(l.detail == "8 minutes")
    }

    @Test func sharedFirstWordKeepsTheAction() {
        // The bug: "start…" matched "Start at 9:30pm" and the action disappeared.
        let l = TodayState.voteLine(action: "start winding down", target: "Start at 9:30pm")
        #expect(l.main == "Start winding down")
        #expect(l.detail == "Start at 9:30pm")
    }

    @Test func amountThatRepeatsTheActionReplacesIt() {
        let l = TodayState.voteLine(action: "Go for a walk", target: "Go for a walk 10 mins")
        #expect(l.main == "Go for a walk 10 mins")
        #expect(l.detail == nil)
    }

    @Test func blankOrSameAmountShowsJustTheAction() {
        #expect(TodayState.voteLine(action: "go to bed on time", target: "").main == "Go to bed on time")
        #expect(TodayState.voteLine(action: "Go to bed on time", target: "go to bed on time").detail == nil)
    }

    @Test func olderHabitsWithoutAnActionShowTheTarget() {
        let l = TodayState.voteLine(action: nil, target: "Walk 15 mins")
        #expect(l.main == "Walk 15 mins")
        #expect(l.detail == nil)
    }
}
