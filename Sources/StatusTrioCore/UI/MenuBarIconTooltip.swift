import AppKit
import SwiftUI

enum MenuBarIconTooltipRegion: String, Equatable, Sendable {
    case top
    case center
    case bottom
}

struct MenuBarIconTooltipRow: Equatable, Sendable {
    let id: String
    var titleKey: LocalizationKey? = nil
    var customTitle: String? = nil
    var value: String? = nil

    @MainActor func title(localization: Localization) -> String {
        if let customTitle { return customTitle }
        return titleKey.map { localization.string($0) } ?? ""
    }
}

struct MenuBarIconTooltipSection: Equatable, Sendable {
    let region: MenuBarIconTooltipRegion
    let titleKey: LocalizationKey
    let rows: [MenuBarIconTooltipRow]
}

struct MenuBarIconTooltipDescriptor: Equatable, Sendable {
    let sections: [MenuBarIconTooltipSection]

    var isEmpty: Bool { sections.allSatisfy { $0.rows.isEmpty } }

    func region(at point: NSPoint, in frame: NSRect) -> MenuBarIconTooltipRegion? {
        let visible = sections.filter { !$0.rows.isEmpty }
        guard !visible.isEmpty, frame.width > 0, frame.height > 0,
              PopoverHoverPresentation.containsInclusive(frame, point) else { return nil }
        if visible.count == 1 { return visible[0].region }

        let y = (point.y - frame.minY) / frame.height
        let hasCenter = visible.contains { $0.region == .center }
        if !hasCenter {
            return y >= 0.5 ? .top : .bottom
        }
        if !visible.contains(where: { $0.region == .top }) {
            return y >= 0.5 ? .center : .bottom
        }
        if !visible.contains(where: { $0.region == .bottom }) {
            return y >= 0.5 ? .top : .center
        }
        if y < 0.22 { return .bottom }
        if y < 0.68 { return .center }
        return .top
    }
}

struct MenuBarIconTooltipTarget {
    let kind: MenuBarHoverTargetKind
    let frame: NSRect
    let descriptor: MenuBarIconTooltipDescriptor

    static func groupMemberFrame(
        buttonFrame: NSRect,
        contentFrame: NSRect?,
        compositionSize: NSSize,
        range: Range<CGFloat>
    ) -> NSRect {
        let localContent = contentFrame ?? StatusIconGeometry.contentFrame(
            in: NSRect(origin: .zero, size: buttonFrame.size),
            contentSize: compositionSize
        )
        guard compositionSize.width > 0 else { return .zero }
        let scale = localContent.width / compositionSize.width
        return NSRect(
            x: buttonFrame.minX + localContent.minX + range.lowerBound * scale,
            y: buttonFrame.minY + localContent.minY,
            width: (range.upperBound - range.lowerBound) * scale,
            height: localContent.height
        )
    }
}

struct MenuBarIconTooltipHoverState {
    struct Identity: Equatable {
        let kind: MenuBarHoverTargetKind
        let region: MenuBarIconTooltipRegion
    }

    enum Action: Equatable {
        case none
        case schedule
        case show
        case hide
    }

    private(set) var current: Identity?
    private(set) var isVisible = false

    static func allowsTooltip(
        settingEnabled: Bool,
        panelHoverEnabled: Bool,
        panelShown: Bool
    ) -> Bool {
        settingEnabled && !panelHoverEnabled && !panelShown
    }

    mutating func update(to next: Identity?) -> Action {
        guard next != current else { return .none }
        let previous = current
        current = next
        guard next != nil else {
            isVisible = false
            return .hide
        }
        if isVisible, previous?.kind == next?.kind { return .show }
        isVisible = false
        return .schedule
    }

    mutating func didShow() {
        isVisible = current != nil
    }

    mutating func reset() {
        current = nil
        isVisible = false
    }
}

enum MenuBarIconTooltipBuilder {
    static func resolved(
        configuration: IconConfigurationV1,
        inputs: IconPresentationInputs,
        resolution: IconResolutionOutput,
        now: Date,
        registry: IconContentPluginRegistry
    ) -> MenuBarIconTooltipDescriptor {
        MenuBarIconTooltipDescriptor(sections: [
            MenuBarIconTooltipSection(
                region: .top,
                titleKey: .menuBarTooltipTopAndRing,
                rows: uniqueRows(
                    ringRows(
                        configuration: configuration,
                        inputs: inputs,
                        resolution: resolution,
                        now: now,
                        registry: registry
                    )
                )
            ),
            MenuBarIconTooltipSection(
                region: .center,
                titleKey: .menuBarTooltipCenter,
                rows: centerRows(
                    configuration: configuration,
                    inputs: inputs,
                    resolution: resolution,
                    registry: registry
                )
            ),
            MenuBarIconTooltipSection(
                region: .bottom,
                titleKey: .menuBarTooltipBottom,
                rows: footerRows(
                    configuration: configuration,
                    inputs: inputs,
                    resolution: resolution,
                    now: now,
                    registry: registry
                )
            ),
        ])
    }

    static func text(
        _ content: MenuBarLineContent,
        readings: [MenuBarMetricID: MenuBarMetricReading]
    ) -> MenuBarIconTooltipDescriptor {
        let top = lineRows(content.top, line: "top", readings: readings)
        let bottom = lineRows(content.bottom, line: "bottom", readings: readings)
        if content.layoutMode.isDoubleLine {
            return MenuBarIconTooltipDescriptor(sections: [
                MenuBarIconTooltipSection(region: .top, titleKey: .menuBarTooltipTopLine, rows: top),
                MenuBarIconTooltipSection(region: .bottom, titleKey: .menuBarTooltipBottomLine, rows: bottom),
            ])
        }
        return MenuBarIconTooltipDescriptor(sections: [
            MenuBarIconTooltipSection(region: .center, titleKey: .menuBarTooltipContent, rows: top + bottom),
        ])
    }

    private static func lineRows(
        _ line: MenuBarLine?,
        line lineID: String,
        readings: [MenuBarMetricID: MenuBarMetricReading]
    ) -> [MenuBarIconTooltipRow] {
        guard let line else { return [] }
        return line.elements.enumerated().compactMap { index, element in
            let id = "\(lineID).\(index).\(element.id.uuidString)"
            switch element.content {
            case let .metric(metric):
                return MenuBarIconTooltipRow(
                    id: id,
                    titleKey: MenuBarMetricRegistry.titleKey(for: metric),
                    value: readings[metric]?.text
                )
            case let .text(text) where !text.isEmpty:
                return MenuBarIconTooltipRow(id: id, customTitle: text)
            case .text, .icon:
                return nil
            }
        }
    }

    private static func ringRows(
        configuration: IconConfigurationV1,
        inputs: IconPresentationInputs,
        resolution: IconResolutionOutput,
        now: Date,
        registry: IconContentPluginRegistry
    ) -> [MenuBarIconTooltipRow] {
        guard resolution.scene.outerRing != nil else { return [] }
        let trace = resolution.trace.outerRing
        let source = trace.selectedSourceID.flatMap(RingSource.init(rawValue:))
        switch source {
        case .systemBattery:
            return [row(
                "ring.battery",
                titleKey: .settingsRingContentSystemBattery,
                value: percent(inputs.snapshot.battery.rawPercentage.map(Double.init))
            )]
        case .airPodsBattery:
            return airPodsRows(
                inputs.sources.airPodsBattery,
                behavior: configuration.behaviors.airPodsRing
            )
        case .hardwareMonitor:
            return hardwareRingRows(
                configuration.behaviors.hardwareRing,
                inputs: inputs,
                now: now
            )
        case .automaticLegacy:
            return [row(
                "ring.battery",
                titleKey: .settingsRingContentSystemBattery,
                value: percent(inputs.snapshot.battery.rawPercentage.map(Double.init))
            )]
        case .some(.none), nil:
            guard let binding = trace.binding else { return [] }
            return [presentationRow("ring.custom", binding: binding, registry: registry)]
        }
    }

    private static func airPodsRows(
        _ snapshot: AirPodsBatteryIconSnapshot?,
        behavior: AirPodsRingBehavior
    ) -> [MenuBarIconTooltipRow] {
        guard let snapshot else {
            return [row("ring.airpods", titleKey: .settingsRingContentAirPodsBattery)]
        }
        if behavior == .dual {
            return [
                row("ring.airpods.left", titleKey: .menuBarTooltipAirPodsLeft, value: percent(snapshot.left.map(Double.init))),
                row("ring.airpods.right", titleKey: .menuBarTooltipAirPodsRight, value: percent(snapshot.right.map(Double.init))),
            ]
        }
        let average = [snapshot.left, snapshot.right].compactMap { $0 }
        let value = snapshot.main ?? (average.isEmpty ? nil : average.reduce(0, +) / average.count)
        return [row(
            "ring.airpods.main",
            titleKey: .settingsRingContentAirPodsBattery,
            value: percent(value.map(Double.init))
        )]
    }

    private static func hardwareRingRows(
        _ configuration: HardwareRingConfiguration,
        inputs: IconPresentationInputs,
        now: Date
    ) -> [MenuBarIconTooltipRow] {
        var rows: [MenuBarIconTooltipRow] = []
        let normalized = configuration.normalized()
        rows.append(row(
            "ring.primary",
            titleKey: normalized.primaryMetric.titleKey,
            value: hardwareValue(normalized.primaryMetric, configuration: normalized, inputs: inputs, now: now)
        ))
        if normalized.layout == .dual, let secondary = normalized.normalizedSecondaryMetric {
            rows.append(row(
                "ring.secondary",
                titleKey: secondary.titleKey,
                value: hardwareValue(secondary, configuration: normalized, inputs: inputs, now: now)
            ))
        }
        switch normalized.topContent {
        case let .value(metric):
            rows.append(row(
                "ring.top.value",
                titleKey: metric.titleKey,
                value: hardwareValue(metric, configuration: normalized, inputs: inputs, now: now)
            ))
        case let .symbol(metric):
            rows.append(row("ring.top.symbol", titleKey: metric.titleKey))
        case .batteryPercentage:
            rows.append(row(
                "ring.top.battery",
                titleKey: .settingsHardwareRingTopBatteryPercentage,
                value: percent(inputs.snapshot.battery.rawPercentage.map(Double.init))
            ))
        case .chargingIndicator:
            rows.append(row("ring.top.charging", titleKey: .settingsHardwareRingTopChargingIndicator))
        case .memoryPressure:
            rows.append(row(
                "ring.top.pressure",
                titleKey: .hardwareDetailPressure,
                value: hardwareValue(.memoryPressure, configuration: normalized, inputs: inputs, now: now)
            ))
        case .automatic, .hidden:
            break
        }
        return rows
    }

    private static func centerRows(
        configuration: IconConfigurationV1,
        inputs: IconPresentationInputs,
        resolution: IconResolutionOutput,
        registry: IconContentPluginRegistry
    ) -> [MenuBarIconTooltipRow] {
        guard let state = resolution.scene.center else { return [] }
        if resolution.centerSource == .automaticLegacy {
            let base = configuration.compositionLegacyPresentationConfiguration
            let legacy = inputs.runtimeOptions?.applying(to: base) ?? base
            return automaticCenterRows(
                source: legacy.connection.centerSource,
                inputs: inputs,
                state: state,
                registry: registry
            )
        }
        if resolution.centerSource == .power {
            return [row("center.power", titleKey: .settingsNetworkCenterSourcePower, value: centerValue(state))]
        }
        if resolution.centerSource == .chargingStatus {
            return [row("center.charging", titleKey: .settingsMiddleIconChargingStatus, value: centerValue(state))]
        }
        if resolution.centerSource == .hardwareMetric {
            let metric = resolution.resolvedCenterMetric ?? inputs.centerMetric
            return [row("center.metric", titleKey: metric.titleKey, value: centerValue(state))]
        }
        if let source = resolution.centerSource,
           let binding = IconContentLegacyAdapter.binding(for: source) {
            var result = presentationRow("center", binding: binding, registry: registry)
            result.value = centerValue(state)
            return [result]
        }
        if let binding = resolution.trace.center.binding {
            var result = presentationRow("center.custom", binding: binding, registry: registry)
            result.value = centerValue(state)
            return [result]
        }
        return []
    }

    private static func automaticCenterRows(
        source: ConnectionCenterSource,
        inputs: IconPresentationInputs,
        state: CenterState,
        registry: IconContentPluginRegistry
    ) -> [MenuBarIconTooltipRow] {
        let value = centerValue(state)
        switch source {
        case .network:
            return [centerSourceRow(.network, value: value, registry: registry)]
        case .bluetoothDevice:
            let resolved: CenterSource = inputs.audioIcon == nil ? .network : .bluetoothAudioOutput
            return [centerSourceRow(resolved, value: value, registry: registry)]
        case .inputSource:
            return [centerSourceRow(.inputSource, value: value, registry: registry)]
        case .batteryPercentage:
            return [centerSourceRow(.systemBatteryPercentage, value: value, registry: registry)]
        case .power:
            return [row("center.power", titleKey: .settingsNetworkCenterSourcePower, value: value)]
        case .chargingStatus:
            return [row("center.charging", titleKey: .settingsMiddleIconChargingStatus, value: value)]
        case .hardwareMetric:
            return [row("center.metric", titleKey: inputs.centerMetric.titleKey, value: value)]
        case .customIcon:
            return [row("center.custom", titleKey: .settingsMiddleIconCustomIcon, value: value)]
        }
    }

    private static func centerSourceRow(
        _ source: CenterSource,
        value: String?,
        registry: IconContentPluginRegistry
    ) -> MenuBarIconTooltipRow {
        guard let binding = IconContentLegacyAdapter.binding(for: source) else {
            return MenuBarIconTooltipRow(id: "center", value: value)
        }
        var result = presentationRow("center", binding: binding, registry: registry)
        result.value = value
        return result
    }

    private static func footerRows(
        configuration: IconConfigurationV1,
        inputs: IconPresentationInputs,
        resolution: IconResolutionOutput,
        now: Date,
        registry: IconContentPluginRegistry
    ) -> [MenuBarIconTooltipRow] {
        guard resolution.scene.footer != nil else { return [] }
        let snapshot = inputs.snapshot
        switch resolution.scene.bottomIndicatorSource {
        case .volume:
            return [row(
                "footer.volume",
                titleKey: .hardwareMonitorVolume,
                value: snapshot.volume.scalar.flatMap { percent($0 * 100) }
            )]
        case .wifi:
            return [row(
                "footer.wifi",
                titleKey: .hardwareMonitorSignalStrength,
                value: footerPercent(resolution.scene.footer)
            )]
        case .battery:
            return [row(
                "footer.battery",
                titleKey: .settingsHardwareRingTopBatteryPercentage,
                value: percent(snapshot.battery.rawPercentage.map(Double.init))
            )]
        case .metric:
            let metric = inputs.bottomIndicatorMetric
            return [row(
                "footer.metric",
                titleKey: metric.titleKey,
                value: metric.hardwareMetric.flatMap {
                    hardwareValue(
                        $0,
                        configuration: configuration.behaviors.hardwareRing,
                        inputs: inputs,
                        now: now
                    )
                } ?? footerPercent(resolution.scene.footer)
            )]
        case .hidden:
            return []
        @unknown default:
            guard let binding = resolution.trace.footer.binding else { return [] }
            return [presentationRow("footer.custom", binding: binding, registry: registry)]
        }
    }

    private static func presentationRow(
        _ id: String,
        binding: IconContentBinding,
        registry: IconContentPluginRegistry
    ) -> MenuBarIconTooltipRow {
        let presentation = registry.presentation(for: binding)
        let customTitle = binding.isExternalSource
            ? (presentation?.displayTitle ?? binding.presentationID)
            : nil
        return MenuBarIconTooltipRow(
            id: id,
            titleKey: presentation?.title,
            customTitle: customTitle
        )
    }

    private static func centerValue(_ state: CenterState) -> String? {
        if case let .text(text) = state { return text.text }
        return nil
    }

    private static func footerPercent(_ state: FooterState?) -> String? {
        switch state {
        case let .dots(dots) where dots.count > 0:
            return percent(Double(dots.activeCount) / Double(dots.count) * 100)
        case let .arc(arc):
            return percent(arc.progress * 100)
        default:
            return nil
        }
    }

    private static func hardwareValue(
        _ metric: HardwareMonitorMetric,
        configuration: HardwareRingConfiguration,
        inputs: IconPresentationInputs,
        now: Date
    ) -> String? {
        let snapshot = inputs.snapshot
        switch metric {
        case .batteryLevel:
            return percent(snapshot.battery.rawPercentage.map(Double.init))
        case .volume:
            return snapshot.volume.scalar.flatMap { percent($0 * 100) }
        case .wifiSignal:
            return snapshot.wifi.rssi.flatMap { percent(Double(max(0, min(100, 2 * ($0 + 100))))) }
        case .memoryPressure:
            guard let value = inputs.sources.hardwareMetrics.memoryPressure?.percent else { return nil }
            return percent(Double(value))
        default:
            break
        }
        let auxiliary = HardwareMonitorAuxiliarySamples.make(
            status: snapshot,
            hardware: inputs.sources.hardwareMetrics,
            power: inputs.sources.powerSampling,
            externalVolumePaths: inputs.sources.externalVolumePaths,
            now: now
        )
        let sample = HardwareRingMapper.sample(
            for: metric,
            in: inputs.sources.hardwareMetrics,
            auxiliary: auxiliary
        )
        guard let value = HardwareRingMapper.displayValue(for: metric, sample: sample, at: now) else {
            return nil
        }
        switch sample.unit {
        case .percent:
            return percent(value)
        case .celsius:
            return configuration.temperatureUnitStyle.text(for: value)
        case .rpm:
            return String(format: "%.0f RPM", value)
        case .bytesPerSecond:
            return NetworkSpeedFormatter.display(bytesPerSecond: value, style: .standard)
        case .bytes:
            return metric == .memoryUsed || metric == .memoryFree
                ? HardwareDetailFormat.memoryBytes(value)
                : HardwareDetailFormat.bytes(value)
        case .watts:
            if metric == .batteryPower {
                if abs(value) < 0.05 { return "0.0 W" }
                return String(format: "%+.1f W", value)
            }
            return String(format: "%.1f W", max(0, value))
        case .gigahertz:
            return HardwareDetailFormat.frequency(value)
        case .none:
            return String(format: "%.1f", value)
        }
    }

    private static func percent(_ value: Double?) -> String? {
        guard let value, value.isFinite else { return nil }
        return String(format: "%.0f%%", min(100, max(0, value)))
    }

    private static func row(
        _ id: String,
        titleKey: LocalizationKey,
        value: String? = nil
    ) -> MenuBarIconTooltipRow {
        MenuBarIconTooltipRow(id: id, titleKey: titleKey, value: value)
    }

    private static func uniqueRows(
        _ rows: [MenuBarIconTooltipRow]
    ) -> [MenuBarIconTooltipRow] {
        var seen: Set<String> = []
        return rows.filter { row in
            let key = [
                row.titleKey?.rawValue ?? "",
                row.customTitle ?? "",
                row.value ?? "",
            ].joined(separator: "|")
            return seen.insert(key).inserted
        }
    }
}

@MainActor
enum MenuBarIconTooltipLayout {
    static let minimumWidth: CGFloat = 140
    static let maximumWidth: CGFloat = 220

    static func width(
        for descriptor: MenuBarIconTooltipDescriptor,
        localization: Localization
    ) -> CGFloat {
        let rowFont = NSFont.systemFont(ofSize: 11)
        let headingFont = NSFont.systemFont(ofSize: 9, weight: .semibold)
        let contentWidth = descriptor.sections.reduce(CGFloat(0)) { result, section in
            let headingWidth = textWidth(
                localization.string(section.titleKey),
                font: headingFont
            )
            let rowWidth = section.rows.reduce(CGFloat(0)) { result, row in
                let title = textWidth(row.title(localization: localization), font: rowFont)
                let value = textWidth(row.value ?? "", font: rowFont)
                return max(result, title + value + (value > 0 ? 8 : 0))
            }
            return max(result, headingWidth, rowWidth)
        }
        return min(maximumWidth, max(minimumWidth, ceil(contentWidth + 26)))
    }

    private static func textWidth(_ text: String, font: NSFont) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        return (text as NSString).size(withAttributes: [.font: font]).width
    }
}

private struct MenuBarIconTooltipView: View {
    let descriptor: MenuBarIconTooltipDescriptor
    let highlightedRegion: MenuBarIconTooltipRegion
    let localization: Localization
    let width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(descriptor.sections.filter { !$0.rows.isEmpty }, id: \.region) { section in
                VStack(alignment: .leading, spacing: 2) {
                    Text(localization.string(section.titleKey))
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                    ForEach(section.rows, id: \.id) { row in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(row.title(localization: localization))
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            if let value = row.value {
                                Text(value)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }
                        .font(.system(size: 11))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 5)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color.accentColor.opacity(section.region == highlightedRegion ? 0.13 : 0))
                )
            }
        }
        .padding(4)
        .frame(width: width, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
        )
        .environment(\.locale, localization.resolvedLanguage.locale)
    }
}

@MainActor
final class MenuBarIconTooltipPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    @objc(_hasActiveAppearanceIgnoringKeyFocus)
    private func keepsActiveGlassAppearanceIgnoringKeyFocus() -> Bool {
        true
    }
}

@MainActor
final class MenuBarIconTooltipController {
    static let showDelay: Duration = .milliseconds(450)

    private var panel: NSPanel?
    private var hostingController: NSHostingController<MenuBarIconTooltipView>?
    private var contentController: StatusPanelContentViewController?
    private var backgroundStyle = PanelBackgroundStyle.systemDefault
    private var liquidGlassAppearance = LiquidGlassAppearance.standard
    private var spaceMonitor: (any SpaceTransitionMonitoring)?
    private let spaceMonitorFactory: () -> any SpaceTransitionMonitoring

    init(spaceMonitorFactory: @escaping () -> any SpaceTransitionMonitoring = { SpaceTransitionMonitor() }) {
        self.spaceMonitorFactory = spaceMonitorFactory
    }

    var isVisible: Bool { panel?.isVisible == true }

    static func unifiedAppearance(
        _ appearance: LiquidGlassAppearance
    ) -> LiquidGlassAppearance {
        LiquidGlassAppearance(
            translucency: appearance.translucency,
            usesAccentTint: appearance.usesAccentTint,
            layout: .unified
        )
    }

    func applyBackgroundStyle(_ style: PanelBackgroundStyle) {
        backgroundStyle = style
        contentController?.applyBackgroundStyle(style)
    }

    func applyLiquidGlassAppearance(_ appearance: LiquidGlassAppearance) {
        let unified = Self.unifiedAppearance(appearance)
        liquidGlassAppearance = unified
        contentController?.applyLiquidGlassAppearance(unified)
    }

    func refreshLiquidGlassAppearanceForSystemColors() {
        contentController?.refreshLiquidGlassAppearanceForSystemColors()
    }

    func refreshBackgroundForAccessibilityChange() {
        contentController?.refreshBackgroundForAccessibilityChange()
    }

    func show(
        _ descriptor: MenuBarIconTooltipDescriptor,
        highlightedRegion: MenuBarIconTooltipRegion,
        localization: Localization,
        anchoredTo frame: NSRect
    ) {
        guard !descriptor.isEmpty else { return }
        let view = MenuBarIconTooltipView(
            descriptor: descriptor,
            highlightedRegion: highlightedRegion,
            localization: localization,
            width: MenuBarIconTooltipLayout.width(for: descriptor, localization: localization)
        )
        if let hostingController {
            hostingController.rootView = view
        } else {
            hostingController = NSHostingController(rootView: view)
        }
        guard let hostingController else { return }

        if panel == nil {
            let panel = MenuBarIconTooltipPanel(
                contentRect: .zero,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.isReleasedWhenClosed = false
            panel.isFloatingPanel = true
            panel.level = .popUpMenu
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.ignoresMouseEvents = true
            panel.hidesOnDeactivate = false
            panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
            self.panel = panel
        }
        guard let panel else { return }
        let contentController = contentController ?? StatusPanelContentViewController(
            hostingController: hostingController,
            backgroundStyle: backgroundStyle,
            liquidGlassAppearance: liquidGlassAppearance,
            cornerRadius: 8
        )
        self.contentController = contentController
        contentController.applyBackgroundStyle(backgroundStyle)
        contentController.applyLiquidGlassAppearance(liquidGlassAppearance)
        panel.contentViewController = contentController
        hostingController.view.layoutSubtreeIfNeeded()
        let size = hostingController.view.fittingSize
        panel.setContentSize(size)
        position(panel, anchoredTo: frame)

        if !panel.isVisible {
            panel.orderFrontRegardless()
            let monitor = spaceMonitorFactory()
            spaceMonitor = monitor
            monitor.start { [weak self] in
                self?.hide()
            }
        }
    }

    func hide() {
        spaceMonitor?.stop()
        spaceMonitor = nil
        panel?.orderOut(nil)
    }

    private func position(_ panel: NSPanel, anchoredTo frame: NSRect) {
        let screen = NSScreen.screens.first { NSMouseInRect(frame.center, $0.frame, false) }
            ?? NSScreen.main
        let visible = screen?.visibleFrame ?? frame
        let margin: CGFloat = 8
        let width = panel.frame.width
        let height = panel.frame.height
        let x = min(
            max(frame.midX - width / 2, visible.minX + margin),
            max(visible.minX + margin, visible.maxX - width - margin)
        )
        let below = frame.minY - height - 6
        let y = below >= visible.minY + margin ? below : min(frame.maxY + 6, visible.maxY - height - margin)
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }
}

private extension NSRect {
    var center: NSPoint { NSPoint(x: midX, y: midY) }
}
