import Foundation

/// Canonical composite 0...100 sleep score calculator shared across iOS Day/W/M/Y views,
/// Readiness scoring, and Apple Watch cards so every surface agrees on the exact score
/// for the same night.
enum SleepScoreCalculator {
    // Tokenized clinical scoring weights and curve parameters
    static let durationWeight: Double = 0.60
    static let restorativeWeight: Double = 0.25
    static let efficiencyWeight: Double = 0.15

    static let targetDurationHours: Double = 7.75
    static let durationPenaltyPerHour: Double = 17.5
    static let durationMinScore: Double = 15.0

    static let baselineRestorativeShare: Double = 0.35
    static let baselineRestorativeScore: Double = 85.0
    static let restorativeSlope: Double = 150.0
    static let restorativeMinScore: Double = 40.0

    static let targetEfficiency: Double = 0.92
    static let efficiencyPenaltySlope: Double = 280.0
    static let efficiencyMinScore: Double = 20.0

    /// Returns the continuous composite sleep score in `0...100`, normalized over whichever
    /// signals are present (`asleepHours` is required and must be finite and > 0).
    static func continuousScore(
        asleepHours: Double,
        restorativeShare: Double? = nil,
        efficiency: Double? = nil
    ) -> Double? {
        guard asleepHours.isFinite, asleepHours > 0 else { return nil }

        let durationScore = min(
            100.0,
            max(durationMinScore, 100.0 - max(0.0, targetDurationHours - asleepHours) * durationPenaltyPerHour)
        )

        var weightedSum = durationScore * durationWeight
        var totalWeight = durationWeight

        if let share = restorativeShare, share.isFinite {
            let stageScore = min(
                100.0,
                max(
                    restorativeMinScore,
                    baselineRestorativeScore + (share - baselineRestorativeShare) * restorativeSlope
                )
            )
            weightedSum += stageScore * restorativeWeight
            totalWeight += restorativeWeight
        }

        if let eff = efficiency, eff.isFinite {
            let effScore = min(
                100.0,
                max(efficiencyMinScore, 100.0 - max(0.0, targetEfficiency - eff) * efficiencyPenaltySlope)
            )
            weightedSum += effScore * efficiencyWeight
            totalWeight += efficiencyWeight
        }

        let raw = weightedSum / totalWeight
        guard raw.isFinite else { return nil }
        return min(100.0, max(0.0, raw))
    }

    /// Rounded integer 0...100 composite sleep score.
    static func score(
        asleepHours: Double,
        restorativeShare: Double? = nil,
        efficiency: Double? = nil
    ) -> Int? {
        guard let raw = continuousScore(
            asleepHours: asleepHours,
            restorativeShare: restorativeShare,
            efficiency: efficiency
        ) else {
            return nil
        }
        return Int(min(100.0, max(0.0, raw.rounded())))
    }

    /// Computes sleep efficiency (`asleep / (asleep + awake)`) safely.
    static func efficiency(asleep: Double, awake: Double) -> Double? {
        guard asleep.isFinite, asleep > 0, awake.isFinite, awake >= 0 else { return nil }
        let span = asleep + awake
        guard span > 0 else { return nil }
        return asleep / span
    }
}
