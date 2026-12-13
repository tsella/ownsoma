import SwiftUI

/// Single source of truth for user-configured anatomical silhouette overrides
/// (`GaitProfileOverrides`), consolidating the four `UserDefaults` keys shared across
/// `SettingsView`, `GaitBiomechanicsCardView`, and `DexaBodyCompositionCardView`.
@MainActor
final class BodyProfileStore: ObservableObject {
    static let shared = BodyProfileStore()

    private let defaults: UserDefaults

    @Published var overrides: GaitProfileOverrides {
        didSet {
            guard overrides != oldValue else { return }
            persist(overrides)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.overrides = Self.load(from: defaults)
    }

    var overridesBinding: Binding<GaitProfileOverrides> {
        Binding(
            get: { self.overrides },
            set: { self.overrides = $0 }
        )
    }

    func resetToHealthData() {
        var next = overrides
        next.resetToHealthData()
        overrides = next
    }

    func reload() {
        overrides = Self.load(from: defaults)
    }

    private static func load(from defaults: UserDefaults) -> GaitProfileOverrides {
        GaitProfileOverrides(
            formRaw: defaults.string(forKey: GaitProfileOverrides.formStorageKey) ?? "auto",
            buildRaw: defaults.string(forKey: GaitProfileOverrides.buildStorageKey) ?? "auto",
            heightCmRaw: defaults.double(forKey: GaitProfileOverrides.heightStorageKey),
            weightKgRaw: defaults.double(forKey: GaitProfileOverrides.weightStorageKey)
        )
    }

    private func persist(_ value: GaitProfileOverrides) {
        defaults.set(value.formRawValue, forKey: GaitProfileOverrides.formStorageKey)
        defaults.set(value.buildRawValue, forKey: GaitProfileOverrides.buildStorageKey)
        defaults.set(value.heightRawValue, forKey: GaitProfileOverrides.heightStorageKey)
        defaults.set(value.weightRawValue, forKey: GaitProfileOverrides.weightStorageKey)
    }
}
