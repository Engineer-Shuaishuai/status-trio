import Foundation

struct HardwareMonitorIconPlugin: IconContentPlugin {
    let descriptor = IconContentPluginDescriptor(id: "builtin.hardware-monitor", presentations: [
        .init(id: "ring", slot: .outerRing, title: .hardwareMonitorTitle,
              isSelectable: true, summary: .hardwareMonitorSettingsMetricsDescription),
        // A footer presentation that draws one configured metric as the bottom
        // indicator bar. Not user-selectable from the plugin picker: the bottom
        // indicator's own source menu chooses the metric, and this binding is
        // derived from `bottomIndicatorSource == .metric`.
        .init(id: "footer", slot: .footer, title: .hardwareMonitorTitle,
              isSelectable: false),
        // The centre numeric reading. Like the footer, the middle-icon source
        // menu owns the choice and the concrete metric; the binding is derived
        // from the legacy centre source, so the designer does not offer a
        // second, competing picker.
        .init(id: "center", slot: .center, title: .hardwareMonitorTitle,
              isSelectable: false,
              summary: .hardwareMonitorSettingsMetricsDescription)
    ])

    func resolve(presentationID: String, context: IconContentContext) -> SourceResult<IconContentPayload> {
        if presentationID == "center" {
            let metric = context.centerMetricOverride ?? context.inputs.system.centerMetric
            let state = HardwareRingMapper.centerValueState(
                metric: metric,
                snapshot: context.inputs.sources.hardwareMetrics,
                configuration: context.configuration.behaviors.hardwareRing,
                metricColors: context.inputs.sources.hardwareMetricColors,
                auxiliarySamples: Self.auxiliarySamples(inputs: context.inputs, now: context.now),
                now: context.now,
                // The shared "middle icon size" scale: the number grows and
                // shrinks with the Wi-Fi/Bluetooth glyph it replaces, exactly like
                // the whole-machine wattage centre.
                scale: context.legacy.connection.wifiScale
            )
            return .available(.center(state))
        }
        if presentationID == "footer" {
            let state = HardwareRingMapper.footerState(
                metric: context.bottomIndicatorMetric,
                snapshot: context.inputs.sources.hardwareMetrics,
                configuration: context.configuration.behaviors.hardwareRing,
                levels: context.inputs.sources.hardwareRingLevels,
                metricColors: context.inputs.sources.hardwareMetricColors,
                speedCapsMbps: context.inputs.sources.hardwareSpeedCapsMbps,
                auxiliarySamples: Self.auxiliarySamples(inputs: context.inputs, now: context.now),
                now: context.now,
                style: context.inputs.system.bottomIndicatorStyle,
                strokeScale: context.legacy.volume.ringStrokeScale
            )
            return .available(.footer(state))
        }
        guard presentationID == "ring" else { return .unavailable(.unavailable) }
        // The source is always selectable: even when every metric is currently
        // unreadable the ring keeps its (greyed) track rather than blanking the
        // whole menu-bar icon. Per-metric availability is handled in the mapper.
        let battery = context.inputs.system.snapshot.battery
        let batteryArcColor = IconPresentationMapper.batteryColorRole(
            battery,
            isHighPowerMode: context.inputs.system.isHighPowerMode,
            options: context.legacy.battery
        ).color
        var ringConfiguration = context.configuration.behaviors.hardwareRing
        if context.hidesDuplicateTopMarker,
           CenterFallbackAndDeduplication.duplicatesHardwareTopContent(
               configuration: ringConfiguration,
               centerSemantic: context.resolvedCenterSemantic,
               battery: battery,
               batteryOptions: context.legacy.battery
           ) {
            ringConfiguration.topContent = .hidden
        }
        let state = HardwareRingMapper.resolve(
            snapshot: context.inputs.sources.hardwareMetrics,
            configuration: ringConfiguration,
            levels: context.inputs.sources.hardwareRingLevels,
            metricColors: context.inputs.sources.hardwareMetricColors,
            speedCapsMbps: context.inputs.sources.hardwareSpeedCapsMbps,
            auxiliarySamples: Self.auxiliarySamples(inputs: context.inputs, now: context.now),
            battery: battery,
            batteryOptions: context.legacy.battery,
            batteryArcColor: batteryArcColor,
            now: context.now
        )
        return .available(.outerRing(state))
    }

    func dependencies(presentationID: String, context: IconContentDependencyContext) -> IconContentDependencies {
        if presentationID == "center" {
            let metric = context.centerMetric
            return Self.metricDependencies(for: [metric])
        }
        if presentationID == "footer" {
            guard let metric = context.bottomIndicatorMetric.hardwareMetric else {
                return .init(samples: [.hardwareMonitor],
                             requiresHardwareMonitor: true,
                             hardwareMetricIDs: [.memoryPressure])
            }
            return Self.metricDependencies(for: [metric])
        }
        guard presentationID == "ring" else { return .init() }
        let configuration = context.configuration.behaviors.hardwareRing.normalized()
        // Top-marker-only readings (volume, Wi-Fi signal) ride the general status
        // snapshot, so they add no hardware-metric demand.
        var referencedMetrics = configuration.referencedMetrics
        // Memory pressure is a top-marker-only status (#398): it is not a
        // `HardwareMonitorMetric`, but it still needs the sampler's pressure
        // reading, so demand it explicitly.
        if configuration.topContent == .memoryPressure {
            referencedMetrics.append(.memoryPressure)
        }
        // Battery readings (top marker or arc) come from the battery snapshot
        // instead of the hardware sampler, so they must demand that sample.
        var samples: Set<IconPreviewSampleSource> = [.hardwareMonitor]
        if configuration.topContent.usesBatteryStatus
            || configuration.referencedMetrics.contains(.batteryLevel) {
            samples.insert(.macBattery)
        }
        var resolved = Self.metricDependencies(for: referencedMetrics)
        resolved.samples.formUnion(samples)
        return resolved
    }

    func capabilities(presentationID: String, context: IconContentDependencyContext) -> Set<IconDesignerBehaviorCapability> {
        presentationID == "ring" || presentationID == "center" ? [.hardwareMonitor] : []
    }

    // MARK: - Top-marker-only readings

    /// Turns the general status snapshot into samples for the top-marker-only
    /// metrics. Freshness is "now" because this is rebuilt on every icon tick
    /// (any volume/Wi-Fi change re-triggers icon resolution).
    static func auxiliarySamples(
        inputs: IconResolutionInputs,
        now: Date
    ) -> [HardwareMonitorMetric: HardwareMetricSample] {
        HardwareMonitorAuxiliarySamples.make(
            status: inputs.system.snapshot,
            hardware: inputs.sources.hardwareMetrics,
            power: inputs.sources.powerSampling,
            externalVolumePaths: inputs.sources.externalVolumePaths,
            now: now
        )
    }

    private static func metricDependencies(for metrics: [HardwareMonitorMetric]) -> IconContentDependencies {
        var ids: Set<HardwareMetricID> = []
        var samples: Set<IconPreviewSampleSource> = [.hardwareMonitor]
        for metric in metrics where !metric.usesStatusSnapshot {
            if let menuBarMetric = metric.menuBarMetric {
                ids.formUnion(MenuBarMetricRegistry.hardwareMetricIDs(for: menuBarMetric))
            } else {
                ids.insert(metric.metricID)
            }
        }
        if metrics.contains(.volume) { samples.insert(.systemVolume) }
        if metrics.contains(.wifiSignal) { samples.insert(.network) }
        if metrics.contains(.batteryLevel) { samples.insert(.macBattery) }
        return .init(
            samples: samples,
            requiresHardwareMonitor: !ids.isEmpty,
            hardwareMetricIDs: ids
        )
    }
}
