import Foundation
import Security

@objc(FlClashEnvironmentXPC) protocol EnvironmentXPC {
    func ping(reply: @escaping (Bool) -> Void)
    func apply(_ zone: String?, automatic: Int, automaticFirst: Bool,
               deadline: UInt64, reply: @escaping (Bool) -> Void)
}

enum AutomaticTimezone: Int {
    case unchanged, remove, off, on
}

enum EnvironmentIdentity {
    static let app = "com.follow.clash"
    static let daemon = "com.follow.clash.environment"

    static func verifyHelper(_ requirement: String) -> Bool {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/FlClashEnvironment")
        var code: SecStaticCode?
        var peer: SecRequirement?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(requirement as CFString, [], &peer) == errSecSuccess, let peer
        else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures), peer) == errSecSuccess
    }

    static func peerRequirement(own: String, peer: String) -> String? {
        var code: SecCode?
        var executable: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &executable) == errSecSuccess, let executable,
              SecCodeCopySigningInformation(executable, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let signing = info as? [String: Any],
              let team = signing[kSecCodeInfoTeamIdentifier as String] as? String,
              team.range(of: #"\A[A-Z0-9]{10}\z"#, options: .regularExpression) != nil,
              let flags = signing[kSecCodeInfoFlags as String] as? UInt32,
              SecCodeSignatureFlags(rawValue: flags).contains(.runtime) else { return nil }

        func requirement(_ id: String) -> String {
            """
            identifier "\(id)" and anchor apple generic and certificate leaf[subject.OU] = "\(team)"
            and certificate 1[field.1.2.840.113635.100.6.2.6] exists
            and certificate leaf[field.1.2.840.113635.100.6.1.13] exists
            and !(entitlement ["com.apple.security.get-task-allow"] exists)
            and !(entitlement ["com.apple.security.cs.disable-library-validation"] exists)
            """
        }
        var current: SecRequirement?
        guard SecRequirementCreateWithString(requirement(own) as CFString, [], &current) == errSecSuccess,
              let current, SecCodeCheckValidity(code, [], current) == errSecSuccess else { return nil }
        return requirement(peer)
    }
}
