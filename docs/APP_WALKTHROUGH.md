# One Percent — how the app works

*A walkthrough of the iOS/Mac app as built on 5 December 2026, written from the code. It covers what the app is for, every screen, the rules underneath, the data model, and the open questions worth an outside look. Where this document and the code disagree, the code wins; please flag it.*

---

## 1. What it is, and what it's trying to do

One Percent is a personal habit app built on James Clear's *Atomic Habits* and its workbook, with ideas from BJ Fogg's *Tiny Habits* and implementation-intention research. It has one real user, its author. It runs natively on iPhone and Mac, with no server.

The intention, as the code expresses it:

- **A habit is a sentence about who you're becoming.** Every habit is designed as *"I will [action] [how much], [when/where], so that I can become [who]."* Each time you do it, you cast a **vote** for that identity.
- **Get 1% better per day, compounding.** Progress is pictured as a compound curve, not a streak.
- **No streaks and no clawback.** A missed day never takes anything away. It just doesn't add. Losing a long streak is what makes people quit, and the app refuses to set that trap.
- **Never miss twice.** One miss is life. Two in a row is the start of a new habit, so the app flags the day after a miss.
- **Small beats ambitious.** Every habit has an optional 2-minute version for hard days, and it still counts as a vote. Amounts start small and step up only once the habit feels automatic.
- **Fewer habits, done properly.** There's a hard cap of 6 live habits. Mastered habits retire to a Hall of Fame to free a slot.
- **Honest numbers.** Any claim about your data is worded as an association, needs a minimum sample, and goes through a permutation test (see Body).
- **Your data stays yours.** It lives on your devices and in your own iCloud, with no backend and no paid API. AI runs on-device, or you copy a prompt to Claude.

---

## 2. Platform and architecture

| Part | What it is |
|---|---|
| App | SwiftUI, iOS 26+ and macOS 26+, one codebase (`ios/OnePercent`). The Mac app is the same views in a sidebar shell. |
| Storage | SwiftData, mirrored through CloudKit (private database) so the iPhone and Mac stay in step. CloudKit can't enforce uniqueness, so a `Dedupe` pass merges duplicates at launch and after each sync. |
| Server | None. The earlier web app (React + Express + Postgres/Firebase) was retired; its data came across in a one-time JSON import. |
| Ported logic | Most domain logic is a line-by-line port of the old TypeScript server. **Golden tests** run the original TS on real and randomised inputs and check the Swift gives identical answers. |
| AI | Apple's on-device Foundation Models (or Private Cloud Compute where available) for the coach, Compass helper, check-in companion and insights. Every AI surface also has a **hand-off**: copy a full-context prompt to Claude or any assistant, and paste the answer back. Habit design uses the hand-off only. |
| Health | Apple HealthKit (iPhone only): sleep, heart rate, HRV, steps, workouts and more, plus older imported Garmin history. |
| Reminders | Local notifications, planned a week ahead and re-planned on every change. |
| Widget | A medium Home Screen widget showing today's habits. You can tick a habit from it; the vote is queued and saved next time the app opens. |
| Dates | Calendar days are stored as `"YYYY-MM-DD"` strings in the user's time zone, so dates sort correctly and adding a day can't fall foul of daylight saving. |

---

## 3. The core loop

```
Design a habit (the sentence)
   → Do it, and hold its card to cast a vote          (or the 2-minute version on a hard day)
   → Reach the step's vote count → Automaticity Check (4 questions)
        pass → next step unlocks (a bigger amount)    fail → asked again in 7 days
   → Last step passed → Hall of Fame                   (or set another step)
Weekly: Sunday check-in reviews the week and plans for obstacles.
Monthly: rate each area of life in the Compass.
```

---

## 4. Screens

The iPhone has three tabs: **Compass · Today · Momentum**. Today's header holds three buttons: **Learning** (coach + theory, ✨), **New habit** (+) and **Settings** (⚙). On the Mac these sit in a sidebar instead.

### 4.1 Today

Where you log your habits.

- **Day picker:** *‹ Past · Yesterday · Today · Tomorrow · Future ›*. Past and Future step one day per tap, up to 6 days either way, and the label shows the date reached.
  - **Past days** log normally: hold to vote, mark a miss, undo.
  - **Future days** are view-only, with dotted circles and no voting.
  - The header ("Today", "Yesterday", "Wednesday") and the vote count follow the selected day.
- **Header:** the date and "N votes left". The weekly check-in card and the Compass nudge show only on today.
- **Sections:**
  - **Anchors:** your non-negotiables, pinned on top.
  - **Today:** everything else that's due, or a weekly habit you could still do today.
  - **Done today:** collapsible.
  - **Not today:** rest days, and weekly habits already met.
  - **Paused:** collapsible.
- **A habit card (open state)** reads as the habit's sentence:
  > **Meditate** for 8 minutes, after I brush my teeth.
  > *So that I can become someone who looks after my mental health.*

  Under that come a separate reminder time (if any), a "Never miss twice" pill when the last due day was missed, and "2/3 · due today" for weekly habits.
  - **Hold anywhere on the card for 1 second** to cast the vote (1.3 s on the detail sheet's button). The card fills from the left, the haptics build, and the ring closes. A quick tap opens the detail sheet instead.
  - Done, missed, yes/no and taper cards use a short form and keep a long-press menu (fail-safe, miss, undo, anchor, edit).
  - Habits made before the sentence flow, which have no action set, keep the older title-led card.
- **Empty and celebration states:** a first-habit prompt, and an "All votes cast today" card.

### 4.2 Habit detail sheet (tap a card)

- **Your habit:** the full sentence. Tap it to edit. Then the linked goal, your "why", and a 7-day week strip where each past day can be tapped to correct it.
- **Never miss twice banner** (after a miss): your if–then setback plans, plus "What got in the way yesterday?".
- **Today's vote:** the action, today's amount, and the hold-to-vote button.
  - Progress shows as "20 of 21 votes toward who you're becoming".
  - A toggle switches to the **fail-safe** (2-minute version) for today.
  - "Automaticity Check ready" appears when the step's vote count is reached.
- **Links:** "Too much right now? Pause this habit" and "Mastered it? Move to Hall of Fame".

### 4.3 New habit (the Architect)

**Step 1 — the sentence.** Choose Build or Break, then fill in a big tappable sentence:

> I will **habit** **(how much?)**, **time / place**, so that I can become **type of person you want to be**.

"Fill in your habit" opens a guided **composer** that walks the blanks one at a time. The sentence stays live at the top with the current blank highlighted, then comes a question, a ? tip, suggestion chips, and an input above the keyboard with ‹ › arrows.

| Step | Asks | Notes |
|---|---|---|
| 1 Define the habit | the action ("meditate") | A short verb phrase. It leads the Today card. |
| 2 How much *(build only, optional)* | the starting amount ("5 minutes", "10 pages") | Includes a "No amount — just do it" chip. If skipped, the gap closes up. |
| 3 Get specific | the cue: **After a habit** / **At a time** / **At a place** | The After-a-habit suggestions list your current habits first, so you can stack onto them. |
| 4 Ground it in an identity | "an active person", "someone who sleeps well" | Stored as the habit's title. |

Break habits get three steps (no amount), and the prompts are reworded: what you'll do instead, when the urge strikes, who you'll be without it.

**Step 2 — details** (editing an existing habit opens here directly):

- **On a hard day:** the 2-minute version (optional). It warns you if it looks bigger than two minutes.
- **Break habits:** a "Breaking it" section covering quit entirely vs taper, the trigger to remove, what you'll do instead, and the 2-minute resist. There's also a milestone or daily cap.
- **Repeat:** specific days, or N times per week on any days.
- **Automaticity Check:** after 14 / 21 / 30 / 66 votes, or **Lifelong** (never checked, never steps up).
- **Send reminder:** on/off and a time.
- **Goal:** link the habit to a Compass goal.
- **Fine-tune (optional, collapsed):**
  - your why;
  - temptation bundle ("only while…") or, for break habits, the real cost;
  - celebration or accountability;
  - later steps: amounts that unlock after each check, previewed as "I will meditate for 10 minutes";
  - up to 3 if–then setback plans;
  - Apple Health backup.
- **Design it with Claude:** copies a prompt holding every field (filled or blank), your other habits and your personal context, plus the design rules. Claude asks up to five questions and replies with JSON. Pasting that back fills only the fields Claude sent.
- **Saving needs** the action, cue and identity. Everything else is optional. A blank amount saves as the action itself, and empty later steps are dropped.

### 4.4 Compass

Four layers, one question each:

| Layer | Question | Data |
|---|---|---|
| Values | What matters most to me? | `LifeValue` words: "Family", "Craft" |
| Now | How is each area of life going, 1–5? | `DomainRating`, one per area per day; the latest counts |
| Heading | Where do I want this area to go? | `Goal` rows, edited directly and optionally tied to a value |
| Habits | What do I do day to day? | Anchors as the "trunk", plus the habits under each goal; unlinked habits get a nudge |

There's also "How you work" (your best hours, and past habits that stuck), which the AI reads when designing habits. A "Talk it through" AI helper can pull answers into the Compass. A monthly notification asks you to re-rate your areas about 28 days after the last rating. You can archive or reorder areas; archiving shelves an area's goals, but their habits keep running.

### 4.5 Momentum

- **Stats strip:**
  - **Showing up %:** a weighted share of scheduled days you hit, over the last 60 days, with recent days counting more (14-day half-life). Live habits only.
  - **Votes:** all successful votes, mastered habits included.
  - **Compound:** today's multiplier on the curve. Tap it for the full curve.
- **Hall of Fame:** mastered habits, each showing its sentence plus "Mastered 5 Dec 2026 · 153 days · 52 votes · 1 step climbed". Tap one to bring it back to Today if there's a free slot.
- **Heatmaps:** one per live habit (30 days, 3 months, 6 months or 1 year), marked done / rest day / miss. A fail-safe day looks the same as a full vote.
- **Deep dives:**
  - **Compound curve**, with a projection.
  - **"What the data says":** AI insights from recent check-ins and miss reasons, cached.
  - **Check-in history.**
  - **Per habit:** phases, "what gets in the way" (miss-reason counts), weekday patterns, and a "does it show up in your body?" effect card.
- **Body** (a toggle on the same tab): your Health record on its own terms — sleep, heart rate, HRV, steps, workouts — and statistically guarded insights.

### 4.6 Weekly check-in

A "Weekly check-in ready" card sits on Today **from Monday until that week's check-in is saved or skipped**. The Sunday notification is a nudge, not the trigger. It reviews the **rolling last 7 days**. Opening it shows:

- the week per habit, with missed days listed;
- a sweep of misses that haven't been explained yet ("What got in the way?");
- an optional AI conversation ("Talk it through") that can fill in the form;
- the form itself: a rating, a tiny victory, what's working, what isn't, free notes, and **if–then plans for next week**, shown alongside last week's.

You can snooze it until tomorrow or skip the week. Saving refreshes the cached insights.

### 4.7 Learning

- **Habit Coach:** a chat grounded in *Atomic Habits*. 241 book passages are embedded on-device, and the most relevant are retrieved for each question. It also knows your habits, goals and recent weeks. Conversations are saved, and every chat can be handed off to Claude.
- **The Science of Habit:** a static refresher of the four laws, identity, the habit loop and the plateau of latent potential.

### 4.8 Settings

- **Profile:** your time zone, which sets when the day rolls over.
- **Notifications:** master switch, morning digest, habit reminders, weekly check-in, monthly life check.
- **Anchors:** limit of 1–6, default 3.
- **AI personal context:** up to 2,000 characters, included in every AI answer and hand-off.
- **Your data:** back up to a file, restore, erase.
- **At a glance:** counts.

---

## 5. The rules underneath

### Votes and log statuses
- Each habit has at most one log per day, with status `target` (a full vote), `failsafe` (the 2-minute version) or `miss`. **Both target and failsafe are successful votes:** they count toward the step's vote count, the curve and the totals.
- A miss records the day **without taking anything away**. It can carry reasons (chips) and a note.
- You can change days from 6 days ago up to today, and nothing further back.
- A Goldilocks prompt (Too easy / Just right / Too hard) appears after a fail-safe vote and on every 7th vote. **The rating is stored but nothing reads it yet.**

### Steps (phases) and the Automaticity Check
- A habit is a ladder of steps. Each step has an amount and a vote count. Step 1 is active and later steps are locked.
- When a step's successful votes reach its count, it becomes **ready**.
- **The check** is the 4-item Self-Report Behavioural Automaticity Index ("I do it automatically", "…without consciously remembering", "…without thinking", "I start doing it before I realise"), each scored 1–5. **An average of 4.0 or more passes.** Passing graduates the step and unlocks the next. A fail asks again 7 days later.
- **When the ladder runs out:** you either set a new step, or **induct the habit into the Hall of Fame**.
- **Lifelong habits** have a vote count of 0, so they never become ready, are never checked and never step up. They reach the Hall of Fame only by hand.

### Schedules
- **Specific days:** the habit is due on chosen weekdays.
- **N times per week:** any days, Monday to Sunday, using the **tail rule**. Days you hit count. The shortfall is set against the *last* unhit days of the week, so nothing shows as missed while you still have slack. "Due today" appears once the reps left equal the days left. The quota is reduced in a habit's first week.
- One module (`Schedule.swift`) interprets every schedule.

### Never miss twice and miss reasons
- If a habit's last due day was missed, Today shows the pill, the detail sheet shows your setback plans, and you're invited to give a reason.
- Reasons are captured in three places: straight after a miss, the next day, or in the weekly check-in. A note on its own counts as explained.
- The week strip marks a vote, a fail-safe (amber), a miss (red, with a warning ring on two reds in a row), today, and rest days.

### The compound curve
- The value is **1.01 raised to the sum of each day's completion fraction**. Hitting everything due on a day adds a full 1%; half your habits adds half a percent.
- Misses add 0, and rest days and paused stretches are skipped. A perfect year comes to 37.8×.
- Deleted and mastered habits stay on the curve, frozen at the date they left.

### Break habits
- Kind `break`, in one of two modes:
  - **Abstain:** a clean day is a vote, resisting the urge is a fail-safe, and a relapse is a miss.
  - **Taper:** you log a count against a daily cap that shrinks step by step.
- Fields are reused in mirror image: the trigger to remove, what to do instead, a friction device, the real cost (instead of a temptation bundle), and accountability (instead of a celebration). A relapse never takes back banked clean days.

### Habit lifecycle and limits
- Up to **6 live habits**, paused ones included. Anchors are capped by the profile (default 3).
- **Pause:** off Today, no reminders, no decay. History is kept.
- **Delete:** archived. The habit leaves every live view and its history stays on the curve.
- **Hall of Fame:** archived **and** marked mastered. It frees a slot, keeps its history, appears in Momentum, and can be brought back if there's room.

### Apple Health links
- A build habit can be linked to one Health measure with a threshold: mindful minutes, steps, exercise minutes, a workout type, sleep, water, stand hours, active energy, or a weigh-in.
- **Health only ever adds a vote, and only for days that have ended.** It never ticks today (you tick by hand first), never records a miss, and never overwrites a day you logged yourself. If you undo a Health tick, that date is remembered so the tick doesn't come back.

### Reminders
- **Per habit:** at the reminder time on due days.
  - Weekly habits stay quiet while there's slack, plus one Thursday nudge if the week hasn't started.
  - No reminder on a day you've already voted.
- **Also:** a morning digest, the Sunday check-in nudge, and the monthly life check.
- Everything is planned a week ahead on the phone and re-planned on each change.

### AI
- Apple's on-device model, no API keys.
- Every surface offers a hand-off prompt for Claude with the full context. Habit design is hand-off only.
- Prompts live in `AI/Prompts.swift`, most of them ported word for word from the web app.

### Statistics (Body and per-habit effect)
- **Body: "does this habit move this number?"** requires a minimum sample on both sides and uses a seeded permutation test. Results are always worded as associations ("you might train on days you already feel good").
- **Body-only insights** add a false-discovery correction, because many patterns are tested at once.

---

## 6. Data model (main entities)

| Entity | Key fields |
|---|---|
| `Profile` | Time zone, notification switches, anchor limit, AI personal context, "how you work", cached insights. |
| `Habit` | **Sentence:** `action`, `title` (identity), `cueType` and its value (`anchorRoutine` / `cueTime` / `cueLocation`). **Day-to-day:** `failSafeAction`, schedule (`scheduleType`, `scheduleDays`, `timesPerWeek`), reminder. **Type and status:** `kind` (build/break) and `breakMode`, `isAnchor`, `pausedAt`, `archivedAt`, `masteredAt`. **Extras:** Health link fields, why, celebration, temptation bundle, setback plans (JSON), `checkStyle` (hold/yesno). |
| `Phase` | `phaseNumber`, `targetText` (the amount), `targetCount` (votes before the check; 0 = lifelong), `status` (active/locked/ready/graduated), `dailyLimit` (taper), `definitionOfDone` (shown for break habits only). |
| `HabitLog` | `date`, `status` (target/failsafe/miss), `quantity` (taper), `goldilocks`, `missReasons`, `missNote`, `source` (`health` for auto-ticks). |
| `AutomaticityCheck` | the four scores, `mean`, `passed`, linked phase. |
| `LifeDomain`, `DomainRating`, `LifeValue`, `Goal` | The Compass. |
| `CheckIn` | Weekly review answers and status (completed/skipped). |
| `BodyDay`, metric links | Health and Garmin daily records. |
| Coach conversations | Saved chats. |

---

## 7. Recent changes (5 Dec 2026), for context

- **New-habit flow** rebuilt around the four-blank sentence and the composer. Apple Intelligence co-design was replaced by a Claude hand-off.
- **Simpler fields:** "Done when", the yes/no picker and the "word on focus" are gone. The amount and the 2-minute version are optional.
- **Lifelong** Automaticity Check option added. Fixed a bug where taps on "times per week" and the check length didn't register.
- **Today:** cards read as the sentence, the day picker was added, and the daily quote was removed.
- **Hall of Fame** added.

---

## 8. Questions for an auditor

Places where the design or the code is open to challenge. Each is a real question, not a known bug.

1. **The fail-safe counts as a full vote toward stepping up.** A habit done only as the 2-minute version still reaches its Automaticity Check. Is that right, or should the amount have to be met to graduate?
2. **Health ticks count toward the check too.** A backfilled day you didn't consciously log still advances the step.
3. **The Goldilocks rating is collected but never used.** Either use it (for example, suggest adjusting the amount) or stop asking.
4. **Yes/no habits.** The picker was removed, but existing yes/no habits still show yes/no buttons, and the only way to change one back is the Claude paste.
5. **Delete and Hall of Fame share `archivedAt`.** That works because every live filter already excludes archived habits. But "archived" counts in Settings now include mastered habits, and any future code that treats archived as "deleted" will get mastered habits wrong.
6. **The amount is free text.** Durations read as "for 8 minutes" and counts as "10 pages", but anything else ("start at 9:30pm") falls back to a dot. There's no structured unit, so nothing can check the amount was met.
7. **Lifelong habits never graduate,** so they rely on you inducting them by hand. Is there a better signal, such as an Automaticity Check offered every N weeks without changing the amount?
8. **The 6-habit cap includes paused habits.** Is pausing meant to free a slot?
9. **"Showing up" counts live habits only, while "Votes" now includes mastered ones.** The two stats use different populations.
10. **The identity is stored in `title`,** and older habits use "I am someone who…" while new ones use "an active person". Display code strips "I am" to cope. Consider migrating old titles or adding a separate identity field.
11. **Single source of truth is iCloud.** Backups are manual. CloudKit is in the development environment, not production, which matters if the app is ever distributed.
12. **Edits are limited to the last 7 days.** That's deliberate, but a week away from the phone can't be logged afterwards.
13. **The check-in card stays on Today all week until it's done.** Is that a helpful nudge or clutter? Should it show only from Saturday or Sunday?
14. **Copy and tone:** the sentence, card and prompts are now quite wordy. Is Today still a quick push to act?
15. **The rest of the AI still runs on-device** (coach, Compass helper, check-in, insights), while habit design is hand-off only. Is that split intended long-term?
16. **Accessibility:** hold-to-vote has VoiceOver actions. Check that the composer and the tappable sentence (built from links) are fully usable with VoiceOver and large text.

---

## 9. Where things live

| Area | Files |
|---|---|
| Today | `Features/Today/LaunchpadView.swift`, `HabitRowView.swift` (card), `HabitCardView.swift` (detail), `Sheets.swift`, `WeekStripView.swift`, `Domain/TodayState.swift` |
| New habit | `Features/Architect/ArchitectView.swift` (sentence, composer, details), `Domain/HabitDesign.swift` |
| Rules | `Domain/DailyLoop.swift` (votes, checks, phases, pause, Hall of Fame), `Domain/Schedule.swift`, `Domain/Compound.swift`, `Domain/Momentum.swift` |
| Compass | `Features/Compass/CompassView.swift`, `Domain/Compass.swift` |
| Momentum | `Features/Momentum/*`, including `HallOfFameView.swift` |
| Check-in | `Features/CheckIn/CheckInViews.swift`, `Domain/CheckInPack.swift` |
| AI | `AI/AIEngine.swift`, `AI/AIFeatures.swift`, `AI/Prompts.swift`, `AI/ChatViews.swift` (hand-off), `AI/BookIndex.swift` |
| Health | `Health/*`, `Domain/HealthLink.swift`, `Domain/HabitEffect.swift`, `Domain/BodyInsights.swift`, `Domain/Stats.swift` |
| Platform | `App/*` (CloudKit sync, widget bridge, notifications), `Domain/Reminders.swift`, `Models/Models.swift` |
| Tests | `ios/OnePercentTests` — 53 tests, including golden tests against the original TypeScript |
