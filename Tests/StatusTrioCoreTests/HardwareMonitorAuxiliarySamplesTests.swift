import XCTest
@testable import StatusTrioCore

final class HardwareMonitorAuxiliarySamplesTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func measured(
        _ value: Double,
        unit: HardwareMetricUnit,
        source: HardwareMetricSource = .mach
    ) -> HardwareMetricSample {
        HardwareMetricSample(
            value: value,
            unit: unit,
            sampledAt: now,
            source: source,
            availability: .measured
        )
    }

    private var status: StatusSnapshot {
        StatusSnapshot(
            battery: BatteryStatus(
                rawPercentage: 80,
                isPresent: true,
                isCharging: false,
                isLowPowerMode: false,
                isConnectedToPower: false
            ),
            wifi: WiFiStatus(state: .connected, rssi: -60),
            volume: VolumeStatus(scalar: 0.5, isMuted: false, deviceName: "Speakers"),
            brightness: .placeholder
        )
    }

    func testPowerSamplesKeepDirectionAndNeverInventMissingValues() throws {
        let power = PowerSamplingReading(
            system: SystemPowerSample(watts: 12.4, readAt: now),
            input: SystemPowerSample(watts: 45, readAt: now),
            battery: BatteryPowerSample(volts: 12, amps: -0.7, updatedAt: now),
            display: SystemPowerSample(watts: 4.2, readAt: now),
            usb: USBOutputSample(watts: 2.5, readAt: now, ports: [])
        )
        let samples = HardwareMonitorAuxiliarySamples.make(
            status: status,
            hardware: .empty,
            power: power,
            externalVolumePaths: [],
            now: now
        )
        XCTAssertEqual(samples[.batteryPower]?.value ?? 0, -8.4, accuracy: 0.0001)
        XCTAssertEqual(samples[.chargingPower]?.value, 0)
        XCTAssertEqual(samples[.dischargingPower]?.value ?? 0, 8.4, accuracy: 0.0001)
        XCTAssertEqual(samples[.displayPower]?.value, 4.2)
        XCTAssertEqual(samples[.usbOutputPower]?.value, 2.5)
        XCTAssertEqual(samples[.displayPower]?.unit, .watts)
        let batteryArc = try XCTUnwrap(HardwareRingMapper.progress(
            metric: .batteryPower,
            sample: XCTUnwrap(samples[.batteryPower]),
            options: .default(for: .batteryPower),
            now: now
        ))
        XCTAssertEqual(batteryArc, 0.14, accuracy: 0.0001)
        XCTAssertEqual(
            HardwareRingMapper.formattedValue(-8.4, for: .batteryPower, unit: .watts),
            "-8.4"
        )

        let missing = HardwareMonitorAuxiliarySamples.make(
            status: status,
            hardware: .empty,
            power: .empty,
            externalVolumePaths: [],
            now: now
        )
        for metric: HardwareMonitorMetric in [.displayPower, .usbOutputPower, .chargingPower, .dischargingPower] {
            XCTAssertNil(missing[metric]?.value, "\(metric)")
            XCTAssertNotEqual(missing[metric]?.availability, .measured, "\(metric)")
        }
    }

    func testCapacitySamplesExposeRawValuesAndRealShareDenominators() throws {
        var hardware = HardwareMetricsSnapshot()
        hardware.samples[.memoryUsedBytes] = measured(20 * 1_073_741_824, unit: .bytes)
        hardware.samples[.memoryFreeBytes] = measured(12 * 1_073_741_824, unit: .bytes)
        hardware.samples[.diskUsedBytes] = measured(500_000_000_000, unit: .bytes, source: .ioStorage)
        hardware.samples[.diskFreeBytes] = measured(1_000_000_000_000, unit: .bytes, source: .ioStorage)
        hardware.diskVolumes = [
            DiskVolumeReading(
                name: "Ext",
                mountPath: "/Volumes/Ext",
                totalBytes: 2_000_000_000_000,
                freeBytes: 1_200_000_000_000,
                fileSystem: "APFS",
                isExternal: true,
                isReadOnly: false
            )
        ]
        let samples = HardwareMonitorAuxiliarySamples.make(
            status: status,
            hardware: hardware,
            power: .empty,
            externalVolumePaths: ["/Volumes/Ext"],
            now: now
        )

        let memoryUsed = try XCTUnwrap(samples[.memoryUsed])
        XCTAssertEqual(memoryUsed.metadata.maximum, 32 * 1_073_741_824)
        XCTAssertEqual(try progress(.memoryUsed, memoryUsed), 0.625, accuracy: 0.0001)
        XCTAssertEqual(try progress(.memoryFree, XCTUnwrap(samples[.memoryFree])), 0.375, accuracy: 0.0001)

        XCTAssertEqual(samples[.diskUsagePercent]?.value ?? 0, 100.0 / 3, accuracy: 0.0001)
        XCTAssertEqual(try progress(.diskUsed, XCTUnwrap(samples[.diskUsed])), 1.0 / 3, accuracy: 0.0001)
        XCTAssertEqual(try progress(.diskFree, XCTUnwrap(samples[.diskFree])), 2.0 / 3, accuracy: 0.0001)
        XCTAssertEqual(samples[.diskExternalUsagePercent]?.value, 40)
        XCTAssertEqual(try progress(.diskExternalFree, XCTUnwrap(samples[.diskExternalFree])), 0.6, accuracy: 0.0001)
        XCTAssertEqual(samples[.diskCombinedFree]?.value, 2_200_000_000_000)
        XCTAssertEqual(samples[.diskCombinedUsagePercent]?.value ?? 0, 1_300.0 / 35, accuracy: 0.0001)
    }

    func testCombinedCapacityFallsBackToInternalDiskWithoutSelectedExternalVolumes() {
        var hardware = HardwareMetricsSnapshot()
        hardware.samples[.diskUsedBytes] = measured(500_000_000_000, unit: .bytes, source: .ioStorage)
        hardware.samples[.diskFreeBytes] = measured(1_000_000_000_000, unit: .bytes, source: .ioStorage)
        let samples = HardwareMonitorAuxiliarySamples.make(
            status: status,
            hardware: hardware,
            power: .empty,
            externalVolumePaths: [],
            now: now
        )
        XCTAssertNil(samples[.diskExternalTotal]?.value)
        XCTAssertNil(samples[.diskExternalUsagePercent]?.value)
        XCTAssertEqual(samples[.diskCombinedFree]?.value, 1_000_000_000_000)
        XCTAssertEqual(samples[.diskCombinedUsagePercent]?.value ?? 0, 100.0 / 3, accuracy: 0.0001)
    }

    func testRingAndFooterUseTheSameExtendedPowerSamples() throws {
        let samples = HardwareMonitorAuxiliarySamples.make(
            status: status,
            hardware: .empty,
            power: PowerSamplingReading(
                battery: BatteryPowerSample(volts: 12, amps: -0.7, updatedAt: now),
                display: SystemPowerSample(watts: 4.2, readAt: now)
            ),
            externalVolumePaths: [],
            now: now
        )
        let ring = HardwareRingMapper.resolve(
            snapshot: .empty,
            configuration: HardwareRingConfiguration(
                primaryMetric: .batteryPower,
                topContent: .value(.batteryPower)
            ),
            auxiliarySamples: samples,
            now: now
        )
        XCTAssertEqual(ring.segments.first?.progress ?? 0, 0.14, accuracy: 0.0001)
        guard case let .text(accessory)? = ring.accessory else {
            return XCTFail("expected a signed battery-power accessory")
        }
        XCTAssertEqual(accessory.text, "-8.4")

        let footer = HardwareRingMapper.footerState(
            metric: .displayPower,
            snapshot: .empty,
            configuration: .default,
            levels: [:],
            metricColors: [:],
            speedCapsMbps: [:],
            auxiliarySamples: samples,
            now: now,
            style: .arc,
            strokeScale: 1
        )
        guard case let .arc(arc)? = footer else {
            return XCTFail("expected a display-power footer")
        }
        XCTAssertEqual(arc.progress, 0.28, accuracy: 0.0001)
    }

    func testZeroZeroThresholdsDoNotMarkExtendedMetricCritical() {
        let sample = HardwareMetricSample(
            value: 33,
            unit: .percent,
            sampledAt: now,
            source: .ioStorage,
            availability: .measured
        )
        let state = HardwareRingMapper.resolve(
            snapshot: .empty,
            configuration: HardwareRingConfiguration(
                primaryMetric: .diskUsagePercent,
                color: HardwareRingColorConfiguration(monochrome: false, thresholdColors: true)
            ),
            auxiliarySamples: [.diskUsagePercent: sample],
            now: now
        )
        XCTAssertEqual(
            state.segments.first?.color,
            .custom(HardwareRingColorConfiguration.recommendedBaseColor(for: .diskUsagePercent))
        )
        XCTAssertNotEqual(state.segments.first?.color, .custom(HardwareRingColorConfiguration.criticalColor))
    }

    private func progress(
        _ metric: HardwareMonitorMetric,
        _ sample: HardwareMetricSample
    ) throws -> Double {
        try XCTUnwrap(HardwareRingMapper.progress(
            metric: metric,
            sample: sample,
            options: .default(for: metric),
            now: now
        ))
    }
}
