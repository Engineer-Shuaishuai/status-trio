import SwiftUI

@MainActor
enum HardwareMetricAdvancedPresentation {
    static func stepperRange(for metric: HardwareMonitorMetric) -> ClosedRange<Double> {
        switch metric {
        case .cpuUsage, .gpuUsage, .memoryUsage, .memoryPressure,
             .volume, .wifiSignal, .batteryLevel, .screenBrightness,
             .diskUsagePercent, .diskExternalUsagePercent, .diskCombinedUsagePercent:
            return 0...100
        case .cpuTemperature, .gpuTemperature: return 30...120
        case .batteryTemperature: return 20...80
        case .fan: return 0...10_000
        case .downloadSpeed, .uploadSpeed: return SettingsStore.hardwareSpeedCapRange
        case .cpuFrequency: return 0...10
        case .memoryUsed, .memoryFree: return 0...(256 * 1_073_741_824)
        case .diskUsed, .diskFree, .diskExternalTotal, .diskExternalFree, .diskCombinedFree:
            return 0...4_000_000_000_000
        case .diskReadSpeed, .diskWriteSpeed, .diskTotalSpeed:
            return 0...5_000_000_000
        case .systemPower, .inputPower, .batteryPower,
             .displayPower, .usbOutputPower, .chargingPower, .dischargingPower:
            return 0...300
        }
    }

    static func step(for metric: HardwareMonitorMetric) -> Double {
        switch metric {
        case .fan: return 100
        case .cpuFrequency: return 0.1
        case .memoryUsed, .memoryFree: return 1_073_741_824
        case .diskUsed, .diskFree, .diskExternalTotal, .diskExternalFree, .diskCombinedFree:
            return 10_000_000_000
        case .diskReadSpeed, .diskWriteSpeed, .diskTotalSpeed: return 1_000_000
        default: return 1
        }
    }

    static func displayInputRange(for metric: HardwareMonitorMetric) -> ClosedRange<Double> {
        metric.isTemperatureMetric ? -50...150 : stepperRange(for: metric)
    }

    static var capacityShareMetrics: Set<HardwareMonitorMetric> {
        [.memoryUsed, .memoryFree, .diskUsed, .diskFree,
         .diskExternalTotal, .diskExternalFree, .diskCombinedFree]
    }

    static func showsDisplayRange(for metric: HardwareMonitorMetric) -> Bool {
        !metric.isPercentageMetric && !metric.isSpeedMetric && metric != .fan
            && !capacityShareMetrics.contains(metric)
    }

    static func showsThresholds(for metric: HardwareMonitorMetric) -> Bool {
        guard !metric.usesStatusSnapshot else { return false }
        let options = HardwareMetricRingOptions.default(for: metric)
        return options.warningThreshold > 0 || options.criticalThreshold > 0
    }

    static func showsAdvancedRow(for metric: HardwareMonitorMetric) -> Bool {
        metric.isSpeedMetric || showsDisplayRange(for: metric) || showsThresholds(for: metric)
    }

    static func valueText(_ value: Double, for metric: HardwareMonitorMetric) -> String {
        if metric.isSpeedMetric || metric == .fan || metric.isPercentageMetric
            || metric.isTemperatureMetric || metric == .memoryPressure {
            return "\(Int(value.rounded()))"
        }
        guard let menuBarMetric = metric.menuBarMetric else {
            return "\(Int(value.rounded()))"
        }
        return MenuBarMetricRegistry.format(value, for: menuBarMetric)
    }

    static func rangeSubtitle(
        metric: HardwareMonitorMetric,
        options: HardwareMetricRingOptions,
        localization: Localization
    ) -> String? {
        guard showsDisplayRange(for: metric) else { return nil }
        let range = "\(localization.string(.settingsHardwareRingRange)): "
        if metric.isTemperatureMetric {
            return range + "\(Int(options.displayMinimum))–\(Int(options.displayMaximum))°C"
        }
        return range + valueText(options.displayMinimum, for: metric)
            + "–" + valueText(options.displayMaximum, for: metric)
    }
}

/// Per-metric advanced settings (warning/critical thresholds, display range and
/// speed cap) shared by the icon ring, the bottom indicator and System
/// Monitoring. Every edit writes a `HardwareRingConfiguration`: the store's for
/// the main icon, or the edited instance's when a context is passed.
struct HardwareMetricAdvancedRow: View {
    @ObservedObject var store: SettingsStore
    /// Set when the row sits inside an icon editor. The thresholds and display
    /// range are layered fields, so they follow that icon; the speed caps are
    /// shared appearance and stay on the store. `nil` keeps the store path used
    /// by System Monitoring.
    var context: IconEditorContextBox? = nil
    let metric: HardwareMonitorMetric
    /// `true` on the System Monitoring page, where the metrics collapse behind a
    /// disclosure so the page stays scannable. The leaf pages keep the row
    /// inline.
    var collapsible: Bool = false
    @EnvironmentObject private var localization: Localization
    @State private var isExpanded = false

    /// The ring configuration this row edits.
    private var configuration: HardwareRingConfiguration {
        context?.context.hardwareRingConfiguration ?? store.hardwareRingConfiguration
    }

    private func write(_ configuration: HardwareRingConfiguration) {
        if let context {
            context.context.hardwareRingConfiguration = configuration
        } else {
            store.hardwareRingConfiguration = configuration
        }
    }

    /// Speed caps are one stored value shared by every icon. An instance editor
    /// must not expose a control that would rewrite the main icon's cap; the
    /// page's shared-appearance notice says where it lives.
    private var showsSharedSpeedCap: Bool {
        context?.context.showsSharedAppearanceControls ?? true
    }

    var body: some View {
        if !HardwareMetricAdvancedPresentation.showsAdvancedRow(for: metric)
            || (metric.isSpeedMetric && !showsSharedSpeedCap) {
            EmptyView()
        } else if collapsible {
            VStack(spacing: 0) {
                SettingsDisclosureRow(
                    metric.systemImage,
                    tint: .orange,
                    title: label,
                    subtitle: summary,
                    isExpanded: $isExpanded
                )
                if isExpanded {
                    SettingsDivider()
                    expandedControls
                }
            }
        } else {
            inlineRow
        }
    }

    @ViewBuilder
    private var inlineRow: some View {
        if metric.isSpeedMetric {
            SettingsRow(
                title: label,
                subtitle: localization.string(.hardwareMonitorSpeedCapDescription),
                leading: { SettingsIcon(symbol: metric.systemImage, tint: .orange) },
                trailing: {
                    HardwareCapField(value: speedCapBinding, range: SettingsStore.hardwareSpeedCapRange)
                }
            )
        } else {
            SettingsRow(
                title: label,
                subtitle: rangeSubtitle,
                leading: { SettingsIcon(symbol: metric.systemImage, tint: .orange) },
                trailing: { controlColumn }
            )
        }
    }

    /// The expanded controls reuse the same bindings, ranges and disabled
    /// conditions as the inline layout; only their container changes.
    private var expandedControls: some View {
        controlColumn
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.leading, SettingsMetrics.dividerInset)
            .padding(.trailing, SettingsMetrics.rowPaddingH)
            .padding(.vertical, 6)
    }

    @ViewBuilder
    private var controlColumn: some View {
        if metric.isSpeedMetric {
            HardwareCapField(value: speedCapBinding, range: SettingsStore.hardwareSpeedCapRange)
        } else {
            VStack(alignment: .trailing, spacing: 6) {
                if HardwareMetricAdvancedPresentation.showsThresholds(for: metric) {
                    stepper(localization.string(.settingsHardwareRingWarning),
                            binding(\.warningThreshold), range: stepperRange,
                            step: HardwareMetricAdvancedPresentation.step(for: metric))
                        .disabled(!thresholdsEnabled)
                    stepper(localization.string(.settingsHardwareRingCritical),
                            binding(\.criticalThreshold), range: stepperRange,
                            step: HardwareMetricAdvancedPresentation.step(for: metric))
                        .disabled(!thresholdsEnabled)
                }
                if HardwareMetricAdvancedPresentation.showsDisplayRange(for: metric) {
                    stepper("\(localization.string(.settingsHardwareRingRange)) ↓",
                            binding(\.displayMinimum),
                            range: HardwareMetricAdvancedPresentation.displayInputRange(for: metric),
                            step: HardwareMetricAdvancedPresentation.step(for: metric))
                    stepper("\(localization.string(.settingsHardwareRingRange)) ↑",
                            binding(\.displayMaximum),
                            range: HardwareMetricAdvancedPresentation.displayInputRange(for: metric),
                            step: HardwareMetricAdvancedPresentation.step(for: metric))
                }
            }
        }
    }

    private var label: String { localization.string(metric.titleKey) }

    private var summary: String {
        HardwareMetricAdvancedSummary.text(
            metric: metric,
            options: configuration.options(for: metric),
            speedCap: metric == .downloadSpeed ? store.hardwareDownloadCapMbps : store.hardwareUploadCapMbps,
            localization: localization
        )
    }

    private var thresholdsEnabled: Bool {
        !configuration.color.monochrome && configuration.color.thresholdColors
    }

    private var stepperRange: ClosedRange<Double> {
        HardwareMetricAdvancedPresentation.stepperRange(for: metric)
    }

    private var rangeSubtitle: String? {
        HardwareMetricAdvancedPresentation.rangeSubtitle(
            metric: metric,
            options: configuration.options(for: metric),
            localization: localization
        )
    }

    private func binding(
        _ keyPath: WritableKeyPath<HardwareMetricRingOptions, Double>
    ) -> Binding<Double> {
        Binding(
            get: { configuration.options(for: metric)[keyPath: keyPath] },
            set: { newValue in
                var next = configuration
                var options = next.options(for: metric)
                options[keyPath: keyPath] = newValue
                next.overrides[metric] = options.normalized(for: metric)
                write(next)
            }
        )
    }

    private var speedCapBinding: Binding<Double> {
        metric == .downloadSpeed
            ? Binding(get: { store.hardwareDownloadCapMbps },
                      set: { store.hardwareDownloadCapMbps = $0.rounded() })
            : Binding(get: { store.hardwareUploadCapMbps },
                      set: { store.hardwareUploadCapMbps = $0.rounded() })
    }

    private func stepper(
        _ label: String,
        _ value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double
    ) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Stepper(value: value, in: range, step: step) {
                Text(HardwareMetricAdvancedPresentation.valueText(value.wrappedValue, for: metric))
                    .font(.system(size: 12, design: .monospaced))
                    .frame(minWidth: 44, maxWidth: 110, alignment: .trailing)
            }
            .controlSize(.small)
        }
    }
}

/// The collapsed summary line, kept as plain text so its units can be tested
/// without rendering the row.
@MainActor
enum HardwareMetricAdvancedSummary {
    /// Speed rows show their cap; the rest show the warning and critical
    /// thresholds in the metric's own unit.
    static func text(
        metric: HardwareMonitorMetric,
        options: HardwareMetricRingOptions,
        speedCap: Double,
        localization: Localization
    ) -> String {
        if metric.isSpeedMetric {
            return "\(Int(speedCap.rounded())) Mbps"
        }
        if !HardwareMetricAdvancedPresentation.showsThresholds(for: metric) {
            return HardwareMetricAdvancedPresentation.rangeSubtitle(
                metric: metric,
                options: options,
                localization: localization
            ) ?? ""
        }
        if metric == .fan {
            let warning = Int(options.warningThreshold.rounded())
            let critical = Int(options.criticalThreshold.rounded())
            return "\(localization.format(.hardwareMonitorRPM, "\(warning)")) · "
                + "\(localization.format(.hardwareMonitorRPM, "\(critical)"))"
        }
        let warning = HardwareMetricAdvancedPresentation.valueText(options.warningThreshold, for: metric)
        let critical = HardwareMetricAdvancedPresentation.valueText(options.criticalThreshold, for: metric)
        let unit = metric.isPercentageMetric ? "%" : metric.isTemperatureMetric ? "°C" : ""
        return "\(localization.string(.settingsHardwareRingWarning)) \(warning)\(unit) · "
            + "\(localization.string(.settingsHardwareRingCritical)) \(critical)\(unit)"
    }
}

/// A group of advanced metric settings with an optional "reset all" action.
struct HardwareMetricAdvancedGroup: View {
    @ObservedObject var store: SettingsStore
    let metrics: [HardwareMonitorMetric]
    var title: LocalizationKey = .settingsHardwareRingGroupAdvanced
    var showsReset: Bool = true
    @EnvironmentObject private var localization: Localization

    var body: some View {
        SettingsGroup(localization.string(title)) {
            ForEach(Array(metrics.enumerated()), id: \.element) { index, metric in
                if index > 0 { SettingsDivider() }
                HardwareMetricAdvancedRow(store: store, metric: metric, collapsible: true)
            }
            if showsReset {
                SettingsDivider()
                SettingsRow(
                    title: localization.string(.settingsHardwareRingReset),
                    subtitle: nil,
                    leading: { SettingsIcon(symbol: "arrow.counterclockwise", tint: .gray) },
                    trailing: {
                        Button(localization.string(.settingsHardwareRingReset)) { reset() }
                            .controlSize(.small)
                    }
                )
            }
        }
    }

    private func reset() {
        var configuration = store.hardwareRingConfiguration
        for metric in metrics { configuration.overrides[metric] = nil }
        store.hardwareRingConfiguration = configuration
    }
}
