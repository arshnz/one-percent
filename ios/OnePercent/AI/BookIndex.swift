import Foundation
import NaturalLanguage
import SwiftData

// Retrieval for the Habit Coach: the book passages most relevant to a question.
// The web app embedded with Gemini and searched in pgvector; here the passages
// are embedded on-device with Apple's sentence embeddings, once, in the
// background, and searched by cosine similarity — 241 passages is small enough
// to scan. Everything here runs off the main thread on its own context.
enum BookIndex {
    nonisolated private static func vector(_ text: String) -> [Double]? {
        // Sentence embeddings work best on a passage's opening stretch.
        NLEmbedding.sentenceEmbedding(for: .english)?.vector(for: String(text.prefix(1500)))
    }

    nonisolated private static func encode(_ v: [Double]) -> Data {
        v.map { Float($0) }.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    nonisolated private static func decode(_ d: Data) -> [Float] {
        d.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }

    /// Embed any passages without a vector yet. Called at launch; cheap once done.
    nonisolated static func warm(_ container: ModelContainer) {
        Task.detached(priority: .utility) {
            let ctx = ModelContext(container)
            guard let chunks = try? ctx.fetch(FetchDescriptor<BookChunk>(predicate: #Predicate { $0.embedding == nil })), !chunks.isEmpty else { return }
            for c in chunks { if let v = vector(c.content) { c.embedding = encode(v) } }
            try? ctx.save()
        }
    }

    /// Original, app-authored summaries of the habit-building principles taught
    /// in One Percent's Theory screen — used when a fresh install has no imported
    /// BookChunk rows so the Coach is never left with "(no passages retrieved)".
    nonisolated static let builtInPrinciples: [(title: String, body: String)] = [
        ("Identity-Based Habits & Votes",
         "Lasting change starts with identity, not outcomes. Every repetition is a small vote for the kind of person you are becoming. You don't need a unanimous vote — just a majority of evidence over time."),
        ("The Four Laws of Behavior Change",
         "Every habit runs on a loop: Cue, Craving, Response, Reward. To build a good habit: (1) Make it obvious, (2) Make it attractive, (3) Make it easy, (4) Make it satisfying. To break a bad habit, invert them: make it invisible, unattractive, difficult, and unsatisfying."),
        ("Implementation Intentions & Habit Stacking",
         "Vague intentions fail; concrete cues stick. Pair the action with a specific time and place ('I will [action] at [time] in [place]') or stack it right after an existing automatic routine ('After I [current habit], I will [new habit]')."),
        ("Environment Design & Friction",
         "Behavior is shaped more by environment than willpower. Place cues for good habits in plain sight and reduce the steps required to start. For habits you want to break, hide the trigger and add deliberate friction between you and the urge."),
        ("Temptation Bundling & Craving",
         "Pair an action you need to do with something you genuinely enjoy (temptation bundling) so starting feels attractive. For breaking a habit, reframe the habit by naming its real cost clearly."),
        ("The Two-Minute Rule & Fail-Safe",
         "Scale a new habit down to a gateway version that takes under two minutes so showing up is effortless even on exhausted days. Mastering the art of showing up comes before optimizing duration or intensity."),
        ("Never Miss Twice",
         "Missing once is an accident; missing twice is the start of a new habit. Never let one skipped day turn into all-or-nothing guilt — cast a fail-safe vote on the very next scheduled day to protect the chain."),
        ("Plateau of Latent Potential & Compounding",
         "Habits compound quietly before producing visible breakthroughs. Early days can feel flat (the Valley of Disappointment), yet every rep is banked — progress isn't wasted, it is stored."),
        ("The Goldilocks Rule & Stepping Up",
         "Motivation peaks when a habit sits right at the edge of your current ability — neither boringly easy nor discouragingly hard. Stay on one phase until it feels automatic (measured by the 4-item SRBAI check), then step up gradually."),
        ("Immediate Reward & Celebration",
         "What gets immediately rewarded gets repeated. Because good habits pay off later, attach a small immediate celebration or visual vote right after finishing so your brain registers the win now."),
        ("Setback Planning (If-Then Plans)",
         "Obstacles are predictable — fatigue, travel, busy evenings, low mood. Decide in advance with concrete if-then plans ('If [obstacle], then I will [2-minute fallback]') so you don't negotiate with yourself when tired."),
        ("Breaking Bad Habits & Replacement",
         "You rarely eliminate a craving by willpower alone; you remove the cue, increase friction, and swap in a small replacement behavior when the urge hits. Taper caps or abstinence both count as clean-day votes."),
    ]

    /// The top `k` passages for a query, formatted as the coach expects, within
    /// a character budget. Falls back to built-in original framework principles
    /// on fresh installs without imported BookChunk rows.
    nonisolated static func passages(for query: String, k: Int, budget: Int, container: ModelContainer) async -> String {
        await Task.detached(priority: .userInitiated) {
            let ctx = ModelContext(container)
            let chunks = (try? ctx.fetch(FetchDescriptor<BookChunk>())) ?? []
            if !chunks.isEmpty, let q = vector(query) {
                let qn = sqrt(q.reduce(0) { $0 + $1 * $1 })
                let scored = chunks.compactMap { c -> (Double, String)? in
                    guard let e = c.embedding else { return nil }
                    let v = decode(e)
                    guard v.count == q.count else { return nil }
                    var dot = 0.0, vn = 0.0
                    for i in 0..<v.count { dot += Double(v[i]) * q[i]; vn += Double(v[i]) * Double(v[i]) }
                    return (dot / (sqrt(vn) * qn + 1e-9), c.content)
                }
                .sorted { $0.0 > $1.0 }
                .prefix(k)
                if !scored.isEmpty {
                    let per = max(400, budget / max(1, k))
                    return scored.enumerated()
                        .map { i, s in "[Passage \(i + 1)]\n\(clip(s.1, to: per))" }
                        .joined(separator: "\n\n")
                }
            }
            return fallbackPassages(for: query, k: k, budget: budget)
        }.value
    }

    nonisolated static func fallbackPassages(for query: String, k: Int, budget: Int) -> String {
        let picked: [(title: String, body: String)]
        if let q = vector(query) {
            let qn = sqrt(q.reduce(0) { $0 + $1 * $1 })
            let scored = builtInPrinciples.compactMap { card -> (Double, (title: String, body: String))? in
                guard let v = vector("\(card.title). \(card.body)"), v.count == q.count else { return nil }
                var dot = 0.0, vn = 0.0
                for i in 0..<v.count { dot += v[i] * q[i]; vn += v[i] * v[i] }
                return (dot / (sqrt(vn) * qn + 1e-9), card)
            }
            .sorted { $0.0 > $1.0 }
            .prefix(max(1, k))
            picked = scored.isEmpty ? Array(builtInPrinciples.prefix(max(1, k))) : scored.map(\.1)
        } else {
            // Keyword fallback when sentence embeddings aren't available (e.g. Simulator).
            let tokens = Set(query.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
            let ranked = builtInPrinciples.sorted { a, b in
                let sa = tokens.filter { "\(a.title) \(a.body)".lowercased().contains($0) }.count
                let sb = tokens.filter { "\(b.title) \(b.body)".lowercased().contains($0) }.count
                return sa > sb
            }
            picked = Array(ranked.prefix(max(1, k)))
        }
        let per = max(300, budget / max(1, picked.count))
        return picked.enumerated()
            .map { i, c in "[Framework \(i + 1): \(c.title)]\n\(clip(c.body, to: per))" }
            .joined(separator: "\n\n")
    }

    nonisolated private static func clip(_ s: String, to max: Int) -> String {
        s.count > max ? String(s.prefix(max)) + "…" : s
    }
}
