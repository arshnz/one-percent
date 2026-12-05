import Foundation
import SwiftData
#if os(iOS)
import HealthKit

// Apple Health in place of the Garmin collector. Reads what Health holds —
// written by an Apple Watch, by Garmin Connect, or any other app — and folds it
// into one BodyDay per local date (source "health"). The imported Garmin
// history stays as it was; where both exist for a day, the analyses prefer
// Health field by field.
//
// What Health can't supply: Body Battery and Garmin's stress score. Those
// panels keep showing the imported history and say so.
@MainActor
enum HealthSync {
    static let store = HKHealthStore()
    private static let lastSyncKey = "health-last-sync"

    static var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    static var lastSync: Date? {
        get { UserDefaults.standard.object(forKey: lastSyncKey) as? Date }
        set { UserDefaults.standard.set(newValue, forKey: lastSyncKey) }
    }

    private static var readTypes: Set<HKObjectType> {
        // Mindful sessions, stand hours, water, energy and weight are for
        // Health-linked habits (HealthHabits).
        var s: Set<HKObjectType> = [HKCategoryType(.sleepAnalysis), HKWorkoutType.workoutType(),
                                    HKCategoryType(.mindfulSession), HKCategoryType(.appleStandHour)]
        for q: HKQuantityTypeIdentifier in [.restingHeartRate, .heartRateVariabilitySDNN, .stepCount, .appleExerciseTime, .respiratoryRate, .heartRate,
                                            .dietaryWater, .activeEnergyBurned, .bodyMass] {
            s.insert(HKQuantityType(q))
        }
        return s
    }

    /// Ask once; iOS remembers. Health never says whether read access was
    /// granted (privacy), so an empty result just means "nothing to read".
    static func requestAccess() async throws {
        try await store.requestAuthorization(toShare: [], read: readTypes)
    }

    /// Pull the last `days` days (a year on first sync, a few days after).
    @discardableResult
    static func sync(_ ctx: ModelContext, tz: String, now: Date = Date()) async throws -> Int {
        guard isAvailable else { return 0 }
        let days = lastSync == nil ? 365 : 7
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: tz) ?? .current
        let end = now
        let start = cal.startOfDay(for: now.addingTimeInterval(-Double(days) * 86_400))

        // In sequence: each query is quick, and HealthKit serves them from one store.
        let sl = try await sleepNights(from: start.addingTimeInterval(-86_400), to: end, tz: tz)
        let r = try await daily(.restingHeartRate, .discreteAverage, HKUnit.count().unitDivided(by: .minute()), start, end, cal)
        let h = try await daily(.heartRateVariabilitySDNN, .discreteAverage, .secondUnit(with: .milli), start, end, cal)
        let st = try await daily(.stepCount, .cumulativeSum, .count(), start, end, cal)
        let ex = try await daily(.appleExerciseTime, .cumulativeSum, .minute(), start, end, cal)
        let rs = try await daily(.respiratoryRate, .discreteAverage, HKUnit.count().unitDivided(by: .minute()), start, end, cal)
        let mn = try await daily(.heartRate, .discreteMin, HKUnit.count().unitDivided(by: .minute()), start, end, cal)
        let mx = try await daily(.heartRate, .discreteMax, HKUnit.count().unitDivided(by: .minute()), start, end, cal)
        let wo = try await workoutsBetween(start, end)

        let existing = try ctx.fetch(FetchDescriptor<BodyDay>(predicate: #Predicate { $0.source == "health" }))
        var byDate = Dictionary(existing.map { ($0.date, $0) }, uniquingKeysWith: { a, _ in a })
        let dates = Set(sl.keys).union(r.keys).union(h.keys).union(st.keys).union(ex.keys).union(rs.keys).union(mn.keys).union(mx.keys)
        for date in dates {
            let d = byDate[date] ?? {
                let n = BodyDay(date: date, source: "health")
                ctx.insert(n)
                byDate[date] = n
                return n
            }()
            if let s = sl[date] {
                d.sleepMinutes = s.asleep
                d.deepMinutes = s.deep
                d.remMinutes = s.rem
                d.sleepStartMin = s.startMin
                d.sleepEndMin = s.endMin
                d.awakeCount = s.awakenings
            }
            d.restingHr = r[date].map { Int($0.rounded()) } ?? d.restingHr
            d.hrvNight = h[date].map { Int($0.rounded()) } ?? d.hrvNight
            d.steps = st[date].map { Int($0.rounded()) } ?? d.steps
            d.activeMinutes = ex[date].map { Int($0.rounded()) } ?? d.activeMinutes
            d.respirationAvg = rs[date] ?? d.respirationAvg
            d.minHeartRate = mn[date].map { Int($0.rounded()) } ?? d.minHeartRate
            d.maxHeartRate = mx[date].map { Int($0.rounded()) } ?? d.maxHeartRate
            d.fetchedAt = now
        }

        let known = Set(try ctx.fetch(FetchDescriptor<BodyActivity>()).map(\.externalId))
        for w in wo where !known.contains(w.uuid.uuidString) {
            let a = BodyActivity()
            a.source = "health"
            a.externalId = w.uuid.uuidString
            a.type = Self.typeName(w.workoutActivityType)
            a.startedAt = w.startDate
            a.localDate = LocalDate.of(w.startDate, tz: tz)
            a.durationSec = Int(w.duration)
            a.distanceM = w.totalDistance?.doubleValue(for: .meter())
            ctx.insert(a)
        }
        try ctx.save()
        lastSync = now
        return dates.count
    }

    // MARK: Queries

    static func daily(_ id: HKQuantityTypeIdentifier, _ option: HKStatisticsOptions, _ unit: HKUnit,
                              _ start: Date, _ end: Date, _ cal: Calendar) async throws -> [String: Double] {
        let type = HKQuantityType(id)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
        let descriptor = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: type, predicate: predicate),
            options: option, anchorDate: cal.startOfDay(for: start), intervalComponents: DateComponents(day: 1)
        )
        let collection = try await descriptor.result(for: store)
        var out: [String: Double] = [:]
        let f = DateFormatter()
        f.calendar = cal
        f.timeZone = cal.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        collection.enumerateStatistics(from: start, to: end) { stats, _ in
            let q: HKQuantity? = switch option {
            case .cumulativeSum: stats.sumQuantity()
            case .discreteMin: stats.minimumQuantity()
            case .discreteMax: stats.maximumQuantity()
            default: stats.averageQuantity()
            }
            if let q { out[f.string(from: stats.startDate)] = q.doubleValue(for: unit) }
        }
        return out
    }

    struct Night: Equatable {
        var asleep = 0, deep = 0, rem = 0
        var startMin: Int?
        var endMin: Int?
        var awakenings = 0
    }

    enum SleepKind: Equatable { case deep, rem, otherAsleep, awake }

    struct RawSleepSample: Equatable {
        let start: Date
        let end: Date
        let kind: SleepKind
    }

    /// Merge overlapping `[start, end]` intervals and return total minutes.
    static func mergedMinutes(_ intervals: [(Date, Date)]) -> Int {
        let valid = intervals.filter { $0.1 > $0.0 }.sorted { $0.0 < $1.0 }
        guard !valid.isEmpty else { return 0 }
        var merged: [(Date, Date)] = [valid[0]]
        for (s, e) in valid.dropFirst() {
            if s <= merged[merged.count - 1].1 {
                if e > merged[merged.count - 1].1 { merged[merged.count - 1].1 = e }
            } else {
                merged.append((s, e))
            }
        }
        let secs = merged.reduce(0.0) { $0 + $1.1.timeIntervalSince($1.0) }
        return Int((secs / 60).rounded())
    }

    /// Cluster sleep samples into contiguous nights (gap ≤ 3h), credit each
    /// night to the morning it ended on, and union overlapping intervals so
    /// multiple sources (Apple Watch + Garmin/iPhone) never double-count.
    static func aggregateSleep(_ raw: [RawSleepSample], tz: String) -> [String: Night] {
        let sorted = raw.filter { $0.end > $0.start }.sorted { $0.start < $1.start }
        guard !sorted.isEmpty else { return [:] }

        let maxGap: TimeInterval = 3 * 3600
        var clusters: [[RawSleepSample]] = []
        var current: [RawSleepSample] = [sorted[0]]
        var clusterEnd = sorted[0].end
        for s in sorted.dropFirst() {
            if s.start.timeIntervalSince(clusterEnd) <= maxGap {
                current.append(s)
                if s.end > clusterEnd { clusterEnd = s.end }
            } else {
                clusters.append(current)
                current = [s]
                clusterEnd = s.end
            }
        }
        clusters.append(current)

        var nights: [String: Night] = [:]
        var nightAsleep: [String: [(Date, Date)]] = [:]
        var nightDeep: [String: [(Date, Date)]] = [:]
        var nightRem: [String: [(Date, Date)]] = [:]
        var nightFirst: [String: Date] = [:]
        var nightLast: [String: Date] = [:]
        var nightAwake: [String: Int] = [:]

        for cluster in clusters {
            let asleepSamples = cluster.filter { $0.kind != .awake }
            guard let wakeEnd = asleepSamples.map(\.end).max(),
                  let sleepStart = asleepSamples.map(\.start).min() else { continue }
            let night = LocalDate.of(wakeEnd, tz: tz)
            for s in cluster {
                switch s.kind {
                case .deep:
                    nightDeep[night, default: []].append((s.start, s.end))
                    nightAsleep[night, default: []].append((s.start, s.end))
                case .rem:
                    nightRem[night, default: []].append((s.start, s.end))
                    nightAsleep[night, default: []].append((s.start, s.end))
                case .otherAsleep:
                    nightAsleep[night, default: []].append((s.start, s.end))
                case .awake:
                    nightAwake[night, default: 0] += 1
                }
            }
            if nightFirst[night].map({ sleepStart < $0 }) ?? true { nightFirst[night] = sleepStart }
            if nightLast[night].map({ wakeEnd > $0 }) ?? true { nightLast[night] = wakeEnd }
        }

        for (night, asleepIntervals) in nightAsleep {
            let asleep = mergedMinutes(asleepIntervals)
            guard asleep > 0 else { continue }
            nights[night] = Night(
                asleep: asleep,
                deep: mergedMinutes(nightDeep[night] ?? []),
                rem: mergedMinutes(nightRem[night] ?? []),
                startMin: nightFirst[night].map { LocalDate.minutesOfDay($0, tz: tz) },
                endMin: nightLast[night].map { LocalDate.minutesOfDay($0, tz: tz) },
                awakenings: nightAwake[night] ?? 0
            )
        }
        return nights
    }

    /// Sleep is credited to the morning it ends on — the date Garmin used.
    static func sleepNights(from start: Date, to end: Date, tz: String) async throws -> [String: Night] {
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: HKQuery.predicateForSamples(withStart: start, end: end))],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )
        let samples = try await descriptor.result(for: store)
        let raw: [RawSleepSample] = samples.compactMap { s in
            guard let v = HKCategoryValueSleepAnalysis(rawValue: s.value) else { return nil }
            let kind: SleepKind? = switch v {
            case .asleepDeep: .deep
            case .asleepREM: .rem
            case .asleepCore, .asleepUnspecified: .otherAsleep
            case .awake: .awake
            default: nil
            }
            return kind.map { RawSleepSample(start: s.startDate, end: s.endDate, kind: $0) }
        }
        return aggregateSleep(raw, tz: tz)
    }

    static func workoutsBetween(_ start: Date, _ end: Date) async throws -> [HKWorkout] {
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.workout(HKQuery.predicateForSamples(withStart: start, end: end))],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )
        return try await descriptor.result(for: store)
    }

    /// Workout types named the way the Garmin history named them.
    static func typeName(_ t: HKWorkoutActivityType) -> String {
        switch t {
        case .running: "running"
        case .walking: "walking"
        case .hiking: "hiking"
        case .cycling: "cycling"
        case .swimming: "lap_swimming"
        case .traditionalStrengthTraining, .functionalStrengthTraining: "strength_training"
        case .highIntensityIntervalTraining: "hiit"
        case .yoga: "yoga"
        case .cricket: "cricket"
        case .mindAndBody: "breathwork"
        case .rowing: "rowing"
        case .elliptical: "elliptical"
        default: "other"
        }
    }
}
#else
/// The Mac has no Apple Health. Body data arrives from the iPhone through
/// iCloud, so "last synced" is when the phone last read Health.
@MainActor
enum HealthSync {
    static let isAvailable = false

    static var lastSync: Date? {
        guard let ctx = ModelContextHolder.main else { return nil }
        var d = FetchDescriptor<BodyDay>(predicate: #Predicate { $0.source == "health" }, sortBy: [SortDescriptor(\.fetchedAt, order: .reverse)])
        d.fetchLimit = 1
        return (try? ctx.fetch(d))?.first?.fetchedAt
    }

    struct Unavailable: Error {}
    static func requestAccess() async throws { throw Unavailable() }
    @discardableResult
    static func sync(_ ctx: ModelContext, tz: String, now: Date = Date()) async throws -> Int { throw Unavailable() }
}
#endif
