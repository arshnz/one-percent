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

// How the amount joins the action on an open Today card.
struct AmountPhraseTests {
    @Test func durationsReadAsFor() {
        #expect(TodayState.amountPhrase("8 minutes") == " for 8 minutes")
        #expect(TodayState.amountPhrase("15 mins") == " for 15 mins")
        #expect(TodayState.amountPhrase("1 hour") == " for 1 hour")
    }

    @Test func countsFollowTheVerb() {
        #expect(TodayState.amountPhrase("10 pages") == " 10 pages")
    }

    @Test func freeTextHangsOffADot() {
        #expect(TodayState.amountPhrase("Start at 9:30pm") == " · start at 9:30pm")
    }

    @Test func nothingWhenBlank() {
        #expect(TodayState.amountPhrase(nil) == nil)
        #expect(TodayState.amountPhrase("  ") == nil)
    }
}

// The optional amount in the habit sentence ("I will meditate for 5 minutes, …").
@MainActor struct SentenceAmountTests {
    private func draft(action: String, target: String, kind: String = "build") -> HabitDraft {
        var d = HabitDraft()
        d.kind = kind
        d.action = action
        d.targetText = target
        return d
    }

    @Test func amountJoinsTheSentence() {
        #expect(HabitSentence.amountText(draft(action: "meditate", target: "5 minutes")) == "5 minutes")
    }

    @Test func blankOrSameAsActionMeansNoAmount() {
        #expect(HabitSentence.amountText(draft(action: "go to bed on time", target: "")) == nil)
        #expect(HabitSentence.amountText(draft(action: "Go to bed on time", target: "go to bed on time")) == nil)
    }

    @Test func olderTargetsThatRepeatTheActionKeepOnlyTheAmount() {
        #expect(HabitSentence.amountText(draft(action: "Go for a walk", target: "Go for a walk 10 mins")) == "10 mins")
    }

    @Test func breakHabitsKeepTheirMilestoneOutOfTheSentence() {
        #expect(HabitSentence.amountText(draft(action: "skip the scroll", target: "Stay scroll-free 14 days", kind: "break")) == nil)
    }

    @Test func identityTextStripsMultipleTrailingPeriods() {
        #expect(HabitSentence.identityText("someone who prioritises his mental health..") == "someone who prioritises his mental health")
        #expect(HabitSentence.identityText("I am someone who sleeps well. .") == "someone who sleeps well")
        #expect(HabitSentence.identityText("...") == nil)
    }
}
