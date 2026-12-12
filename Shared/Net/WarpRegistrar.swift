import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

#if canImport(CryptoKit)
import CryptoKit
#endif

/// Cloudflare 公共注册接口返回的账号信息（纯解析，可离线单测）。
struct WarpRegistration: Equatable {
    var privateKey: String
    var peerPublicKey: String
    var localV4: String
    var localV6: String
    var reserved: [Int]
    var clientID: String
    var accountID: String
    var token: String
    var endpointHost: String
    var endpointPort: Int
    var warpPlus: Bool
    var license: String
}

enum WarpRegistrationParser {
    /// 把 `/reg` 的 JSON 解析成 WarpProfile 所需的字段。`privateKey` 是本地生成的私钥（接口不回传）。
    static func parse(json: Data, privateKey: String) -> WarpRegistration? {
        guard let root = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any] else { return nil }
        guard let config = root["config"] as? [String: Any] else { return nil }
        let peers = config["peers"] as? [[String: Any]] ?? []
        guard let peer = peers.first,
              let peerKey = peer["public_key"] as? String, !peerKey.isEmpty else { return nil }

        var localV4 = "172.16.0.2/32"
        var localV6 = ""
        if let iface = config["interface"] as? [String: Any],
           let addresses = iface["addresses"] as? [String: Any] {
            if let v4 = addresses["v4"] as? String, !v4.isEmpty {
                localV4 = v4.contains("/") ? v4 : v4 + "/32"
            }
            if let v6 = addresses["v6"] as? String, !v6.isEmpty {
                localV6 = v6.contains("/") ? v6 : v6 + "/128"
            }
        }

        let clientID = config["client_id"] as? String ?? ""
        var reserved: [Int] = []
        if let data = Data(base64Encoded: clientID), data.count >= 3 {
            reserved = [Int(data[data.startIndex]), Int(data[data.startIndex + 1]), Int(data[data.startIndex + 2])]
        }

        var host = "engage.cloudflareclient.com"
        var port = 2408
        if let endpoint = peer["endpoint"] as? [String: Any] {
            if let hostText = endpoint["host"] as? String, !hostText.isEmpty {
                if let parsed = EndpointSubscriptionParser.parseAddress(hostText, defaultPort: 2408) {
                    host = parsed.host
                    port = parsed.port
                }
            } else if let v4 = endpoint["v4"] as? String {
                if let parsed = EndpointSubscriptionParser.parseAddress(v4, defaultPort: 2408) {
                    host = parsed.host
                    if parsed.port > 0 { port = parsed.port }
                }
            }
        }

        let account = root["account"] as? [String: Any] ?? [:]
        return WarpRegistration(privateKey: privateKey,
                                peerPublicKey: peerKey,
                                localV4: localV4,
                                localV6: localV6,
                                reserved: reserved,
                                clientID: clientID,
                                accountID: account["id"] as? String ?? "",
                                token: root["token"] as? String ?? "",
                                endpointHost: host,
                                endpointPort: port,
                                warpPlus: (account["warp_plus"] as? Bool) ?? false,
                                license: account["license"] as? String ?? "")
    }
}

enum WarpRegistrarError: LocalizedError {
    case keyGenerationFailed
    case badResponse(Int)
    case invalidResponse
    case network(String)

    var errorDescription: String? {
        switch self {
        case .keyGenerationFailed: return "生成 X25519 密钥失败"
        case .badResponse(let code): return "Cloudflare 注册接口返回 HTTP \(code)"
        case .invalidResponse: return "注册接口返回内容无法解析"
        case .network(let message): return "注册失败：\(message)"
        }
    }
}

/// 一键向 Cloudflare 公共注册接口申请一个免费 WARP 账号（与 wgcf 同样的流程）。
/// 接口由 Cloudflare 提供、随时可能调整，失败时仍可手动导入 wgcf 的 `.conf`。
enum WarpRegistrar {
    static let registerURL = URL(string: "https://api.cloudflareclient.com/v0a2158/reg")!

    static func register(name: String = "WARP 免费账号",
                         locale: String = "zh_CN") async throws -> WarpProfile {
        let keyPair: (privateKey: String, publicKey: String)
        #if canImport(CryptoKit)
        let generated = Curve25519.KeyAgreement.PrivateKey()
        keyPair = (generated.rawRepresentation.base64EncodedString(),
                   generated.publicKey.rawRepresentation.base64EncodedString())
        #else
        throw WarpRegistrarError.keyGenerationFailed
        #endif
        let privateB64 = keyPair.privateKey
        let publicB64 = keyPair.publicKey

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        let body: [String: Any] = [
            "key": publicB64,
            "install_id": "",
            "fcm_token": "",
            "tos": iso.string(from: Date()),
            "model": "PC",
            "type": "Android",
            "locale": locale
        ]
        var request = URLRequest(url: registerURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 25
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("okhttp/3.12.1", forHTTPHeaderField: "User-Agent")
        request.setValue("a-6.10-2158", forHTTPHeaderField: "CF-Client-Version")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw WarpRegistrarError.network(error.localizedDescription)
        }
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw WarpRegistrarError.badResponse(http.statusCode)
        }
        guard let registration = WarpRegistrationParser.parse(json: data, privateKey: privateB64) else {
            throw WarpRegistrarError.invalidResponse
        }
        // 公共注册接口不绑定 WARP+ license，等级一律按 Free 处理；
        // 用户导入 WARP+ / Zero Trust 的 .conf 时自行选等级。
        return WarpProfile(name: name,
                           tier: .free,
                           privateKey: registration.privateKey,
                           peerPublicKey: registration.peerPublicKey,
                           localV4: registration.localV4,
                           localV6: registration.localV6,
                           reserved: registration.reserved,
                           mtu: 1280,
                           endpointHost: registration.endpointHost,
                           endpointPort: registration.endpointPort,
                           dns: "1.1.1.1")
    }
}
