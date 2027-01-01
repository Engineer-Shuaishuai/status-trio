import Foundation

enum HardwareMonitorAuxiliarySamples {
    static func make(
        status: StatusSnapshot,
        hardware: HardwareMetricsSnapshot,
        power: PowerSamplingReading,
        externalVolumePaths: Set<String>,
        now: Date
    ) -> [HardwareMonitorMetric: HardwareMetricSample] {
        var result: [HardwareMonitorMetric: HardwareMetricSample] = [:]

        let volume = status.volume.scalar.map {
            status.volume.isMuted ? 0 : min(100, max(0, $0 * 100))
        }
        result[.volume] = sample(
            volume,
            unit: .percent,
            sampledAt: now,
            source: .mach,
            unavailable: .temporarilyUnavailable,
            sensorLabel: status.volume.deviceName
        )

        let signal = status.wifi.state.isNetworkAssociated
            ? status.wifi.rssi.map { rssi in
                Double(min(-50, max(-100, rssi)) + 100) / 50 * 100
            }
            : nil
        result[.wifiSignal] = sample(
            signal,
            unit: .percent,
            sampledAt: now,
            source: .network,
            unavailable: .temporarilyUnavailable
        )

        let batteryLevel = status.battery.isPresent ? Double(status.battery.percentage) : nil
        result[.batteryLevel] = sample(
            batteryLevel,
            unit: .percent,
            sampledAt: now,
            source: .powerIO,
            unavailable: status.battery.isPresent ? .temporarilyUnavailable : .unsupported
        )

        let brightness = status.brightness.displays.first(where: { $0.isBuiltin })?.scalar
            ?? status.brightness.displays.first?.scalar
        result[.screenBrightness] = sample(
            brightness.map { min(100, max(0, $0 * 100)) },
            unit: .percent,
            sampledAt: now,
            source: .mach,
            unavailable: .temporarilyUnavailable
        )

        result[.systemPower] = systemPowerSample(power.system)
        result[.inputPower] = systemPowerSample(power.input)
        result[.displayPower] = systemPowerSample(power.display)
        result[.usbOutputPower] = usbPowerSample(power.usb)
        let batteryPower = power.battery?.watts
        let batteryAvailability: HardwareMetricAvailability = status.battery.isPresent
            ? .temporarilyUnavailable : .unsupported
        result[.batteryPower] = sample(
            batteryPower,
            unit: .watts,
            sampledAt: power.battery?.updatedAt ?? now,
            source: .powerIO,
            unavailable: batteryAvailability
        )
        result[.chargingPower] = sample(
            batteryPower.map { max(0, $0) },
            unit: .watts,
            sampledAt: power.battery?.updatedAt ?? now,
            source: .powerIO,
            unavailable: batteryAvailability
        )
        result[.dischargingPower] = sample(
            batteryPower.map { max(0, -$0) },
            unit: .watts,
            sampledAt: power.battery?.updatedAt ?? now,
            source: .powerIO,
            unavailable: batteryAvailability
        )

        addMemoryCapacitySamples(to: &result, hardware: hardware, now: now)
        addDiskCapacitySamples(
            to: &result,
            hardware: hardware,
            externalVolumePaths: externalVolumePaths,
            now: now
        )
        return result
    }

    private static func systemPowerSample(_ reading: SystemPowerSample?) -> HardwareMetricSample {
        sample(
            reading?.watts,
            unit: .watts,
            sampledAt: reading?.readAt ?? .distantPast,
            source: .powerIO,
            unavailable: .temporarilyUnavailable
        )
    }

    private static func usbPowerSample(_ reading: USBOutputSample?) -> HardwareMetricSample {
        sample(
            reading?.watts,
            unit: .watts,
            sampledAt: reading?.readAt ?? .distantPast,
            source: .powerIO,
            unavailable: .temporarilyUnavailable
        )
    }

    private static func addMemoryCapacitySamples(
        to result: inout [HardwareMonitorMetric: HardwareMetricSample],
        hardware: HardwareMetricsSnapshot,
        now: Date
    ) {
        let used = hardware.samples[.memoryUsedBytes]
        let free = hardware.samples[.memoryFreeBytes]
        let total = [usableValue(used), usableValue(free)].compactMap { $0 }.reduce(0, +)
        let hasCompleteTotal = usableValue(used) != nil && usableValue(free) != nil
        result[.memoryUsed] = capacitySample(used, total: hasCompleteTotal ? total : 0, fallbackDate: now)
        result[.memoryFree] = capacitySample(free, total: hasCompleteTotal ? total : 0, fallbackDate: now)
    }

    private static func addDiskCapacitySamples(
        to result: inout [HardwareMonitorMetric: HardwareMetricSample],
        hardware: HardwareMetricsSnapshot,
        externalVolumePaths: Set<String>,
        now: Date
    ) {
        let internalUsed = hardware.samples[.diskUsedBytes]
        let internalFree = hardware.samples[.diskFreeBytes]
        let internalCapacity = capacity(used: internalUsed, free: internalFree)
        let internalTotal = internalCapacity.map { $0.used + $0.free } ?? 0
        result[.diskUsed] = capacitySample(internalUsed, total: internalTotal, fallbackDate: now)
        result[.diskFree] = capacitySample(internalFree, total: internalTotal, fallbackDate: now)
        result[.diskUsagePercent] = percentageSample(
            internalCapacity.flatMap { percent(used: $0.used, total: internalTotal) },
            sampledAt: internalCapacity?.sampledAt ?? now
        )

        let volumes = (hardware.diskVolumes ?? []).filter {
            $0.isExternal && externalVolumePaths.contains($0.mountPath)
        }
        let externalTotal = volumes.reduce(0.0) { $0 + Double($1.totalBytes) }
        let externalFree = volumes.reduce(0.0) { $0 + Double($1.freeBytes) }
        let hasExternal = !volumes.isEmpty && externalTotal > 0
        result[.diskExternalTotal] = sample(
            hasExternal ? externalTotal : nil,
            unit: .bytes,
            sampledAt: now,
            source: .ioStorage,
            unavailable: .temporarilyUnavailable,
            maximum: externalTotal
        )
        result[.diskExternalFree] = sample(
            hasExternal ? externalFree : nil,
            unit: .bytes,
            sampledAt: now,
            source: .ioStorage,
            unavailable: .temporarilyUnavailable,
            maximum: externalTotal
        )
        result[.diskExternalUsagePercent] = percentageSample(
            hasExternal ? percent(used: externalTotal - externalFree, total: externalTotal) : nil,
            sampledAt: now
        )

        let combinedTotal = internalTotal + (hasExternal ? externalTotal : 0)
        let combinedFree = (internalCapacity?.free ?? 0) + (hasExternal ? externalFree : 0)
        let combinedUsed = (internalCapacity?.used ?? 0) + (hasExternal ? externalTotal - externalFree : 0)
        result[.diskCombinedFree] = sample(
            internalCapacity == nil ? nil : combinedFree,
            unit: .bytes,
            sampledAt: internalCapacity?.sampledAt ?? now,
            source: .ioStorage,
            unavailable: .temporarilyUnavailable,
            maximum: combinedTotal
        )
        result[.diskCombinedUsagePercent] = percentageSample(
            internalCapacity == nil ? nil : percent(used: combinedUsed, total: combinedTotal),
            sampledAt: internalCapacity?.sampledAt ?? now
        )
    }

    private static func capacity(
        used: HardwareMetricSample?,
        free: HardwareMetricSample?
    ) -> (used: Double, free: Double, sampledAt: Date)? {
        guard let usedValue = usableValue(used),
              let freeValue = usableValue(free) else { return nil }
        return (
            usedValue,
            freeValue,
            max(used?.sampledAt ?? .distantPast, free?.sampledAt ?? .distantPast)
        )
    }

    private static func capacitySample(
        _ source: HardwareMetricSample?,
        total: Double,
        fallbackDate: Date
    ) -> HardwareMetricSample {
        var metadata = source?.metadata ?? .init()
        metadata.maximum = total > 0 ? total : nil
        return HardwareMetricSample(
            value: usableValue(source),
            unit: .bytes,
            sampledAt: source?.sampledAt ?? fallbackDate,
            source: source?.source ?? .ioStorage,
            availability: source?.availability ?? .collecting,
            sensorLabel: source?.sensorLabel,
            metadata: metadata
        )
    }

    private static func percentageSample(
        _ value: Double?,
        sampledAt: Date
    ) -> HardwareMetricSample {
        sample(
            value,
            unit: .percent,
            sampledAt: sampledAt,
            source: .ioStorage,
            unavailable: .temporarilyUnavailable
        )
    }

    private static func usableValue(_ sample: HardwareMetricSample?) -> Double? {
        guard let sample,
              sample.availability == .measured || sample.availability == .stale,
              let value = sample.value,
              value.isFinite,
              value >= 0 else { return nil }
        return value
    }

    private static func percent(used: Double, total: Double) -> Double? {
        guard total > 0, used.isFinite, total.isFinite else { return nil }
        return min(100, max(0, used / total * 100))
    }

    private static func sample(
        _ value: Double?,
        unit: HardwareMetricUnit,
        sampledAt: Date,
        source: HardwareMetricSource,
        unavailable: HardwareMetricAvailability,
        sensorLabel: String? = nil,
        maximum: Double? = nil
    ) -> HardwareMetricSample {
        let valid = value.flatMap { $0.isFinite ? $0 : nil }
        return HardwareMetricSample(
            value: valid,
            unit: unit,
            sampledAt: sampledAt,
            source: source,
            availability: valid == nil ? unavailable : .measured,
            sensorLabel: sensorLabel,
            metadata: .init(maximum: maximum)
        )
    }
}
