import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Linux-only stand-in for the app's ServerConfig (which keeps the token in the iOS
/// Keychain). Logic tests never talk to the server, so this is always unconfigured.
enum ServerConfig {
    static var url: URL? { nil }
    static var token: String? { nil }
    static var isConfigured: Bool { false }
    static func request(_ path: String, method: String = "GET") -> URLRequest? { nil }
}
