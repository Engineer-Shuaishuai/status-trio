import XCTest
@testable import StatusTrioCore

final class IconPowerSamplingDemandTests: XCTestCase {
    func testNoPowerSelectionDoesNotStartSampling() {
        let requirement = resolve()
        XCTAssertFalse(requirement.any)
    }

    func testWholeMachinePowerCentreOnlyNeedsLegacyIconDemand() {
        let requirement = resolve(centerSource: .power)
        XCTAssertTrue(requirement.centerPower)
        XCTAssertFalse(requirement.hardwarePower)
    }

    func testRingTopCenterAndFooterPowerMetricsNeedAuxiliaryDemand() {
        let ring = HardwareRingConfiguration(
            primaryMetric: .displayPower,
            topContent: .value(.usbOutputPower)
        )
        let requirement = resolve(
            ring: ring,
            bottomSource: .metric,
            bottomMetric: .batteryPower,
            centerSource: .hardwareMetric,
            centerMetric: .chargingPower
        )
        XCTAssertTrue(requirement.hardwarePower)
        XCTAssertFalse(requirement.centerPower)
    }

    func testFallbackPowerMetricAlsoKeepsDemandAlive() {
        let requirement = resolve(
            centerSource: .batteryPercentage,
            centerFallback: .hardwareMetric,
            centerFallbackMetric: .dischargingPower
        )
        XCTAssertTrue(requirement.hardwarePower)
    }

    private func resolve(
        ring: HardwareRingConfiguration = .default,
        bottomSource: BottomIndicatorSource = .volume,
        bottomMetric: BottomIndicatorMetric = .cpuUsage,
        centerSource: ConnectionCenterSource = .network,
        centerMetric: HardwareMonitorMetric = .cpuUsage,
        centerFallback: ConnectionCenterFallback = .network,
        centerFallbackMetric: HardwareMonitorMetric = .cpuUsage
    ) -> IconPowerSamplingRequirement {
        IconPowerSamplingDemand.resolve(
            outerRingContent: ring == .default ? .systemBattery : .hardwareMonitor,
            hardwareRingConfiguration: ring,
            bottomIndicatorSource: bottomSource,
            bottomIndicatorMetric: bottomMetric,
            centerSource: centerSource,
            centerMetric: centerMetric,
            centerFallback: centerFallback,
            centerFallbackMetric: centerFallbackMetric
        )
    }
}
