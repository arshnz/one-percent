import SwiftUI
import SwiftData
import FoundationModels

// The AI surfaces, each a port of its web counterpart, and their registration
// into the slots the screens expose.

enum AIFeatures {
    /// Plug every AI surface into its screen. Called once at launch.
    @MainActor static func register() {
        CoachSlot.factory = { AnyView(CoachView()) }
        BlueprintSlot.factory = { kind, goal, seed, apply in
            AnyView(BlueprintInterviewView(kind: kind, goal: goal, seed: seed, onApply: apply))
        }
        CompassAISlot.factory = { AnyView(CompassAIHelper()) }
    }
}

// MARK: - Insights

enum Insights {
    /// Re-read the data and cache fresh "What the data says" on the profile.
    @MainActor static func regenerate(_ ctx: ModelContext, now: Date = Date()) async throws {
        guard let p = try ctx.fetch(FetchDescriptor<Profile>()).first else { return }
        let prompt = Prompts.insightsPrompt(AIEngine.clip(pack(ctx, now: now, tz: p.timezone), to: AIEngine.promptBudget))
        let out = try await AIEngine.generate(InsightsOut.self, system: Prompts.insightsSystem, prompt: prompt)
        let items = out.insights.map(\.trimmed).filter { !$0.isEmpty }.prefix(5)
        p.momentumInsights = JSONText.encode(Array(items))
        p.momentumInsightsAt = now
        try ctx.save()
    }

    @MainActor static func pack(_ ctx: ModelContext, now: Date, tz: String) -> String {
        let habits = (try? ctx.fetch(FetchDescriptor<Habit>())) ?? []
        let checkIns = (try? ctx.fetch(FetchDescriptor<CheckIn>())) ?? []
        let goals = (try? ctx.fetch(FetchDescriptor<Goal>())) ?? []
        return Prompts.insightsPack(habits: habits, checkIns: checkIns, goals: goals, now: now, tz: tz,
                                    wearable: Prompts.wearableBlock?(now, tz) ?? "")
    }

    @MainActor static func handOff(_ ctx: ModelContext, tz: String) -> HandOff {
        HandOff(title: "Hand off your insights", prompt: HandOff.compose(
            system: Prompts.insightsSystem,
            body: Prompts.insightsPrompt(pack(ctx, now: Date(), tz: tz)) + "\n\nReply with the insights only, one per line."
        ), pasteLabel: "Paste the insights (one per line)")
    }
}

// MARK: - Habit Coach

struct CoachView: View {
    @Environment(\.modelContext) private var ctx
    @Environment(Toasts.self) private var toasts
    @Query(sort: \CoachConversation.lastMessageAt, order: .reverse) private var conversations: [CoachConversation]

    @State private var open: CoachConversation?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Label(caps("Habit coach"), systemImage: "graduationcap").font(.eyebrow).capsTracking(1.4).foregroundStyle(Theme.faint)
                Text("Ask the coach").font(.ui(26, weight: .semibold)).tracking(-0.5).foregroundStyle(Theme.ink)
                Text("Answers grounded in Atomic Habits and your own habits, goals and recent weeks.").font(.ui(14)).foregroundStyle(Theme.ink2)
            }
            Button {
                let c = CoachConversation()
                ctx.insert(c)
                try? ctx.save()
                open = c
            } label: { Label("New chat", systemImage: "plus") }
            .buttonStyle(PrimaryButtonStyle())

            if conversations.isEmpty {
                Text("No chats yet. Start one — ask anything about building or breaking a habit.").font(.ui(13)).foregroundStyle(Theme.faint)
            }
            ForEach(conversations) { c in
                Button { open = c } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.title).font(.ui(15, weight: .medium)).foregroundStyle(Theme.ink).lineLimit(1)
                            Text(c.lastMessageAt.formatted(.relative(presentation: .named))).font(.ui(12)).foregroundStyle(Theme.faint)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.ui(12)).foregroundStyle(Theme.faint)
                    }
                    .padding(14).card()
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("Delete chat", systemImage: "trash", role: .destructive) {
                        ctx.delete(c)
                        try? ctx.save()
                    }
                }
            }
        }
        .navigationDestination(item: $open) { CoachChatView(conversation: $0) }
    }
}

struct CoachChatView: View {
    let conversation: CoachConversation

    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Query private var profiles: [Profile]
    @Query private var habits: [Habit]
    @Query private var goals: [Goal]
    @Query private var checkIns: [CheckIn]

    @State private var input = ""
    @State private var streaming = ""
    @State private var asking = ""
    @State private var busy = false
    @State private var error: String?
    @State private var renaming = false
    @State private var newTitle = ""
    @State private var confirmDelete = false
    @State private var handOff: HandOff?

    private static let starters = [
        "How do I make a new habit stick?",
        "I keep breaking my streak — what should I do?",
        "How do I make a bad habit harder to do?",
        "What does the book say about motivation vs. systems?",
    ]

    private var messages: [ChatMessage] { conversation.sortedMessages.map { ChatMessage(role: $0.role, text: $0.text) } }
    private var tz: String { profiles.first?.timezone ?? TimeZone.current.identifier }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if messages.isEmpty {
                        Text("Ask about building or breaking a habit — the coach knows your habits, goals and recent weeks.")
                            .font(.ui(14)).foregroundStyle(Theme.ink2)
                        ForEach(Self.starters, id: \.self) { s in
                            Button { ask(s) } label: {
                                Text(s).font(.ui(14)).foregroundStyle(Theme.ink).frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(12).background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    ForEach(Array(conversation.sortedMessages.enumerated()), id: \.offset) { _, m in
                        MessageBubble(message: ChatMessage(role: m.role, text: m.text))
                    }
                    if busy {
                        MessageBubble(message: ChatMessage(role: "user", text: asking))
                        MessageBubble(message: ChatMessage(role: "model", text: streaming.isEmpty ? "…" : streaming), streaming: true)
                    }
                    if let error { Text(error).font(.ui(13)).foregroundStyle(Theme.red) }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(16)
            }
            .onChange(of: streaming) { proxy.scrollTo("end", anchor: .bottom) }
            .onChange(of: conversation.messages?.count) { proxy.scrollTo("end", anchor: .bottom) }
        }
        .background(Theme.bg)
        .safeAreaInset(edge: .bottom) { composer }
        .navigationTitle(conversation.title)
        .inlineTitle()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Hand off to another AI", systemImage: "arrow.up.forward.app") { openHandOff() }
                    Button("Rename", systemImage: "pencil") { newTitle = conversation.title; renaming = true }
                    Button("Delete chat", systemImage: "trash", role: .destructive) { confirmDelete = true }
                } label: { Image(systemName: "ellipsis.circle") }
                .accessibilityLabel("Chat options")
            }
        }
        .alert("Rename chat", isPresented: $renaming) {
            TextField("Title", text: $newTitle)
            Button("Save") {
                if let t = newTitle.trimmed.nonEmpty { conversation.title = String(t.prefix(120)); try? ctx.save() }
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete this chat?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { ctx.delete(conversation); try? ctx.save(); dismiss() }
        } message: { Text("This can’t be undone.") }
        .sheet(item: $handOff) { h in
            HandOffSheet(handOff: h) { reply in save(question: pendingQuestion ?? "", answer: reply) }
        }
    }

    @State private var pendingQuestion: String?

    private var composer: some View {
        VStack(spacing: 6) {
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Ask the coach anything about your habits…", text: $input, axis: .vertical)
                    .lineLimit(1...5)
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.line))
                Button { ask(input) } label: {
                    Image(systemName: "arrow.up").font(.ui(15, weight: .bold)).foregroundStyle(Theme.buttonText)
                        .frame(width: 40, height: 40).background(Theme.button, in: Circle())
                }
                .disabled(input.trimmed.isEmpty || busy)
                .opacity(input.trimmed.isEmpty || busy ? 0.4 : 1)
                .accessibilityLabel("Send")
            }
            HStack {
                AIStatusBadge()
                Spacer()
                Button { openHandOff() } label: { Label("Hand off", systemImage: "arrow.up.forward.app").font(.ui(12, weight: .medium)) }
                    .foregroundStyle(Theme.ink2)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(.bar)
    }

    private func systemPrompt(for query: String, budget: Int) async -> String {
        let context = Prompts.userContext(habits: habits, goals: goals, checkIns: checkIns, personalContext: profiles.first?.personalContext, now: Date(), tz: tz, compass: Compass.aiLines(ctx))
        // Half the room for the book, the rest for who they are.
        let passages = await BookIndex.passages(for: query, k: budget > 20_000 ? 6 : 3, budget: budget / 2, container: ctx.container)
        return Prompts.coachSystem(userContext: AIEngine.clip(context, to: budget / 3), passages: passages)
    }

    private func openHandOff() {
        let q = input.trimmed.nonEmpty ?? messages.last(where: { $0.role == "user" })?.text ?? "What should I focus on next?"
        pendingQuestion = input.trimmed.nonEmpty
        var ms = messages
        if let p = pendingQuestion { ms.append(ChatMessage(role: "user", text: p)) }
        let label = pendingQuestion == nil ? nil : "Paste their answer to save it in this chat"
        Task {
            let system = await systemPrompt(for: q, budget: 60_000)
            handOff = HandOff(title: "Hand off to another AI",
                              prompt: HandOff.compose(system: system, body: AIEngine.chatPrompt(ms, modelName: "Habit Coach", budget: 40_000)),
                              pasteLabel: label)
        }
    }

    private func ask(_ raw: String) {
        let q = raw.trimmed
        guard !q.isEmpty, !busy else { return }
        input = ""
        error = nil
        asking = q
        busy = true
        streaming = ""
        let budget = AIEngine.promptBudget
        let prompt = AIEngine.chatPrompt(messages + [ChatMessage(role: "user", text: q)], modelName: "Habit Coach", budget: budget / 2)
        Task {
            let system = await systemPrompt(for: q, budget: budget)
            var full = ""
            do {
                for try await partial in AIEngine.stream(system: system, prompt: prompt) {
                    full = partial
                    streaming = partial
                }
                // Persist the exchange only on a reply, so a failed turn
                // leaves no orphaned question.
                if !full.isEmpty { save(question: q, answer: full) }
            } catch {
                self.error = (error as? LocalizedError)?.errorDescription
                input = q
            }
            busy = false
            streaming = ""
        }
    }

    private func save(question: String, answer: String) {
        guard !question.isEmpty, !answer.isEmpty else { return }
        let now = Date()
        let u = CoachMessage(role: "user", text: question)
        u.createdAt = now
        let m = CoachMessage(role: "model", text: answer)
        m.createdAt = now.addingTimeInterval(0.001)
        ctx.insert(u); ctx.insert(m)
        u.conversation = conversation
        m.conversation = conversation
        conversation.lastMessageAt = now
        if conversation.title == "New chat" { conversation.title = Prompts.deriveTitle(question) }
        try? ctx.save()
        pendingQuestion = nil
    }
}

// MARK: - Blueprint interview

struct BlueprintInterviewView: View {
    let kind: String
    let goal: Goal?
    let seed: String?
    let onApply: (HabitDraft) -> Void

    @Query private var profiles: [Profile]
    @State private var open = false
    @State private var messages: [ChatMessage] = []
    @State private var streaming = false
    @State private var drafting = false
    @State private var error: String?
    @State private var handOff: HandOff?

    private var breaking: Bool { kind == "break" }
    private var opener: String {
        breaking
            ? "Let's design your way out of this properly — a plan you'll actually keep. First, the honest question: what's the real problem this habit is solving for you? What do you get from it in the moment?"
            : "Let's co-design this habit so it's genuinely yours. First, the real question underneath it: what problem is this habit actually solving for you — what do you want it to change?"
    }
    private var userTurns: Int { messages.filter { $0.role == "user" }.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Co-design it with AI", systemImage: "bubble.left.and.text.bubble.right").font(.ui(15, weight: .semibold))
                Spacer()
                if open { Button("Minimize") { open = false }.font(.ui(13)) }
            }
            Text(breaking ? "A few quick questions and I'll draft the whole plan — in your own words — for you to review below."
                 : "Answer a few questions and I'll draft the whole blueprint — in your own words — for you to review and tweak below.")
                .font(.ui(13)).foregroundStyle(Theme.ink2)
            if open {
                GuidedChatView(messages: $messages, modelName: "Interviewer", system: system, placeholder: "Type your answer…", onStreamingChange: { streaming = $0 })
                if let error { Text(error).font(.ui(13)).foregroundStyle(Theme.red) }
                HStack {
                    Button { draft() } label: {
                        Label(drafting ? "Drafting…" : "Draft it", systemImage: "sparkles")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(userTurns < 2 || streaming || drafting)
                    .opacity(userTurns < 2 || streaming || drafting ? 0.4 : 1)
                    Button { handOff = draftHandOff() } label: { Image(systemName: "arrow.up.forward.app") }
                        .buttonStyle(SecondaryButtonStyle()).frame(width: 60)
                        .accessibilityLabel("Hand off the draft")
                }
                if userTurns < 2 { Text("Answer a couple of questions first.").font(.ui(12)).foregroundStyle(Theme.faint) }
            } else {
                Button("Start co-design") { open = true }.buttonStyle(SecondaryButtonStyle())
            }
        }
        .padding(18)
        .card()
        .onAppear {
            guard messages.isEmpty else { return }
            messages = [ChatMessage(role: "model", text: opener)]
            // From the Compass: its rough sentence opens the interview.
            if let s = seed?.trimmed.nonEmpty {
                messages.append(ChatMessage(role: "user", text: s))
                open = true
            }
        }
        .sheet(item: $handOff) { h in
            HandOffSheet(handOff: h) { pasted in
                guard let obj = PastedJSON.object(pasted) as? [String: Any],
                      let data = try? JSONSerialization.data(withJSONObject: obj),
                      let b = try? JSONDecoder().decode(PastedBlueprint.self, from: data) else {
                    error = "That didn’t look like the blueprint JSON — try copying the whole reply."
                    return
                }
                onApply(b.draft(kind: kind, goal: goal))
            }
        }
    }

    private func system() -> String {
        Prompts.blueprintInterviewSystem(kind: kind, personalContext: profiles.first?.personalContext, assessment: profiles.first?.assessment, goalTitle: goal?.title)
    }

    private func draft() {
        drafting = true
        error = nil
        let budget = AIEngine.promptBudget
        let prompt = AIEngine.clip(Prompts.blueprintDraftPrompt(messages, personalContext: profiles.first?.personalContext, assessment: profiles.first?.assessment), to: budget)
        Task {
            do {
                let out = try await AIEngine.generate(BlueprintOut.self, system: Prompts.blueprintDraftSystem(kind: kind), prompt: prompt)
                var d = out.draft(kind: kind)
                d.goal = goal
                onApply(d)
            } catch {
                self.error = (error as? LocalizedError)?.errorDescription
            }
            drafting = false
        }
    }

    private func draftHandOff() -> HandOff {
        let body = Prompts.blueprintDraftPrompt(messages, personalContext: profiles.first?.personalContext, assessment: profiles.first?.assessment)
            + "\n\nReply with ONLY a JSON object with these keys: identityStatement, action (short imperative verb phrase, 1 to 3 words, e.g. Meditate), why, cueType (habit_stack|time|location), anchorRoutine, cueTime, cueLocation, failSafeAction, celebration, temptationBundle, nightstandRule"
            + (breaking ? ", breakMode (abstain|taper), avoidTrigger, replacementAction, frictionDevice" : "")
            + ", phases (array of {targetText, definitionOfDone, targetCount, dailyLimit})."
        return HandOff(title: "Hand off the blueprint", prompt: HandOff.compose(system: Prompts.blueprintDraftSystem(kind: kind), body: body), pasteLabel: "Paste the JSON they send back")
    }
}

/// A blueprint pasted back from another AI — every field optional.
struct PastedBlueprint: Decodable {
    var identityStatement, action, why, cueType, anchorRoutine, cueTime, cueLocation, failSafeAction: String?
    var celebration, temptationBundle, nightstandRule, breakMode, avoidTrigger, replacementAction, frictionDevice: String?
    var phases: [Step]?

    struct Step: Decodable {
        var targetText: String?
        var definitionOfDone: String?
        var targetCount: Int?
        var dailyLimit: Int?
    }

    func draft(kind: String, goal: Goal?) -> HabitDraft {
        let out = BlueprintOut(
            identityStatement: identityStatement ?? "", action: action ?? "", why: why ?? "", cueType: cueType ?? "habit_stack", anchorRoutine: anchorRoutine ?? "",
            cueTime: cueTime ?? "", cueLocation: cueLocation ?? "", failSafeAction: failSafeAction ?? "", celebration: celebration ?? "",
            temptationBundle: temptationBundle ?? "", nightstandRule: nightstandRule ?? "", breakMode: breakMode ?? "",
            avoidTrigger: avoidTrigger ?? "", replacementAction: replacementAction ?? "", frictionDevice: frictionDevice ?? "",
            phases: (phases ?? []).map { BlueprintPhase(targetText: $0.targetText ?? "", definitionOfDone: $0.definitionOfDone ?? "", targetCount: $0.targetCount ?? 14, dailyLimit: $0.dailyLimit ?? 0) }
        )
        var d = out.draft(kind: kind)
        d.goal = goal
        return d
    }
}

// MARK: - Compass helper

struct CompassAIHelper: View {
    @Environment(Toasts.self) private var toasts
    @Environment(\.modelContext) private var ctx
    @Query private var profiles: [Profile]
    @Query private var domains: [LifeDomain]
    @Query private var ratings: [DomainRating]
    @Query private var values: [LifeValue]
    @Query private var goals: [Goal]
    @Query(filter: #Predicate<Habit> { $0.archivedAt == nil }) private var habits: [Habit]
    @State private var open = false
    @State private var messages: [ChatMessage] = []
    @State private var pulling = false
    @State private var handOff: HandOff?

    private var areaNames: [String] { Compass.active(domains).map(\.name) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !open {
                Button { open = true } label: { Label("Talk it through with AI", systemImage: "sparkles").font(.ui(14, weight: .medium)) }
                    .foregroundStyle(Theme.accent)
            } else {
                HStack {
                    Label("Talk it through", systemImage: "message").font(.ui(13, weight: .semibold)).foregroundStyle(Theme.ink2)
                    Spacer()
                    Button { open = false } label: { Image(systemName: "xmark") }
                        .foregroundStyle(Theme.faint)
                        .accessibilityLabel("Close Compass helper")
                }
                GuidedChatView(messages: $messages, modelName: "Compass", system: system)
                HStack {
                    Button { pull() } label: { Label(pulling ? "Reading…" : "Pull answers into the Compass", systemImage: "arrow.down.doc") }
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(!messages.contains { $0.role == "user" } || pulling)
                    Button { handOff = extractHandOff() } label: { Image(systemName: "arrow.up.forward.app") }
                        .buttonStyle(SecondaryButtonStyle()).frame(width: 60)
                        .accessibilityLabel("Hand off Compass to another AI")
                }
                Text("Adds new values, goals and ratings from this chat. Nothing you’ve already filled in is changed.").font(.ui(12)).foregroundStyle(Theme.faint)
            }
        }
        .padding(16)
        .card()
        .onAppear { if messages.isEmpty { messages = [ChatMessage(role: "model", text: Prompts.compassOpener)] } }
        .sheet(item: $handOff) { h in
            HandOffSheet(handOff: h) { pasted in
                guard let obj = PastedJSON.object(pasted) as? [String: Any] else { toasts.error("That didn’t look like JSON."); return }
                merge(CompassPull(json: obj))
            }
        }
    }

    private func system() -> String {
        let latest = Compass.latest(ratings)
        let names = Dictionary(domains.map { ($0.uid, $0.name) }, uniquingKeysWith: { a, _ in a })
        let valueText = Dictionary(values.map { ($0.uid, $0.text) }, uniquingKeysWith: { a, _ in a })
        return Prompts.compassSystem(
            personalContext: profiles.first?.personalContext,
            values: Compass.activeValues(values).map(\.text),
            areas: Compass.active(domains).map { ($0.name, latest[$0.uid]?.score) },
            goals: goals.filter { $0.status == "active" }.sorted { $0.createdAt < $1.createdAt }
                .map { ($0.title, names[$0.domain] ?? $0.domain, $0.valueUid.flatMap { valueText[$0] }) },
            anchors: habits.filter(\.isAnchor).map(\.title),
            assessment: profiles.first?.assessment
        )
    }

    private func pull() {
        pulling = true
        let transcript = Prompts.transcript(messages, model: "COMPASS")
        let sys = Prompts.compassExtractSystem(areas: areaNames)
        Task {
            do {
                let ex = try await AIEngine.generate(CompassExtract.self, system: sys,
                                                     prompt: AIEngine.clip("Transcript:\n\n\(transcript)", to: AIEngine.promptBudget))
                merge(CompassPull(ex))
            } catch {
                toasts.error((error as? LocalizedError)?.errorDescription ?? "Could not read the chat.")
            }
            pulling = false
        }
    }

    private func extractHandOff() -> HandOff {
        HandOff(title: "Hand off the extraction", prompt: HandOff.compose(
            system: Prompts.compassExtractSystem(areas: areaNames),
            body: "Transcript:\n\n\(Prompts.transcript(messages, model: "COMPASS"))\n\nReply with ONLY a JSON object: {\"values\": [\"\"], \"ratings\": [{\"domain\", \"score\", \"note\"}], \"goals\": [{\"title\", \"domain\", \"value\", \"timeframe\"}]}"
        ), pasteLabel: "Paste the JSON they send back")
    }

    private func merge(_ pull: CompassPull) {
        let tz = profiles.first?.timezone ?? TimeZone.current.identifier
        do {
            let r = try Compass.merge(pull, profile: profiles.first, tz: tz, ctx: ctx)
            let skipped = r.skipped > 0 ? " \(r.skipped) skipped — their area isn’t one of yours." : ""
            if r.added == 0 {
                toasts.show("Nothing new to add yet.\(skipped)", icon: "safari")
            } else {
                let bits = [r.values > 0 ? "\(r.values) value\(r.values == 1 ? "" : "s")" : nil,
                            r.ratings > 0 ? "\(r.ratings) rating\(r.ratings == 1 ? "" : "s")" : nil,
                            r.goals > 0 ? "\(r.goals) goal\(r.goals == 1 ? "" : "s")" : nil].compactMap { $0 }
                toasts.show("Added \(bits.joined(separator: ", ")) — refine anything that isn’t quite you.\(skipped)")
            }
        } catch { toasts.error("Could not add that to your Compass.") }
    }
}

/// The Compass extraction, from the model or pasted JSON alike.
extension CompassPull {
    init(_ ex: CompassExtract) {
        values = ex.values
        ratings = ex.ratings.map { .init(domain: $0.domain, score: $0.score, note: $0.note) }
        goals = ex.goals.map { .init(title: $0.title, domain: $0.domain, value: $0.value, timeframe: $0.timeframe) }
    }

    init(json obj: [String: Any]) {
        values = (obj["values"] as? [Any] ?? []).compactMap { $0 as? String }
        ratings = (obj["ratings"] as? [[String: Any]] ?? []).compactMap { r in
            guard let d = r["domain"] as? String, let s = (r["score"] as? NSNumber)?.intValue else { return nil }
            return .init(domain: d, score: s, note: r["note"] as? String ?? "")
        }
        goals = (obj["goals"] as? [[String: Any]] ?? []).compactMap { g in
            guard let t = g["title"] as? String, let d = g["domain"] as? String else { return nil }
            return .init(title: t, domain: d, value: g["value"] as? String ?? "", timeframe: g["timeframe"] as? String ?? "")
        }
    }
}

// MARK: - Action backfill

@Generable
struct ActionOut {
    @Guide(description: "a short imperative verb phrase, 1 to 3 words, no numbers or times, e.g. Meditate, Go for a walk, Train, Skip the scroll")
    var action: String
}

/// Habits made before Today led with a verb have only an identity title.
/// Once per habit, ask the model for the action behind it. A habit the person
/// later clears by hand stays cleared — each uid is tried until it succeeds,
/// then never again.
enum ActionBackfill {
    private static let doneKey = "action-backfill-done"

    @MainActor static func run(_ ctx: ModelContext) async {
        guard AIEngine.status.isAvailable else { return }
        let defaults = UserDefaults.standard
        var done = Set(defaults.stringArray(forKey: doneKey) ?? [])
        let habits = (try? ctx.fetch(FetchDescriptor<Habit>(predicate: #Predicate { $0.archivedAt == nil }))) ?? []
        for h in habits where h.action?.trimmed.nonEmpty == nil && !done.contains(h.uid) {
            let target = h.sortedPhases.first { $0.status == "active" || $0.status == "ready" }?.targetText ?? ""
            var facts = ["Identity: \(h.title)", "Daily target: \(target)", "2-minute version: \(h.failSafeAction)"]
            if h.kind == "break" {
                facts.append("This is a habit being BROKEN. Name what they do instead, or the act of resisting.")
                if let r = h.replacementAction?.trimmed.nonEmpty { facts.append("Instead they will: \(r)") }
            }
            let system = "You turn a habit into the short command shown on a to-do card: an imperative verb phrase of 1 to 3 words, plain and specific, no numbers, no times, no punctuation."
            guard let out = try? await AIEngine.generate(ActionOut.self, system: system, prompt: facts.joined(separator: "\n")) else { continue }
            let raw: String = out.action.trimmed
            let action: String = raw.trimmingCharacters(in: CharacterSet(charactersIn: ".!"))
            guard !action.isEmpty, action.count <= 40 else { continue }
            let first: String = String(action.prefix(1)).uppercased()
            h.action = first + String(action.dropFirst())
            done.insert(h.uid)
        }
        try? ctx.save()
        defaults.set(Array(done), forKey: doneKey)
    }
}
