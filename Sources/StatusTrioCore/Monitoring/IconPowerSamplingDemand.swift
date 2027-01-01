import Foundation

struct IconPowerSamplingRequirement: Equatable, Sendable {
    var centerPower = false
    var hardwarePower = false

    var any: Bool { centerPower || hardwarePower }
}

enum IconPowerSamplingDemand {
    static func resolve(
        outerRingContent: OuterRingContent,
        hardwareRingConfiguration: HardwareRingConfiguration,
        bottomIndicatorSource: BottomIndicatorSource,
        bottomIndicatorMetric: BottomIndicatorMetric,
        centerSource: ConnectionCenterSource,
        centerMetric: HardwareMonitorMetric,
        centerFallback: ConnectionCenterFallback,
        centerFallbackMetric: HardwareMonitorMetric
    ) -> IconPowerSamplingRequirement {
        var requirement = IconPowerSamplingRequirement(
            centerPower: centerSource.needsPowerSampling(fallback: centerFallback)
        )
        if outerRingContent == .hardwareMonitor,
           hardwareRingConfiguration.normalized().referencedMetrics.contains(where: { $0.usesPowerSampling }) {
            requirement.hardwarePower = true
        }
        if bottomIndicatorSource == .metric,
           bottomIndicatorMetric.hardwareMetric?.usesPowerSampling == true {
            requirement.hardwarePower = true
        }
        if centerSource == .hardwareMetric, centerMetric.usesPowerSampling {
            requirement.hardwarePower = true
        }
        if centerSource.supportsConfigurableFallback,
           centerFallback == .hardwareMetric,
           centerFallbackMetric.usesPowerSampling {
            requirement.hardwarePower = true
        }
        return requirement
    }
}
