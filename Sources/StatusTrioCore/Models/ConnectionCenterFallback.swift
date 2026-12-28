import Foundation

enum ConnectionCenterFallback: String, CaseIterable, Identifiable, Codable, Sendable {
    case network
    case followTopMarker
    case hardwareMetric
    case inputSource
    case batteryPercentage
    case power
    case chargingStatus
    case none

    var id: Self { self }

    var needsPowerSampling: Bool { self == .power }
    var needsInputSource: Bool { self == .inputSource }

    static func selectableOptions(for source: ConnectionCenterSource) -> [ConnectionCenterFallback] {
        switch source {
        case .batteryPercentage, .chargingStatus:
            return allCases.filter { $0 != .batteryPercentage && $0 != .chargingStatus }
        default:
            return allCases
        }
    }
}
