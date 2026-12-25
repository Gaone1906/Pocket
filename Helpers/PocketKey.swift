import Foundation
import Security

let service = CommandLine.arguments.dropFirst().first ?? "com.pranav.pocket"
let rule = "identifier \"\(service)\" and certificate leaf = H\"__LEAF__\""

func fail(_ code: Int32, _ cause: String) -> Never {
    FileHandle.standardError.write(Data((cause + "\n").utf8))
    exit(code)
}

var caller: SecCode?
var requirement: SecRequirement?
let who = [kSecGuestAttributePid: getppid()] as CFDictionary
guard SecCodeCopyGuestWithAttributes(nil, who, [], &caller) == errSecSuccess, let caller,
      SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess, let requirement,
      SecCodeCheckValidity(caller, [], requirement) == errSecSuccess else { fail(2, "caller refused") }

let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrAccount: "com.apple.WebKit.WebCrypto.master+\(service)",
                              kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]
var found: CFTypeRef?
let status = SecItemCopyMatching(query as CFDictionary, &found)
guard status == errSecSuccess, let data = found as? Data else { fail(status == errSecItemNotFound ? 3 : 4, "keychain status \(status)") }
FileHandle.standardOutput.write(data)
