//
//  HealthReader.swift
//  NotchitoPhone
//
//  Reads the day from Apple Health, and writes there the water logged on either device.
//

import Foundation
import HealthKit

final class HealthReader: Sendable {
    static var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }
    private let store = HKHealthStore()
    private let water = HKQuantityType(.dietaryWater)
    /// Marks the water that came from the Mac.
    private static let macKey = "NotchitoMac"
    private static let changing: [HKSampleType] = [HKQuantityType(.stepCount), HKQuantityType(.dietaryWater), HKQuantityType(.restingHeartRate),
                                                   HKQuantityType(.activeEnergyBurned), HKCategoryType(.sleepAnalysis), HKObjectType.workoutType()]

    func ask() async throws {
        let read: Set<HKObjectType> = Set(Self.changing).union([HKObjectType.activitySummaryType()])
        try await store.requestAuthorization(toShare: [water], read: read)
    }

    /// Calls back when something new is recorded, also with the app closed when iOS allows it.
    func watch(_ changed: @escaping @Sendable () async -> Void) {
        for type in Self.changing {
            store.execute(HKObserverQuery(sampleType: type, predicate: nil) { _, done, error in
                guard error == nil else { return done() }
                Task { await changed(); done() }
            })
            store.enableBackgroundDelivery(for: type, frequency: type == water ? .immediate : .hourly) { _, _ in }
        }
    }

    // MARK: - Reading

    /// Nothing when Apple Health is locked along with the iPhone.
    func today(now: Date = .now) async -> HealthDay? {
        let start = Calendar.current.startOfDay(for: now)
        var day = HealthDay(day: HealthDay.key(now), readAt: now)
        do {
            day.steps = try await Self.attempt { try await self.sum(.stepCount, .count(), from: start, to: now) }.map { Int($0) }
            day.water = try await Self.attempt { try await self.sum(.dietaryWater, .literUnit(with: .milli), from: start, to: now) }.map { Int($0.rounded()) }
            day.restingHeartRate = try await Self.attempt { try await self.lastRestingRate(now) }.map { Int($0.rounded()) }
            day.sleepMinutes = try await Self.attempt { try await self.sleep(before: now) }
            day.workouts = try await Self.attempt { try await self.workouts(from: start, to: now) } ?? []
            if let rings = try await Self.attempt({ try await self.rings(now) }) {
                if rings.activityMoveMode == .activeEnergy {
                    day.move = rings.activeEnergyBurned.doubleValue(for: .kilocalorie())
                    day.moveGoal = rings.activeEnergyBurnedGoal.doubleValue(for: .kilocalorie())
                }
                day.exercise = rings.appleExerciseTime.doubleValue(for: .minute())
                day.exerciseGoal = rings.exerciseTimeGoal?.doubleValue(for: .minute())
                day.stand = rings.appleStandHours.doubleValue(for: .count())
                day.standGoal = rings.standHoursGoal?.doubleValue(for: .count())
            }
        } catch { return nil }
        return day
    }

    private func sum(_ kind: HKQuantityTypeIdentifier, _ unit: HKUnit, from start: Date, to end: Date) async throws -> Double? {
        let predicate = HKSamplePredicate.quantitySample(type: HKQuantityType(kind), predicate: HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate))
        return try await HKStatisticsQueryDescriptor(predicate: predicate, options: .cumulativeSum).result(for: store)?.sumQuantity()?.doubleValue(for: unit)
    }

    /// One reading that fails leaves the others alone. Only a locked iPhone stops them all.
    private static func attempt<Value>(_ read: () async throws -> Value?) async throws -> Value? {
        do { return try await read() } catch let error as HKError where error.code == .errorDatabaseInaccessible { throw error } catch { return nil }
    }

    private func lastRestingRate(_ now: Date) async throws -> Double? {
        let predicate = HKSamplePredicate.quantitySample(type: HKQuantityType(.restingHeartRate), predicate: HKQuery.predicateForSamples(withStart: now.addingTimeInterval(-3 * 86400), end: now))
        let samples = try await HKSampleQueryDescriptor(predicates: [predicate], sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)], limit: 1).result(for: store)
        return samples.first?.quantity.doubleValue(for: .count().unitDivided(by: .minute()))
    }

    private func sleep(before now: Date) async throws -> Int? {
        let midnight = Calendar.current.startOfDay(for: now)
        let predicate = HKSamplePredicate.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: HKQuery.predicateForSamples(withStart: midnight.addingTimeInterval(-9 * 3600), end: now))
        let samples = try await HKSampleQueryDescriptor(predicates: [predicate], sortDescriptors: [SortDescriptor(\.startDate)]).result(for: store)
        let asleep = Set(HKCategoryValueSleepAnalysis.allAsleepValues.map(\.rawValue))
        let minutes = Self.length(of: samples.filter { asleep.contains($0.value) }.map { DateInterval(start: $0.startDate, end: $0.endDate) }) / 60
        return minutes < 1 ? nil : Int(minutes.rounded())
    }

    /// The watch and another app can record the same night: what overlaps counts once.
    static func length(of intervals: [DateInterval]) -> TimeInterval {
        var total = 0.0, end = Date.distantPast
        for interval in intervals.sorted(by: { $0.start < $1.start }) where interval.end > end {
            total += interval.end.timeIntervalSince(max(interval.start, end))
            end = interval.end
        }
        return total
    }

    private func workouts(from start: Date, to end: Date) async throws -> [HealthDay.Workout] {
        let predicate = HKSamplePredicate.workout(HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate))
        return try await HKSampleQueryDescriptor(predicates: [predicate], sortDescriptors: [SortDescriptor(\.startDate)], limit: 20).result(for: store).map { workout in
            let calories = workout.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie())
            return .init(kind: Self.kind(workout.workoutActivityType), start: workout.startDate, minutes: Int((workout.duration / 60).rounded()), calories: calories.map { Int($0.rounded()) })
        }
    }

    private func rings(_ now: Date) async throws -> HKActivitySummary? {
        var parts = Calendar.current.dateComponents([.era, .year, .month, .day], from: now)
        parts.calendar = Calendar.current
        let query = HKActivitySummaryQueryDescriptor(predicate: HKQuery.predicateForActivitySummary(with: parts))
        return try await query.result(for: store).first
    }

    /// The names the Mac knows. The rest shows as a workout.
    static func kind(_ type: HKWorkoutActivityType) -> String {
        switch type {
        case .walking: "walking"; case .running: "running"; case .cycling: "cycling"; case .traditionalStrengthTraining, .functionalStrengthTraining: "strength"
        case .coreTraining: "core"; case .yoga: "yoga"; case .pilates: "pilates"; case .swimming: "swimming"; case .highIntensityIntervalTraining: "hiit"
        case .cardioDance, .socialDance: "dance"; case .soccer: "soccer"; case .tennis: "tennis"; case .hiking: "hiking"; case .rowing: "rowing"
        case .elliptical: "elliptical"; case .stairs, .stairClimbing, .stepTraining: "stairs"
        default: "other"
        }
    }

    // MARK: - Water

    var canSaveWater: Bool { store.authorizationStatus(for: water) == .sharingAuthorized }

    func addWater(_ amount: Int) async throws { try await store.save(sample(amount, .now, [:])) }

    private func sample(_ amount: Int, _ date: Date, _ metadata: [String: Any]) -> HKQuantitySample {
        HKQuantitySample(type: water, quantity: HKQuantity(unit: .literUnit(with: .milli), doubleValue: Double(amount)), start: date, end: date, metadata: metadata)
    }

    /// The same change can arrive twice: the identifier makes Apple Health keep only one.
    func apply(_ changes: [WaterChange]) async {
        for change in changes {
            if change.isRemoval {
                _ = try? await store.deleteObjects(of: water, predicate: HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier, allowedValues: [change.id.uuidString]))
            } else if (1...5000).contains(change.amount) {
                try? await store.save(sample(change.amount, min(change.date, .now), [HKMetadataKeySyncIdentifier: change.id.uuidString, HKMetadataKeySyncVersion: 1, Self.macKey: true]))
            }
        }
    }

    /// Which waters of the Mac are in Apple Health.
    func macWater(now: Date = .now) async -> [UUID]? {
        let recent = HKQuery.predicateForSamples(withStart: now.addingTimeInterval(-8 * 86400), end: now.addingTimeInterval(60))
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [recent, HKQuery.predicateForObjects(from: .default())])
        let samples = try? await HKSampleQueryDescriptor(predicates: [.quantitySample(type: water, predicate: predicate)], sortDescriptors: []).result(for: store)
        return samples?.compactMap { sample in
            sample.metadata?[Self.macKey] == nil ? nil : (sample.metadata?[HKMetadataKeySyncIdentifier] as? String).flatMap(UUID.init)
        }
    }
}
