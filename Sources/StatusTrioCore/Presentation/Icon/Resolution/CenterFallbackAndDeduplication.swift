import Foundation

enum CenterDisplayedSemantic: Equatable, Sendable {
    case hardwareMetric(HardwareMonitorMetric)
    case batteryPercentage
    case chargingStatus
    case other
}

struct ResolvedCenterFallbackTarget: Equatable, Sendable {
    let source: CenterSource
    let hardwareMetric: HardwareMonitorMetric?
}

enum CenterFallbackAndDeduplication {
    static func resolveFallbackTarget(
        primarySource: ConnectionCenterSource,
        fallback: ConnectionCenterFallback,
        fallbackMetric: HardwareMonitorMetric,
        effectiveRingSource: RingSource,
        hardwareRing: HardwareRingConfiguration,
        batteryOptions: BatteryIconOptions,
        battery: BatteryStatus
    ) -> ResolvedCenterFallbackTarget {
        let candidate: ResolvedCenterFallbackTarget
        switch fallback {
        case .network:
            candidate = ResolvedCenterFallbackTarget(source: .network, hardwareMetric: nil)
        case .hardwareMetric:
            candidate = ResolvedCenterFallbackTarget(source: .hardwareMetric, hardwareMetric: fallbackMetric)
        case .inputSource:
            candidate = ResolvedCenterFallbackTarget(source: .inputSource, hardwareMetric: nil)
        case .batteryPercentage:
            candidate = ResolvedCenterFallbackTarget(source: .systemBatteryPercentage, hardwareMetric: nil)
        case .power:
            candidate = ResolvedCenterFallbackTarget(source: .power, hardwareMetric: nil)
        case .chargingStatus:
            candidate = ResolvedCenterFallbackTarget(source: .chargingStatus, hardwareMetric: nil)
        case .none:
            candidate = ResolvedCenterFallbackTarget(source: .none, hardwareMetric: nil)
        case .followTopMarker:
            candidate = followTopMarkerTarget(
                effectiveRingSource: effectiveRingSource,
                hardwareRing: hardwareRing,
                batteryOptions: batteryOptions,
                battery: battery
            )
        }

        if (primarySource == .batteryPercentage || primarySource == .chargingStatus),
           (candidate.source == .systemBatteryPercentage || candidate.source == .chargingStatus) {
            return ResolvedCenterFallbackTarget(source: .network, hardwareMetric: nil)
        }
        return candidate
    }

    static func staticFallbackTarget(
        primarySource: ConnectionCenterSource,
        fallback: ConnectionCenterFallback,
        fallbackMetric: HardwareMonitorMetric,
        outerRingContent: OuterRingContent,
        airPodsRingFallback: AirPodsRingFallback,
        hardwareRing: HardwareRingConfiguration,
        batteryOptions: BatteryIconOptions
    ) -> ResolvedCenterFallbackTarget {
        let ringSource: RingSource
        switch outerRingContent {
        case .hardwareMonitor:
            ringSource = .hardwareMonitor
        case .systemBattery:
            ringSource = .systemBattery
        case .airPodsBattery:
            ringSource = airPodsRingFallback == .hardwareMonitor ? .hardwareMonitor : .systemBattery
        }
        let syntheticBattery = BatteryStatus(
            rawPercentage: 80,
            isPresent: true,
            isCharging: false,
            isCharged: false,
            isLowPowerMode: false,
            isConnectedToPower: false
        )
        return resolveFallbackTarget(
            primarySource: primarySource,
            fallback: fallback,
            fallbackMetric: fallbackMetric,
            effectiveRingSource: ringSource,
            hardwareRing: hardwareRing,
            batteryOptions: batteryOptions,
            battery: syntheticBattery
        )
    }

    private static func followTopMarkerTarget(
        effectiveRingSource: RingSource,
        hardwareRing: HardwareRingConfiguration,
        batteryOptions: BatteryIconOptions,
        battery: BatteryStatus
    ) -> ResolvedCenterFallbackTarget {
        switch effectiveRingSource {
        case .hardwareMonitor:
            let normalized = hardwareRing.normalized()
            switch normalized.topContent {
            case .hidden:
                return ResolvedCenterFallbackTarget(source: .network, hardwareMetric: nil)
            case .automatic:
                if normalized.layout == .single {
                    return ResolvedCenterFallbackTarget(
                        source: .hardwareMetric,
                        hardwareMetric: normalized.primaryMetric
                    )
                }
                return ResolvedCenterFallbackTarget(source: .network, hardwareMetric: nil)
            case let .value(metric), let .symbol(metric):
                return ResolvedCenterFallbackTarget(source: .hardwareMetric, hardwareMetric: metric)
            case .memoryPressure:
                return ResolvedCenterFallbackTarget(source: .hardwareMetric, hardwareMetric: .memoryPressure)
            case .batteryPercentage:
                guard battery.isPresent else {
                    return ResolvedCenterFallbackTarget(source: .network, hardwareMetric: nil)
                }
                return ResolvedCenterFallbackTarget(source: .systemBatteryPercentage, hardwareMetric: nil)
            case .chargingIndicator:
                guard battery.isPresent else {
                    return ResolvedCenterFallbackTarget(source: .network, hardwareMetric: nil)
                }
                return ResolvedCenterFallbackTarget(source: .chargingStatus, hardwareMetric: nil)
            }
        case .systemBattery, .automaticLegacy:
            guard battery.isPresent else {
                return ResolvedCenterFallbackTarget(source: .network, hardwareMetric: nil)
            }
            switch StatusMappings.batteryGapContent(battery, options: batteryOptions) {
            case .percentage:
                return ResolvedCenterFallbackTarget(source: .systemBatteryPercentage, hardwareMetric: nil)
            case .bolt, .plug:
                return ResolvedCenterFallbackTarget(source: .chargingStatus, hardwareMetric: nil)
            case .empty:
                return ResolvedCenterFallbackTarget(source: .network, hardwareMetric: nil)
            }
        case .airPodsBattery, .none:
            return ResolvedCenterFallbackTarget(source: .network, hardwareMetric: nil)
        }
    }

    static func displayedSemantic(
        centerState: CenterState?,
        trace: SlotResolutionTrace,
        source: CenterSource?,
        resolvedMetric: HardwareMonitorMetric?,
        legacy: IconPresentationConfiguration,
        battery: BatteryStatus
    ) -> CenterDisplayedSemantic {
        guard centerState != nil else { return .other }
        if case .overridden(.networkProblem) = trace.reason {
            return .other
        }
        switch source {
        case .hardwareMetric:
            return .hardwareMetric(resolvedMetric ?? legacy.connection.centerMetric)
        case .systemBatteryPercentage:
            return battery.isPresent ? .batteryPercentage : .other
        case .chargingStatus:
            return battery.isPresent ? .chargingStatus : .other
        case .automaticLegacy:
            if legacy.connection.centerSource == .chargingStatus, battery.isPresent {
                return .chargingStatus
            }
            if legacy.connection.centerSource == .batteryPercentage, battery.isPresent {
                return .batteryPercentage
            }
            return .other
        default:
            return .other
        }
    }

    static func duplicatesHardwareTopContent(
        configuration: HardwareRingConfiguration,
        centerSemantic: CenterDisplayedSemantic,
        battery: BatteryStatus,
        batteryOptions: BatteryIconOptions
    ) -> Bool {
        let normalized = configuration.normalized()
        switch normalized.topContent {
        case .hidden:
            return false
        case .automatic:
            return normalized.layout == .single
                && centerSemantic == .hardwareMetric(normalized.primaryMetric)
        case let .value(metric), let .symbol(metric):
            if centerSemantic == .hardwareMetric(metric) {
                return true
            }
            if metric == .batteryLevel {
                if centerSemantic == .batteryPercentage {
                    return true
                }
                if centerSemantic == .chargingStatus,
                   !battery.isCharging,
                   !battery.isConnectedToPower {
                    return true
                }
            }
            return false
        case .memoryPressure:
            return centerSemantic == .hardwareMetric(.memoryPressure)
        case .batteryPercentage:
            if centerSemantic == .batteryPercentage {
                return true
            }
            if centerSemantic == .chargingStatus,
               !battery.isCharging,
               !battery.isConnectedToPower {
                return true
            }
            return false
        case .chargingIndicator:
            if centerSemantic == .chargingStatus {
                return true
            }
            if centerSemantic == .batteryPercentage,
               StatusMappings.batteryGapContent(battery, options: batteryOptions) == .percentage {
                return true
            }
            return false
        }
    }

    static func duplicatesSystemBatteryTopMarker(
        battery: BatteryStatus,
        options: BatteryIconOptions,
        centerSemantic: CenterDisplayedSemantic
    ) -> Bool {
        guard battery.isPresent else { return false }
        let naturalGap = StatusMappings.batteryGapContent(battery, options: options)
        switch centerSemantic {
        case .batteryPercentage, .hardwareMetric(.batteryLevel):
            return naturalGap == .percentage
        case .chargingStatus:
            return !battery.isCharging && !battery.isConnectedToPower && naturalGap == .percentage
        default:
            return false
        }
    }
}
