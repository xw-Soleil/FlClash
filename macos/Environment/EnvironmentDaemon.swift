import Foundation
import SystemConfiguration

private func consoleUser(_ uid: uid_t) -> Bool {
    var active: uid_t = 0
    guard uid != 0, SCDynamicStoreCopyConsoleUser(nil, &active, nil) != nil else { return false }
    return uid == active
}

private final class EnvironmentSession: NSObject, EnvironmentXPC {
    private static let writes = DispatchQueue(label: EnvironmentIdentity.daemon)
    private let user: uid_t

    init(user: uid_t) {
        self.user = user
    }

    func ping(reply: @escaping (Bool) -> Void) {
        reply(consoleUser(user))
    }

    func apply(_ zone: String?, automatic: Int, automaticFirst: Bool,
               deadline: UInt64, reply: @escaping (Bool) -> Void) {
        let now = DispatchTime.now().uptimeNanoseconds
        guard deadline > now, deadline - now <= 12_000_000_000,
              let mode = AutomaticTimezone(rawValue: automatic),
              mode != .unchanged || zone != nil else { return reply(false) }
        if let zone {
            guard zone.utf8.count <= 128,
                  zone.range(of: #"\A[A-Za-z][A-Za-z0-9_+-]*(/[A-Za-z0-9_+-]+)*\z"#, options: .regularExpression) != nil,
                  TimeZone(identifier: zone) != nil else { return reply(false) }
        }
        let limit = DispatchTime(uptimeNanoseconds: deadline)
        Self.writes.async {
            func run(_ executable: String, _ arguments: [String]) -> Bool {
                guard consoleUser(self.user), DispatchTime.now() < limit else { return false }
                let child = Process()
                child.executableURL = URL(fileURLWithPath: executable)
                child.arguments = arguments
                child.environment = ["LC_ALL": "C", "LANG": "C", "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
                child.standardOutput = FileHandle.nullDevice
                child.standardError = FileHandle.nullDevice
                let finished = DispatchSemaphore(value: 0)
                child.terminationHandler = { _ in finished.signal() }
                do { try child.run() } catch { return false }
                guard finished.wait(timeout: limit) == .success else {
                    if child.isRunning { child.terminate() }
                    return false
                }
                return child.terminationStatus == 0
            }

            func setAutomatic() -> Bool {
                let domain = "/Library/Preferences/com.apple.timezone.auto"
                switch mode {
                case .unchanged:
                    return true
                case .remove:
                    return run("/usr/bin/defaults", ["delete", domain, "Active"])
                case .off, .on:
                    return run("/usr/bin/defaults", ["write", domain, "Active", "-bool", mode == .on ? "true" : "false"])
                }
            }

            if automaticFirst && !setAutomatic() { return reply(false) }
            if let zone {
                guard run("/usr/sbin/systemsetup", ["-settimezone", zone]),
                      let target = try? FileManager.default.destinationOfSymbolicLink(atPath: "/etc/localtime"),
                      target.hasSuffix("/zoneinfo/" + zone) || target.hasSuffix("/zoneinfo.default/" + zone)
                else { return reply(false) }
            }
            reply(automaticFirst || setAutomatic())
        }
    }
}

@main private final class EnvironmentDaemon: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        let uid = connection.effectiveUserIdentifier
        guard consoleUser(uid) else { return false }
        connection.exportedInterface = NSXPCInterface(with: EnvironmentXPC.self)
        connection.exportedObject = EnvironmentSession(user: uid)
        connection.resume()
        return true
    }

    static func main() {
        guard geteuid() == 0,
              let app = EnvironmentIdentity.peerRequirement(own: EnvironmentIdentity.daemon, peer: EnvironmentIdentity.app)
        else { exit(EXIT_FAILURE) }
        let listener = NSXPCListener(machServiceName: EnvironmentIdentity.daemon)
        let delegate = EnvironmentDaemon()
        listener.setConnectionCodeSigningRequirement(app)
        listener.delegate = delegate
        listener.resume()
        withExtendedLifetime((listener, delegate)) { dispatchMain() }
    }
}
