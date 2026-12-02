import SwiftUI
import SwiftData
import UIKit

/// Hooks used only by the automated UI tests (launch argument `-uitest`).
/// The app then keeps its data in memory and can import a Sorted CSV handed over by the test.
enum UITestSupport {
    static let isActive = ProcessInfo.processInfo.arguments.contains("-uitest")

    @MainActor private static var didSeed = false

    static func prepareLaunch() {
        guard isActive else { return }
        if let id = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: id)
        }
        MainActor.assumeIsolated {
            UIView.setAnimationsEnabled(false)
        }
    }

    /// Imports the CSV from `UITEST_SEED_CSV` once the card database is ready.
    @MainActor static func seedIfNeeded(index: CardIndex, context: ModelContext) {
        guard isActive, !didSeed, !index.isEmpty,
              let csv = ProcessInfo.processInfo.environment["UITEST_SEED_CSV"], !csv.isEmpty else { return }
        didSeed = true
        let rows = SortedCSV.parseRows(csv)
        _ = try? SortedCSV.importRows(rows, target: .keepStructure, index: index, context: context)
    }
}
