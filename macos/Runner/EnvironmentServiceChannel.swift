import FlutterMacOS
import Foundation
import ServiceManagement

enum EnvironmentServiceChannel {
    private static let work = DispatchQueue(label: "com.follow.clash.environment.requests")

    static func register(on messenger: FlutterBinaryMessenger) {
        let channel = FlutterMethodChannel(name: EnvironmentIdentity.daemon, binaryMessenger: messenger)
        channel.setMethodCallHandler { call, result in
            guard #available(macOS 13.0, *) else { return result("unsupported") }
            if call.method == "settings" {
                SMAppService.openSystemSettingsLoginItems()
                return result(nil)
            }
            let deadline = DispatchTime.now() + (call.method == "status" ? 3 : 10)
            work.async {
                handle(call, deadline: deadline) { value in DispatchQueue.main.async { result(value) } }
            }
        }
    }

    @available(macOS 13.0, *)
    private static func handle(_ call: FlutterMethodCall, deadline: DispatchTime, reply: @escaping FlutterResult) {
        guard let requirement = EnvironmentIdentity.peerRequirement(
            own: EnvironmentIdentity.app, peer: EnvironmentIdentity.daemon
        ) else { return reply("unsigned") }
        let service = SMAppService.daemon(plistName: EnvironmentIdentity.daemon + ".plist")
        switch call.method {
        case "register", "unregister":
            do {
                if call.method == "register" {
                    guard EnvironmentIdentity.verifyHelper(requirement) else { return reply("unsigned") }
                    try service.register()
                } else {
                    try service.unregister()
                }
                reply(nil)
            } catch {
                if call.method == "register" && service.status == .requiresApproval { return reply(nil) }
                reply(FlutterError(code: "registration", message: nil, details: (error as NSError).code))
            }
        case "status", "apply":
            switch service.status {
            case .notRegistered:
                if call.method == "status" && !EnvironmentIdentity.verifyHelper(requirement) { return reply("unsigned") }
                return reply("disabled")
            case .requiresApproval: return reply("pending")
            case .enabled: break
            default: return reply("unavailable")
            }
            guard DispatchTime.now() < deadline else { return reply("disconnected") }
            let probe = call.method == "status"
            let connection = NSXPCConnection(machServiceName: EnvironmentIdentity.daemon, options: .privileged)
            connection.setCodeSigningRequirement(requirement)
            connection.remoteObjectInterface = NSXPCInterface(with: EnvironmentXPC.self)
            connection.resume()
            var completed = false
            let finish: (Bool) -> Void = { ok in
                work.async {
                    guard !completed else { return }
                    completed = true
                    connection.invalidate()
                    reply(ok ? "enabled" : "disconnected")
                }
            }
            work.asyncAfter(deadline: deadline + 1) { finish(false) }
            guard let remote = connection.remoteObjectProxyWithErrorHandler({ _ in finish(false) }) as? EnvironmentXPC
            else { return finish(false) }
            if probe { return remote.ping(reply: finish) }
            guard let request = call.arguments as? [String: Any],
                  let mode = request["automatic"] as? Int,
                  let first = request["automaticFirst"] as? Bool else { return finish(false) }
            remote.apply(request["zone"] as? String, automatic: mode, automaticFirst: first,
                         deadline: deadline.uptimeNanoseconds, reply: finish)
        default:
            reply(FlutterMethodNotImplemented)
        }
    }
}
