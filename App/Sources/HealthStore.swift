import Foundation
import HealthKit

@MainActor
final class HealthStore: ObservableObject {
    @Published var summary: String?
    let available = HKHealthStore.isHealthDataAvailable()
    private let store = HKHealthStore()

    private var types: Set<HKObjectType> {
        var set = Set<HKObjectType>()
        if let t = HKObjectType.quantityType(forIdentifier: .restingHeartRate) { set.insert(t) }
        if let t = HKObjectType.quantityType(forIdentifier: .stepCount) { set.insert(t) }
        set.insert(HKObjectType.categoryType(forIdentifier: .sleepAnalysis)!)
        return set
    }

    func connect() async {
        guard available else { return }
        do {
            try await store.requestAuthorization(toShare: [], read: types)
        } catch {
            summary = "Health access unavailable."
            return
        }
        guard let type = HKObjectType.quantityType(forIdentifier: .restingHeartRate) else { return }
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)
        let sample: HKQuantitySample? = await withCheckedContinuation { cont in
            let q = HKSampleQuery(sampleType: type, predicate: nil, limit: 1, sortDescriptors: [sort]) { _, results, _ in
                cont.resume(returning: results?.first as? HKQuantitySample)
            }
            store.execute(q)
        }
        if let sample {
            let bpm = sample.quantity.doubleValue(for: HKUnit.count().unitDivided(by: .minute()))
            summary = "Latest resting heart rate \(Int(bpm)) bpm"
        } else {
            summary = "No Health data shared."
        }
    }
}
