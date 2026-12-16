import Cocoa
import FlutterMacOS
import Security

/// Stores an Ollama Cloud API key in the Keychain for the active Dashboard app.
/// The service includes both bundle and signing identity. Personal native QA uses
/// its disposable Keychain only after the QA marker has been established.
public final class DashboardOllamaKeychain {
  private let channel: FlutterMethodChannel
  private let queue = DispatchQueue(label: "io.github.5pecia1.mydashboard.ollama-keychain")
  private static let publicId = "io.github.5pecia1.mydashboard"
  private static let personalId = "io.github.5pecia1.mydashboard.personal"
  private static let account = "ollama-cloud-api-key"
  private static let keyLimit = 16384

  public init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(
      name: "io.github.5pecia1.mydashboard/ollama-api-key", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard let bundle = Bundle.main.bundleIdentifier, Self.permits(bundle),
      let service = Self.keychainService(bundle)
    else { result(FlutterError(code: "unavailable", message: nil, details: nil)); return }
    if call.method == "openSettings" {
      guard !bundle.hasSuffix(".qa"), let url = URL(string: "https://ollama.com/settings"),
        NSWorkspace.shared.open(url)
      else { result(FlutterError(code: "browser", message: nil, details: nil)); return }
      result(nil)
      return
    }
    let attributes: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: Self.account,
    ]
    queue.async {
      var query = attributes
      var qaKeychain: SecKeychain?
      if bundle.hasSuffix(".qa") {
        guard let keychain = Self.qaKeychain() else { Self.reply(result, errSecNotAvailable, value: nil); return }
        qaKeychain = keychain
        query[kSecMatchSearchList as String] = [keychain]
      }
      let status: OSStatus
      var reply: Any?
      switch call.method {
      case "read":
        var search = query
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        let readStatus = SecItemCopyMatching(search as CFDictionary, &found)
        if readStatus == errSecItemNotFound { status = errSecSuccess }
        else if readStatus == errSecSuccess, let data = found as? Data, data.count <= Self.keyLimit,
          let key = String(data: data, encoding: .utf8) { status = errSecSuccess; reply = key }
        else { status = readStatus == errSecSuccess ? errSecDecode : readStatus }
      case "write":
        guard let arguments = call.arguments as? [String: Any], let value = arguments["value"] as? String,
          let data = value.data(using: .utf8), !data.isEmpty, data.count <= Self.keyLimit
        else { Self.reply(result, errSecParam, value: nil); return }
        let updateStatus = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if updateStatus == errSecItemNotFound {
          var item = attributes
          if let qaKeychain { item[kSecUseKeychain as String] = qaKeychain }
          item[kSecValueData as String] = data
          item[kSecAttrLabel as String] = bundle == Self.publicId ? "Agent Dashboard Ollama Cloud" : "My Dashboard Ollama Cloud"
          status = SecItemAdd(item as CFDictionary, nil)
        } else { status = updateStatus }
      case "remove":
        let deleteStatus = SecItemDelete(query as CFDictionary)
        status = deleteStatus == errSecItemNotFound ? errSecSuccess : deleteStatus
      default:
        DispatchQueue.main.async { result(FlutterMethodNotImplemented) }
        return
      }
      Self.reply(result, status, value: reply)
    }
  }

  private static func permits(_ bundle: String) -> Bool {
    bundle == publicId || bundle == personalId || bundle == personalId + ".qa"
  }

  private static func qaKeychain() -> SecKeychain? {
    guard let home = ProcessInfo.processInfo.environment["HOME"],
      FileManager.default.fileExists(atPath: home + "/.my-dashboard-qa-home")
    else { return nil }
    var keychain: SecKeychain?
    return SecKeychainOpen(home + "/Library/Keychains/dashboard-qa.keychain-db", &keychain) == errSecSuccess
      ? keychain : nil
  }

  private static func reply(_ result: @escaping FlutterResult, _ status: OSStatus, value: Any?) {
    DispatchQueue.main.async {
      status == errSecSuccess ? result(value) : result(FlutterError(code: "keychain", message: nil, details: nil))
    }
  }

  private static func keychainService(_ bundle: String) -> String? {
    if bundle.hasSuffix(".qa") { return bundle + ".ollama.v1" }
    var code: SecCode?
    var staticCode: SecStaticCode?
    var signing: CFDictionary?
    guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
      SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
      SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &signing) == errSecSuccess,
      let info = signing as? [String: Any]
    else { return nil }
    let team = info[kSecCodeInfoTeamIdentifier as String] as? String ?? "local-development"
    return bundle + "." + team + ".ollama.v1"
  }
}
