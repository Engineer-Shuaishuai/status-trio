import Foundation

/// Settings-facing, persistable identity of a hardware-monitor tile.
///
/// Kept separate from `HardwareMetricID` (which carries a fan index) so the
/// stored preference is a stable, human-readable string and unknown future
/// values can be filtered safely on downgrade.
enum HardwareMonitorMetric: String, Codable, CaseIterable, Identifiable, Sendable {
    case cpuUsage
    case gpuUsage
    case memoryUsage
    /// System memory-pressure level. Non-numeric: an arc maps normal/warning/
    /// critical to 50/75/100% and uses the shared pressure colours (#398).
    case memoryPressure
    case cpuTemperature
    case gpuTemperature
    case batteryTemperature
    case fan
    case downloadSpeed
    case uploadSpeed
    /// Output volume (0–100%). Offered for the ring arcs and top marker; never a
    /// card tile, because it comes from the audio stack, not the sampler.
    case volume
    /// Wi-Fi signal strength (0–100%). Offered for the ring arcs and top marker.
    case wifiSignal
    /// Mac battery level (0–100%). Offered for the ring arcs and top marker; read
    /// from the battery snapshot, never a card tile or a hardware sample.
    case batteryLevel
    /// Estimated CPU clock in GHz. Offered only as the middle-icon numeric
    /// reading: it has no meaningful arc share or temperature-style range, so it
    /// is deliberately absent from the card tiles and the ring's arc metrics.
    case cpuFrequency
    case memoryUsed
    case memoryFree
    case diskReadSpeed
    case diskWriteSpeed
    case diskTotalSpeed
    case diskUsed
    case diskFree
    case diskExternalTotal
    case diskExternalFree
    case diskUsagePercent
    case diskExternalUsagePercent
    case diskCombinedUsagePercent
    case diskCombinedFree
    case systemPower
    case inputPower
    case batteryPower
    case screenBrightness
    case displayPower
    case usbOutputPower
    case chargingPower
    case dischargingPower

    var id: Self { self }

    /// CPU and GPU usage remain available when their temperature monitoring is off.
    var withoutCPUGPUTemperature: Self {
        switch self {
        case .cpuTemperature: .cpuUsage
        case .gpuTemperature: .gpuUsage
        default: self
        }
    }

    /// Metrics offered in the ring's shared "Other" arc group. CPU and GPU are
    /// listed separately by the settings view.
    static let otherArcMetrics: [HardwareMonitorMetric] = [
        .memoryUsage, .memoryPressure, .memoryUsed, .memoryFree,
        .batteryTemperature, .batteryLevel, .fan,
        .downloadSpeed, .uploadSpeed,
        .diskReadSpeed, .diskWriteSpeed, .diskTotalSpeed,
        .diskUsed, .diskFree, .diskExternalTotal, .diskExternalFree,
        .diskUsagePercent, .diskExternalUsagePercent,
        .diskCombinedUsagePercent, .diskCombinedFree,
        .systemPower, .inputPower, .batteryPower,
        .displayPower, .usbOutputPower, .chargingPower, .dischargingPower,
        .volume, .wifiSignal, .screenBrightness,
    ]

    /// Arc metrics whose colour is user-editable. Battery follows the
    /// system-battery ring's status colour, so it is edited there, not here.
    static var colorEditableArcMetrics: [HardwareMonitorMetric] {
        // Battery and memory pressure follow their own status colours, edited in
        // their dedicated colour rows rather than a per-metric colour well.
        [.cpuFrequency] + otherArcMetrics.filter { $0 != .batteryLevel && $0 != .memoryPressure }
    }

    /// Metrics shown by default on the card / enabled in the 监控 tab. Network
    /// speed is opt-in (it needs a broadband cap and a 1s sampler); the
    /// top-marker-only readings are never card tiles.
    static var defaultCardMetrics: [HardwareMonitorMetric] {
        [.cpuUsage, .gpuUsage, .memoryUsage, .cpuTemperature, .batteryTemperature, .fan]
    }

    static var defaultEnabledMetrics: Set<HardwareMonitorMetric> {
        Set(defaultCardMetrics)
    }

    /// `true` for readings sourced from the general status snapshot or shared
    /// power service rather than the hardware-metrics sampler. They can fill
    /// every icon value slot, but are never card tiles.
    var usesStatusSnapshot: Bool {
        switch self {
        case .volume, .wifiSignal, .batteryLevel, .screenBrightness,
             .systemPower, .inputPower, .batteryPower, .displayPower,
             .usbOutputPower, .chargingPower, .dischargingPower:
            return true
        default:
            return false
        }
    }

    /// The metric this tile reads. The card shows the hottest fan.
    var metricID: HardwareMetricID {
        switch self {
        case .cpuUsage: .cpuUsage
        case .gpuUsage: .gpuUsage
        case .memoryUsage: .memoryUsage
        case .memoryPressure: .memoryPressure
        case .cpuTemperature: .cpuTemperature
        case .gpuTemperature: .gpuTemperature
        case .batteryTemperature: .batteryTemperature
        case .fan: .fanRPM(index: 0)
        case .downloadSpeed: .networkDownload
        case .uploadSpeed: .networkUpload
        case .volume: .volume
        case .wifiSignal: .wifiSignal
        case .batteryLevel: .batteryLevel
        case .cpuFrequency: .cpuFrequency
        case .memoryUsed: .memoryUsedBytes
        case .memoryFree: .memoryFreeBytes
        case .diskReadSpeed: .diskRead
        case .diskWriteSpeed: .diskWrite
        case .diskTotalSpeed: .diskTotal
        case .diskUsed: .diskUsedBytes
        case .diskFree: .diskFreeBytes
        case .diskExternalTotal: .diskExternalTotalBytes
        case .diskExternalFree: .diskExternalFreeBytes
        case .diskUsagePercent: .diskUsedBytes
        case .diskExternalUsagePercent: .diskExternalTotalBytes
        case .diskCombinedUsagePercent, .diskCombinedFree: .diskUsedBytes
        case .systemPower: .systemPower
        case .inputPower: .inputPower
        case .batteryPower: .batteryPower
        case .screenBrightness: .screenBrightness
        case .displayPower: .displayPower
        case .usbOutputPower: .usbOutputPower
        case .chargingPower: .chargingPower
        case .dischargingPower: .dischargingPower
        }
    }

    var titleKey: LocalizationKey {
        switch self {
        case .cpuUsage: .hardwareMonitorCPU
        case .gpuUsage: .hardwareMonitorGPU
        case .memoryUsage: .hardwareMonitorMemory
        case .memoryPressure: .hardwareDetailPressure
        case .cpuTemperature: .hardwareMonitorTemperature
        case .gpuTemperature: .hardwareMonitorGPUTemperature
        case .batteryTemperature: .hardwareMonitorBatteryTemperature
        case .fan: .hardwareMonitorFan
        case .downloadSpeed: .hardwareMonitorDownload
        case .uploadSpeed: .hardwareMonitorUpload
        case .volume: .hardwareMonitorVolume
        case .wifiSignal: .hardwareMonitorSignalStrength
        case .batteryLevel: .settingsHardwareRingTopBatteryPercentage
        case .cpuFrequency: .menuBarMetricCPUFrequency
        case .memoryUsed: .menuBarMetricMemoryUsed
        case .memoryFree: .menuBarMetricMemoryFree
        case .diskReadSpeed: .menuBarMetricDiskRead
        case .diskWriteSpeed: .menuBarMetricDiskWrite
        case .diskTotalSpeed: .menuBarMetricDiskTotal
        case .diskUsed: .menuBarMetricDiskUsed
        case .diskFree: .menuBarMetricDiskFree
        case .diskExternalTotal: .menuBarMetricDiskExternalTotal
        case .diskExternalFree: .menuBarMetricDiskExternalFree
        case .diskUsagePercent: .menuBarMetricDiskUsagePercent
        case .diskExternalUsagePercent: .menuBarMetricDiskExternalUsagePercent
        case .diskCombinedUsagePercent: .menuBarMetricDiskCombinedUsagePercent
        case .diskCombinedFree: .menuBarMetricDiskCombinedFree
        case .systemPower: .menuBarMetricSystemPower
        case .inputPower: .menuBarMetricInputPower
        case .batteryPower: .menuBarMetricBatteryPower
        case .screenBrightness: .settingsTabBrightness
        case .displayPower: .menuBarMetricDisplayPower
        case .usbOutputPower: .menuBarMetricUSBOutputPower
        case .chargingPower: .menuBarMetricChargingPower
        case .dischargingPower: .menuBarMetricDischargingPower
        }
    }

    var systemImage: String {
        switch self {
        case .cpuUsage: "cpu"
        case .gpuUsage: "display"
        case .memoryUsage: "memorychip"
        case .memoryPressure: "memorychip"
        case .cpuTemperature: "thermometer.medium"
        case .gpuTemperature: "thermometer.medium"
        case .batteryTemperature: SymbolFallback.name("battery.100percent", "battery.100")
        case .fan: "fanblades"
        case .downloadSpeed: "arrow.down.circle"
        case .uploadSpeed: "arrow.up.circle"
        case .volume: "speaker.wave.2.fill"
        case .wifiSignal: "wifi"
        case .batteryLevel: SymbolFallback.name("battery.100percent", "battery.100")
        case .cpuFrequency: "speedometer"
        case .memoryUsed, .memoryFree: "memorychip"
        case .diskReadSpeed, .diskWriteSpeed, .diskTotalSpeed,
             .diskUsed, .diskFree, .diskUsagePercent, .diskCombinedUsagePercent,
             .diskCombinedFree: "internaldrive"
        case .diskExternalTotal, .diskExternalFree, .diskExternalUsagePercent: "externaldrive"
        case .systemPower, .batteryPower, .chargingPower, .dischargingPower: "bolt.fill"
        case .inputPower: "powerplug.fill"
        case .screenBrightness: "sun.max.fill"
        case .displayPower: "display"
        case .usbOutputPower: "cable.connector"
        }
    }

    /// Throughput metrics are scaled by a broadband cap rather than a display
    /// range, and have no meaningful warning/critical threshold.
    var isSpeedMetric: Bool {
        self == .downloadSpeed || self == .uploadSpeed
    }

    var usesPowerSampling: Bool {
        switch self {
        case .systemPower, .inputPower, .batteryPower, .displayPower,
             .usbOutputPower, .chargingPower, .dischargingPower:
            return true
        default:
            return false
        }
    }

    var menuBarMetric: MenuBarMetricID? {
        switch self {
        case .memoryPressure: return .memoryPressurePercent
        case .fan: return .fanRPM
        case .downloadSpeed: return .networkDownload
        case .uploadSpeed: return .networkUpload
        case .volume: return .outputVolume
        default: return MenuBarMetricID(rawValue: rawValue)
        }
    }

    static func options(
        for category: MenuBarMetricCategory,
        temperatureMonitoringEnabled: Bool = true
    ) -> [HardwareMonitorMetric] {
        allCases.filter { metric in
            guard metric.menuBarMetric?.category == category else { return false }
            if !temperatureMonitoringEnabled,
               metric == .cpuTemperature || metric == .gpuTemperature {
                return false
            }
            return true
        }
    }
}
