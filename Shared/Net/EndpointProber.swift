import Foundation

#if canImport(CryptoKit)
import CryptoKit
import Security

/// CryptoKit 实现的 WireGuard 密码学原语（X25519 + ChaCha20-Poly1305）。
struct CryptoKitWireGuard: WireGuardCrypto {
    func publicKey(fromPrivate privateKey: [UInt8]) -> [UInt8]? {
        guard privateKey.count == 32,
              let key = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: Data(privateKey)) else {
            return nil
        }
        return [UInt8](key.publicKey.rawRepresentation)
    }

    func sharedSecret(privateKey: [UInt8], publicKey: [UInt8]) -> [UInt8]? {
        guard privateKey.count == 32, publicKey.count == 32,
              let key = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: Data(privateKey)),
              let peer = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: Data(publicKey)),
              let secret = try? key.sharedSecretFromKeyAgreement(with: peer) else {
            return nil
        }
        return secret.withUnsafeBytes { Array($0) }
    }

    func seal(key: [UInt8], nonce: [UInt8], plaintext: [UInt8], aad: [UInt8]) -> [UInt8]? {
        guard key.count == 32, nonce.count == 12,
              let symmetric = try? ChaChaPoly.Key(data: Data(key)),
              let nonceValue = try? ChaChaPoly.Nonce(data: Data(nonce)),
              let sealed = try? ChaChaPoly.seal(Data(plaintext), using: symmetric,
                                                nonce: nonceValue, authenticating: Data(aad)) else {
            return nil
        }
        return [UInt8](sealed.ciphertext) + [UInt8](sealed.tag)
    }

    func randomBytes(_ count: Int) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: count)
        if SecRandomCopyBytes(kSecRandomDefault, count, &bytes) != errSecSuccess {
            for index in 0..<count { bytes[index] = UInt8.random(in: 0...255) }
        }
        return bytes
    }
}
#endif

#if canImport(Network)
import Network

/// 端点探测：WireGuard 端口发真实握手包，MASQUE / TLS 端口退回 TCP 建连，
/// 两种都如实标注，避免把「TCP 通」说成「握手通」。
enum EndpointProber {
    static let tcpPorts: Set<Int> = [443, 8443, 4443, 2053, 2083, 2087, 2096, 80, 8080]

    static func probe(endpoint: WarpEndpoint,
                      profile: WarpProfile?,
                      timeout: TimeInterval = 1.6) async -> EndpointProbeResult {
        let started = Date()
        // 1) 有可用私钥且端口像 WireGuard：真实握手
        if let profile, profile.isComplete, !tcpPorts.contains(endpoint.port) {
            if let ms = await handshake(host: endpoint.host, port: endpoint.port,
                                        privateKey: profile.privateKey,
                                        peerPublicKey: profile.peerPublicKey,
                                        timeout: timeout) {
                return EndpointProbeResult(endpointID: endpoint.id, host: endpoint.host, port: endpoint.port,
                                           milliseconds: ms, mode: .wireGuardHandshake, checkedAt: started,
                                           error: nil)
            }
            // 2) 握手没回音，但端口不是标准 WireGuard 端口时再试 TCP
            if !WireGuardHandshake.handshakePorts.contains(endpoint.port) {
                if let ms = await tcp(host: endpoint.host, port: endpoint.port, timeout: timeout) {
                    return EndpointProbeResult(endpointID: endpoint.id, host: endpoint.host, port: endpoint.port,
                                               milliseconds: ms, mode: .tcp, checkedAt: started, error: nil)
                }
            }
            return EndpointProbeResult(endpointID: endpoint.id, host: endpoint.host, port: endpoint.port,
                                       milliseconds: nil, mode: .wireGuardHandshake, checkedAt: started,
                                       error: "无回包")
        }

        // 3) MASQUE / TLS 端口：TCP 建连延迟
        if let ms = await tcp(host: endpoint.host, port: endpoint.port, timeout: timeout) {
            return EndpointProbeResult(endpointID: endpoint.id, host: endpoint.host, port: endpoint.port,
                                       milliseconds: ms, mode: .tcp, checkedAt: started, error: nil)
        }
        if profile?.isComplete == true {
            if let ms = await handshake(host: endpoint.host, port: endpoint.port,
                                        privateKey: profile?.privateKey ?? "",
                                        peerPublicKey: profile?.peerPublicKey ?? "",
                                        timeout: timeout) {
                return EndpointProbeResult(endpointID: endpoint.id, host: endpoint.host, port: endpoint.port,
                                           milliseconds: ms, mode: .wireGuardHandshake, checkedAt: started,
                                           error: nil)
            }
        }
        return EndpointProbeResult(endpointID: endpoint.id, host: endpoint.host, port: endpoint.port,
                                   milliseconds: nil, mode: .tcp, checkedAt: started, error: "超时")
    }

    /// 批量测速：最多 4 路并发，结果按端点 id 汇总。
    static func probeAll(_ endpoints: [WarpEndpoint],
                         profile: WarpProfile?,
                         timeout: TimeInterval = 1.6,
                         progress: (@Sendable (EndpointProbeResult) -> Void)? = nil) async -> [String: EndpointProbeResult] {
        guard !endpoints.isEmpty else { return [:] }
        var results: [String: EndpointProbeResult] = [:]
        let maxConcurrent = 4
        var index = 0
        await withTaskGroup(of: EndpointProbeResult.self) { group in
            for endpoint in endpoints.prefix(maxConcurrent) {
                group.addTask { await probe(endpoint: endpoint, profile: profile, timeout: timeout) }
                index += 1
            }
            while let result = await group.next() {
                results[result.endpointID] = result
                progress?(result)
                if index < endpoints.count {
                    let endpoint = endpoints[index]
                    index += 1
                    group.addTask { await probe(endpoint: endpoint, profile: profile, timeout: timeout) }
                }
            }
        }
        return results
    }

    /// 真实 WireGuard 握手：发 148 字节 initiation，收到匹配 sender index 的 92 字节 response 记为成功。
    static func handshake(host: String, port: Int,
                          privateKey: String, peerPublicKey: String,
                          timeout: TimeInterval = 1.6) async -> Int? {
        #if canImport(CryptoKit)
        guard let portValue = NWEndpoint.Port(rawValue: UInt16(truncatingIfNeeded: port)) else { return nil }
        guard let privateBytes = WireGuardHandshake.keyBytes(privateKey),
              let peerBytes = WireGuardHandshake.keyBytes(peerPublicKey) else { return nil }
        let sender = UInt32.random(in: 1...UInt32.max)
        guard let packet = WireGuardHandshake.buildInitiation(privateKey: privateBytes,
                                                              peerPublicKey: peerBytes,
                                                              senderIndex: sender,
                                                              crypto: CryptoKitWireGuard()) else { return nil }
        let hostText = HostValidator.canonicalHost(host)
        return await withCheckedContinuation { (continuation: CheckedContinuation<Int?, Never>) in
            let connection = NWConnection(host: NWEndpoint.Host(hostText), port: portValue, using: .udp)
            let queue = DispatchQueue(label: "usquecf.wg.probe")
            var finished = false
            var sentAt: DispatchTime?

            func finish(_ value: Int?) {
                if finished { return }
                finished = true
                connection.cancel()
                continuation.resume(returning: value)
            }

            func receiveLoop() {
                connection.receiveMessage { data, _, _, error in
                    if let data, !data.isEmpty,
                       WireGuardHandshake.receiverIndex(inResponse: [UInt8](data)) == sender,
                       let start = sentAt {
                        let elapsed = DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds
                        finish(max(1, Int(elapsed / 1_000_000)))
                        return
                    }
                    if error != nil { finish(nil); return }
                    if !finished { receiveLoop() }
                }
            }

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    sentAt = DispatchTime.now()
                    receiveLoop()
                    connection.send(content: Data(packet), completion: .contentProcessed { error in
                        if error != nil { finish(nil) }
                    })
                case .failed, .cancelled, .waiting:
                    finish(nil)
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { finish(nil) }
        }
        #else
        return nil
        #endif
    }

    /// TCP 建连延迟（毫秒）。
    static func tcp(host: String, port: Int, timeout: TimeInterval = 1.6) async -> Int? {
        guard let portValue = NWEndpoint.Port(rawValue: UInt16(truncatingIfNeeded: port)) else { return nil }
        let hostText = HostValidator.canonicalHost(host)
        return await withCheckedContinuation { (continuation: CheckedContinuation<Int?, Never>) in
            let connection = NWConnection(host: NWEndpoint.Host(hostText), port: portValue, using: .tcp)
            let queue = DispatchQueue(label: "usquecf.tcp.probe")
            let started = DispatchTime.now()
            var finished = false

            func finish(_ value: Int?) {
                if finished { return }
                finished = true
                connection.cancel()
                continuation.resume(returning: value)
            }

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    let elapsed = DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds
                    finish(max(1, Int(elapsed / 1_000_000)))
                case .failed, .cancelled, .waiting:
                    finish(nil)
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { finish(nil) }
        }
    }
}
#endif
