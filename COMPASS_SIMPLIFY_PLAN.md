# Compass simplification plan — values, now, heading, habits

Status: being built on branch `compass-rework` (28 Nov 2026).
Written 28 Nov 2026 from an audit of `Domain/Compass.swift`, `Features/Compass/CompassView.swift`, `AI/AIFeatures.swift`, `AI/Prompts.swift` and `Features/Architect/ArchitectView.swift`.

## Why

Compass today is a ~25-field worksheet across three tabs (A · Now, Z · Heading, B · First habit). It asks "why" in four places (goal why, habit why, success meaning, ideal identity), has no place for values, and about half of what you write is never read again by anything in the app. The only live thread is goals → habits.

**The rule for this rework: every field must feed something you'll see again. If nothing reads it, it goes.**

## The new shape — four layers, one question each

```
VALUES   (roots)    What matters most to me?           → a short list, editable
   ↓
NOW      (present)  How is each area of life, 1–5?     → per domain, re-rate anytime, monthly nudge if stale
   ↓
HEADING  (future)   Where do I want this area to go?   → goals per domain (as many as today); each goal's why = one of my values
   ↓
HABITS   (bridge)   What do I do day to day?           → anchors (limit in Settings) + other habits, 6 habits max overall

DOMAINS  → seeded with the current five; add / rename / reorder / archive anytime
```

## Decisions already made

- Anchor habits are a flag on the habit (`isAnchor`), not derived from values. **Already built** (branch `anchor-habits`): the limit is `Profile.anchorLimit`, default 3, adjustable 1–6 in Settings; lowering it never strips existing anchors. An anchor may or may not belong to a goal.
- **Where this plan and the current setup disagree, the current setup wins.**
- Domains are user-editable: add and remove later.
- "Now" is re-rated whenever I want, plus a monthly nudge only if I haven't rated in ~4 weeks.
- The weekly check-in stays as it is. It keeps "working well / not working / obstacles".

## Data model changes

All additive and CloudKit-safe: every property has a default, relationships optional, nothing `@Attribute(.unique)`. Run `xcodegen generate` after adding files.

### New models

**`LifeDomain`**
- `uid: String` — for the five seeded domains use the old keys (`health`, `career`, `relationships`, `money`, `mind`) so existing `Goal.domain` values point at the right row with **no migration**.
- `name: String`, `sortOrder: Int`, `archivedAt: Date?`, `createdAt: Date`
- Seed the five on launch if none exist. Add a `Dedupe` rule: one row per `uid` (two devices can both seed).

**`DomainRating`**
- `uid`, `domainUid: String`, `score: Int` (1–5), `note: String?`, `date: String` (local "YYYY-MM-DD"), `createdAt: Date`
- A new row every time I rate — never overwrite. Latest per domain = "Now". History is there for a trend line later.

**`LifeValue`**
- `uid`, `text: String`, `sortOrder: Int`, `archivedAt: Date?`, `createdAt: Date`
- Its own model rather than a JSON blob on `Profile`, so editing on Mac and phone doesn't become last-write-wins on the whole list.

### Changes to existing models

- **`Habit`**: `isAnchor: Bool = false` and **`Profile`**: `anchorLimit: Int = 3` — both already built.
- **`Goal`**: `domain` now holds a `LifeDomain.uid` (unchanged for existing data). Add `valueUid: String?`. Keep `whyText` in the data; show it only as a read-only note on goals that already have one.
- **`Profile`**: `ratingNudgeEnabled: Bool = true`.

### Old Compass data

Keep `CompassDraft` so old data and snapshots still decode and display. Stop showing and writing the cut fields (list below). Leave `profile.compassDraft` in place — don't delete anyone's old answers.

## The big simplification: edit goals directly

Today Compass edits goals inside a JSON draft and then syncs them into `Goal` rows on every autosave (700 ms debounce, id + legacy-title matching, shelving whatever isn't claimed). In the new page, **edit `Goal` rows directly** and drop the draft → goal sync for goals.

That removes:
- bug 1 below (Section B matching goals by title)
- the whole claim/shelve reconciliation loop
- the "title must be filled before it links" quirk

Snapshots then freeze the live state: values, latest rating per domain, active goals, plus the kept assessment bits.

## Screen: Compass becomes one page

No A/Z/B tabs. Top to bottom:

1. **Values** — chips across the top. Tap to edit, `+` to add, swipe/archive to remove.
2. **Anchors** — your anchor habits, labelled as the trunk ("these hold everything else up"). Read-only here; tap opens the habit.
3. **One row per active domain**
   - `Health   Now 3/5 · "Run a half by mid 2027" · 2 habits, 80% last 4 weeks` (with several goals, list each title)
   - Tap the row to expand: re-rate (1–5 + optional line), edit/add goals, pick each goal's value, see its habits, "Design a habit" (opens the Architect seeded with the goal).
   - A domain with no rating yet shows "Rate"; with no goal shows "No heading yet" — both fine to leave.
4. **Unassigned habits** — habits with no goal **or whose goal is shelved**. **Anchors are excluded.** An anchor that belongs to a goal shows under Anchors only, as on Today, and still counts in its domain row's habit numbers.
5. **How you work** (collapsed card) — best hours and past sticky habits. Kept because the Architect's interview and draft prompts read them.
6. **Menu (⋯)** — Manage domains · Saved snapshots · Start fresh.

### Manage domains
- Add, rename, reorder, archive. Archived domains are listed at the bottom with "Restore".
- **Archiving a domain with active goals:** confirm, then shelve those goals. **Their habits keep running** and drop into Unassigned.

### Rules enforced in code
- Anchor limit: `Profile.anchorLimit` (already enforced by `DailyLoop.setAnchor`).
- Existing 6-habit ceiling unchanged.
- No per-domain goal limit — same as today.

## What gets cut, moved or kept

| Current field | Fate |
|---|---|
| Dream big, what success means, ideal identity | Cut — folded into **Values** |
| Vision by domain, 6-month / 2-year / 10-year lines | Cut — folded into the domain's **goal** |
| Personal / professional contentment (+ why) | Replaced by per-domain **Now** ratings |
| Priorities | Cut — values + goals are the priorities |
| What's working, what isn't, obstacles | Cut from Compass — the **weekly check-in** owns these |
| Current system / ideal system | Cut — the Architect interview covers it |
| Goal "why it matters" | Replaced by a value tag (old text shown read-only) |
| Best hours, past sticky habits | **Kept**, moved to "How you work" |
| Snapshots | **Kept** |
| Start fresh | **Kept, changed** — see below |

## Monthly nudge

- One local notification: "How's life looking? Rate your areas." Opens Compass.
- Schedule it for **(date of latest rating + 28 days) at `checkInTime`**. Reschedule every time any rating is saved. If there are no ratings yet, schedule 28 days from first launch after this ships.
- Respects the master `remindersEnabled` switch and the new `ratingNudgeEnabled` toggle in Settings.
- iPhone only, like every other notification.

## AI changes

The Compass helper's three stage prompts (`reality`, `vision`, `first-step`) and the extraction are tied to A/Z/B and need rewriting.

- **One "talk it through" prompt** that is given: personal context, values, active domains, latest rating per domain, active goals and anchors. (Fixes bug 2: today it sees only personal context + assessment, so it can't see your goals.)
- **Extraction** returns `values[]`, `ratings[{domain, score, note}]`, `goals[{title, domain, value, timeframe}]`. The domain list in the prompt comes from live `LifeDomain` rows. **An unknown domain is dropped or asked about — never defaulted to "health"** (current behaviour in `PastedExtract`).
- **Merge** still never overwrites what's already filled in.
- **`assessmentJSON`** keeps feeding the Architect: best hours + sticky habits, and `contentment` now built from the latest domain ratings.
- **Coach and weekly check-in packs**: add one line for values and one for the latest Now ratings, so they're actually read. Keep it to a line each — on-device context is ~4k tokens (`AIEngine.promptBudget`).
- Hand-off JSON shapes updated to match.

## Bugs found in the audit (fixed by this plan)

1. **Section B finds goals by title, not id** (`CompassView.liveGoal`), across all goals including shelved ones. A shelved goal with the same title can get the new habit. → Gone once goals are edited directly. If shipping a fix before the rework: match `sourceId == g.id` and `status == "active"`.
2. **Compass AI can't see goals or vision** — only personal context + assessment are passed (`Prompts.compassSystem`). → Fixed by the new prompt.
3. **Habits on a shelved goal vanish from Compass** — not under a goal, not "unassigned". → Fixed by the new Unassigned rule.

Also fixing:
- **Start fresh pauses every habit linked to a goal** (`Compass.reset`). Change it to: archive values, shelve goals, clear the kept assessment bits. **Never pause habits.** Ratings history and snapshots stay.
- **Snapshot delete** happens on tap with no confirmation. Add a confirm.

## Tests

- The golden harness compares against the old web app's write routes. If Compass save/sync has golden cases in `OnePercentTests`, they will fail — that's a deliberate change. Retire or rewrite those cases; don't "fix" the code back to match.
- Weekly check-in is untouched, so its golden cases should keep passing.
- New unit tests: domain seed + dedupe, archive-domain shelves goals but leaves habits running, nudge date calculation, extraction drops unknown domains, Start fresh never pauses habits.

## Build order

1. Models: `LifeDomain`, `DomainRating`, `LifeValue`, `Goal.valueUid`, `Profile.ratingNudgeEnabled`. Seed + dedupe.
2. New one-page Compass (values, anchors, domain rows, unassigned, how you work). Edit goals directly.
3. Manage domains sheet (add / rename / reorder / archive / restore).
4. Ratings: re-rate in the row, monthly nudge, Settings toggle.
5. Start fresh + snapshot changes.
6. AI: new Compass prompt, extraction, hand-off, value/rating lines in coach and check-in packs.
7. Tests.
8. Before any TestFlight build: deploy the CloudKit schema to production (new models and fields, plus `Habit.isAnchor` and `Profile.anchorLimit`).

## Answered (28 Nov 2026)

1. **Nudge with no ratings yet:** 28 days after `Profile.createdAt`. No new field.
2. **Archived values:** a goal keeps showing its old value, greyed out, until you pick a new one.
3. **Check-in pack:** yes, add the value and rating lines; rewrite the prompt golden tests to match.
4. **Order:** build the whole plan now (bugs are fixed as part of it), on branch `compass-rework`.

## Out of scope for now

Tree visual, the domino (habit → habit) analysis in Momentum, seasons, a ratings trend chart. The data above is enough to add any of them later without another model change.
