import Foundation
import PowerHelperProtocol

struct HelperLaunchConfiguration {
    let machServiceName: String
    let clientRequirement: String

    static func resolve(arguments: [String]) -> HelperLaunchConfiguration {
        var machService: String?
        var bundleID: String?
        var certSHA1: String?

        var index = 1
        while index < arguments.count {
            let flag = arguments[index]
            let nextIndex = index + 1
            if nextIndex < arguments.count {
                switch flag {
                case "--mach-service":
                    machService = arguments[nextIndex]
                    index += 2
                    continue
                case "--client-bundle-id":
                    bundleID = arguments[nextIndex]
                    index += 2
                    continue
                case "--client-cert-sha1":
                    certSHA1 = arguments[nextIndex]
                    index += 2
                    continue
                default:
                    break
                }
            }
            index += 1
        }

        if let machService, let bundleID, let certSHA1,
           isValidBundleID(bundleID),
           isValidSHA1Hex(certSHA1),
           machService == PowerHelperConstants.localMachServiceName(bundleIdentifier: bundleID) {
            return HelperLaunchConfiguration(
                machServiceName: machService,
                clientRequirement: PowerHelperConstants.localClientRequirementString(
                    bundleIdentifier: bundleID,
                    certificateLeafSHA1: certSHA1
                )
            )
        }

        return HelperLaunchConfiguration(
            machServiceName: PowerHelperConstants.machServiceName,
            clientRequirement: ClientRequirement.string
        )
    }

    private static func isValidBundleID(_ value: String) -> Bool {
        !value.isEmpty && value.allSatisfy { ch in
            ch.isASCII && (ch.isLetter || ch.isNumber || ch == "." || ch == "-" || ch == "_")
        }
    }

    private static func isValidSHA1Hex(_ value: String) -> Bool {
        value.count == 40 && value.allSatisfy { ch in
            ch.isASCII && ch.isHexDigit
        }
    }
}

let launchConfig = HelperLaunchConfiguration.resolve(arguments: CommandLine.arguments)

// Privileged LaunchDaemon entry point. Runs as root under launchd, started on
// demand when the app first connects to the Mach service and idle-exits when no
// connection remains. It never daemonizes itself: launchd owns the service name.

// launchd keeps an on-demand job running until the job exits itself, so the
// daemon owns its own lifetime: the monitor ends the process once the app's
// connections are gone instead of leaving a root daemon behind.
let idleExit = IdleExitMonitor()

// Durable ownership record lives in a root-owned directory so a crash or a
// failed write cannot lose the stock charge value. The directory is created by
// the helper itself; the app never writes here.
let journalDirectory = URL(fileURLWithPath: "/Library/Application Support/StatusTrio", isDirectory: true)
let legacyService = LegacyChargeLimitService(
    executor: IOKitLegacySMCExecutor(),
    journal: FileLegacyChargeLimitJournal(directory: journalDirectory),
    battery: SystemLegacyBatteryProvider(),
    hardware: LegacyHelperEnvironment.facts(),
    // A cap whose client vanished must not be abandoned: keep the root daemon
    // alive until the stock values are actually restored.
    recoveryDemandChanged: { required in idleExit.setRecoveryRequired(required) }
)
// A journal left by a killed helper is reconciled before the daemon serves any
// request. A failed reconciliation raises the recovery demand, so the idle
// monitor will not exit and abandon a capped battery.
_ = legacyService.reconcileAtStartup()
let delegate = ListenerDelegate(
    lowPowerMode: PowerModeService(),
    legacy: legacyService,
    idleExit: idleExit,
    clientRequirement: launchConfig.clientRequirement
)
let listener = NSXPCListener(machServiceName: launchConfig.machServiceName)
listener.delegate = delegate
// Authoritative client gate: Foundation evaluates this against the peer's audit
// token before consulting the delegate, so a wrongly signed caller never
// reaches the service. A malformed requirement throws here, which fails the
// daemon loudly rather than silently accepting every client.
listener.setConnectionCodeSigningRequirement(launchConfig.clientRequirement)
listener.activate()
idleExit.start()
dispatchMain()
