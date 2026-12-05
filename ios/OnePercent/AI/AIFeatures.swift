import SwiftUI
import SwiftData
import FoundationModels

// The AI surfaces, each a port of its web counterpart, and their registration
// into the slots the screens expose.

enum AIFeatures {
    /// Plug every AI surface into its screen. Called once at launch.
    @MainActor static func register() {
        CoachSlot.factory = { AnyView(CoachView()) }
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
        .onDisappear {
            // Clean up empty "New chat" rows if the user backed out without sending anything.
            if !busy && (conversation.messages ?? []).isEmpty && conversation.title == "New chat" {
                ctx.delete(conversation)
                try? ctx.save()
            }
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
        let context = Prompts.userContext(habits: habits, goals: goals, checkIns: checkIns, personalContext: profiles.first?.personalContext, now: Date(), tz: tz, compass: Compass.aiLines(ctx), includeDetails: true)
        // Half the room for the book, the rest for who they are.
        let passages = await BookIndex.passages(for: query, k: budget > 20_000 ? 6 : 3, budget: budget / 2, container: ctx.container)
        return Prompts.coachSystem(userContext: AIEngine.clip(context, to: budget / 3), passages: passages)
    }

    private func openHandOff() {
        let fallback = "What should I focus on next?"
        let typed = input.trimmed.nonEmpty
        let q = typed ?? messages.last(where: { $0.role == "user" })?.text ?? fallback
        var ms = messages
        if let p = typed {
            pendingQuestion = p
            ms.append(ChatMessage(role: "user", text: p))
        } else if ms.isEmpty {
            pendingQuestion = fallback
            ms.append(ChatMessage(role: "user", text: fallback))
        } else {
            pendingQuestion = nil
        }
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
                self.error = (error as? LocalizedError)?.errorDescription ?? "The coach couldn’t answer just now."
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
        if input.trimmed == question { input = "" }
        pendingQuestion = nil
    }
}

// MARK: - Habit design pasted back from Claude

/// The JSON Claude sends back from the habit-design hand-off. Every key is
/// optional: a key left out keeps what the form already has.
struct PastedHabitDesign: Decodable {
    var kind: String?
    var title, action, why, cueType, anchorRoutine, cueTime, cueLocation, failSafeAction: String?
    var targetText, definitionOfDone, celebration, temptationBundle: String?
    var breakMode, avoidTrigger, replacementAction, frictionDevice, nightstandRule: String?
    var checkStyle, checkQuestion, scheduleType, reminderTime: String?
    var reminderEnabled: Bool?
    var targetCount, dailyLimit, timesPerWeek: Int?
    var days: [Int]?
    var setbacks: [SetbackPlan]?
    var phases: [Step]?
    // Older hand-offs called the name this.
    var identityStatement: String?

    struct Step: Decodable {
        var targetText: String?
        var definitionOfDone: String?
        var targetCount: Int?
        var dailyLimit: Int?
    }

    static func parse(_ text: String) -> PastedHabitDesign? {
        guard let obj = PastedJSON.object(text) as? [String: Any],
              let data = try? JSONSerialization.data(withJSONObject: obj) else { return nil }
        return try? JSONDecoder().decode(PastedHabitDesign.self, from: data)
    }

    func apply(to d: inout HabitDraft) {
        func set(_ value: String?, _ field: inout String) { if let v = value?.trimmed.nonEmpty { field = v } }
        if let k = kind, ["build", "break"].contains(k) { d.kind = k }
        set(title ?? identityStatement, &d.title)
        set(action, &d.action)
        set(why, &d.whyText)
        if let c = cueType, ["habit_stack", "time", "location"].contains(c) { d.cueType = c }
        set(anchorRoutine, &d.anchorRoutine)
        if let t = cueTime?.trimmed.nonEmpty, LocalDate.parseHHMM(t) != nil { d.cueTime = t }
        set(cueLocation, &d.cueLocation)
        set(failSafeAction, &d.failSafeAction)
        set(targetText, &d.targetText)
        set(definitionOfDone, &d.definitionOfDone)
        set(celebration, &d.celebration)
        set(temptationBundle, &d.temptationBundle)
        if d.breaking {
            if let m = breakMode, ["abstain", "taper"].contains(m) { d.breakMode = m }
            set(avoidTrigger, &d.avoidTrigger)
            set(replacementAction, &d.replacementAction)
            set(frictionDevice, &d.frictionDevice)
            set(nightstandRule, &d.nightstandRule)
            if let l = dailyLimit { d.dailyLimit = max(0, l) }
        }
        if let s = checkStyle, ["hold", "yesno"].contains(s) { d.checkStyle = s }
        set(checkQuestion, &d.checkQuestion)
        if let t = targetCount { d.targetCount = min(max(0, t), 1000) }
        if let s = scheduleType, ["days", "weekly"].contains(s) { d.scheduleType = s }
        if let r = reminderEnabled { d.reminderEnabled = r }
        if let t = reminderTime?.trimmed.nonEmpty, LocalDate.parseHHMM(t) != nil { d.reminderTime = t }
        if let days { let clean = Array(Set(days.filter { (0...6).contains($0) })).sorted(); if !clean.isEmpty { d.days = clean } }
        if let n = timesPerWeek { d.timesPerWeek = min(max(1, n), 6) }
        if let setbacks, !setbacks.isEmpty { d.setbacks = Array(setbacks.prefix(3)) }
        if let phases, !phases.isEmpty, !d.ongoing {
            // Keep the uids of steps already saved, in order, so an edit updates
            // them rather than piling new ones behind.
            let uids = d.extraPhases.compactMap(\.uid)
            d.extraPhases = phases.prefix(4).enumerated().map { i, p in
                LadderStep(uid: i < uids.count ? uids[i] : nil, targetText: p.targetText ?? "", definitionOfDone: p.definitionOfDone ?? "",
                           targetCount: max(1, p.targetCount ?? 21), dailyLimit: max(0, p.dailyLimit ?? 0))
            }
        }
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

    static func clear() { UserDefaults.standard.removeObject(forKey: doneKey) }

    @MainActor static func run(_ ctx: ModelContext) async {
        guard AIEngine.status.isAvailable else { return }
        let defaults = UserDefaults.standard
        var done = Set(defaults.stringArray(forKey: doneKey) ?? [])
        let habits = (try? ctx.fetch(FetchDescriptor<Habit>(predicate: #Predicate { $0.archivedAt == nil }))) ?? []
        for h in habits where h.action?.trimmed.nonEmpty == nil && !done.contains(h.uid) {
            let target = h.sortedPhases.first { $0.status == "active" || $0.status == "ready" }?.targetText ?? ""
            var facts = ["Identity: \(h.title)", "Daily target: \(target)"]
            if let f = h.failSafeAction.trimmed.nonEmpty { facts.append("2-minute version: \(f)") }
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
