import Foundation

/// 构建 WireGuard 握手所需的密码学能力。抽成协议，便于在没有 CryptoKit 的
/// Linux 环境里用确定性替身跑结构测试。
protocol WireGuardCrypto {
    func publicKey(fromPrivate privateKey: [UInt8]) -> [UInt8]?
    func sharedSecret(privateKey: [UInt8], publicKey: [UInt8]) -> [UInt8]?
    /// ChaCha20-Poly1305；返回 ciphertext || tag（不含 nonce）
    func seal(key: [UInt8], nonce: [UInt8], plaintext: [UInt8], aad: [UInt8]) -> [UInt8]?
    func randomBytes(_ count: Int) -> [UInt8]
}

/// WireGuard 的 Noise_IK 握手：真实发出 148 字节 initiation，等待 92 字节 response。
/// 只有用账号自己的私钥发出时，Cloudflare / WireGuard 服务端才会回包，
/// 因此这个延迟就是「真实握手延迟」，而不是 TCP 猜测。
enum WireGuardHandshake {
    static let construction = "Noise_IKpsk2_25519_ChaChaPoly_BLAKE2s"
    static let identifier = "WireGuard v1 zx2c4 Jason@zx2c4.com"
    static let labelMAC1 = "mac1----"
    static let initiationSize = 148
    static let initiationType: UInt8 = 1
    static let responseType: UInt8 = 2
    static let responseSize = 92
    static let mac1Offset = 116

    /// WireGuard 常用端口：这些端口上做真实握手探测。
    static let handshakePorts: Set<Int> = [2408, 500, 4500, 1701, 51820, 928, 5000]

    /// Cloudflare 的 MASQUE / TLS 端口：这些端口上不做 WireGuard 握手，改用 TCP 建连。
    static let tlsPorts: Set<Int> = [443, 8443, 4443, 2053, 2083, 2087, 2096, 80, 8080]

    static func shouldHandshake(port: Int) -> Bool {
        if tlsPorts.contains(port) { return false }
        return true
    }

    static func tai64n(_ date: Date = Date()) -> [UInt8] {
        let seconds = UInt64(max(0, date.timeIntervalSince1970))
        let value = seconds &+ 0x400000000000000A
        let nanos = UInt32((date.timeIntervalSince1970 - Double(seconds)) * 1_000_000_000)
        var out: [UInt8] = []
        for shift in [56, 48, 40, 32, 24, 16, 8, 0] {
            out.append(UInt8((value >> UInt64(shift)) & 0xFF))
        }
        for shift in [24, 16, 8, 0] {
            out.append(UInt8((UInt32(nanos) >> UInt32(shift)) & 0xFF))
        }
        return out
    }

    private static func kdf1(chainKey: [UInt8], input: [UInt8]) -> (chain: [UInt8], output: [UInt8]) {
        let prk = Blake2s.hmac(key: chainKey, message: input)
        let t1 = Blake2s.hmac(key: prk, message: [0x01])
        return (t1, t1)
    }

    private static func kdf2(chainKey: [UInt8], input: [UInt8]) -> (chain: [UInt8], key: [UInt8]) {
        let prk = Blake2s.hmac(key: chainKey, message: input)
        let t1 = Blake2s.hmac(key: prk, message: [0x01])
        let t2 = Blake2s.hmac(key: prk, message: t1 + [0x02])
        return (t1, t2)
    }

    static func mac1Key(peerPublicKey: [UInt8]) -> [UInt8] {
        Blake2s.hash(Array(labelMAC1.utf8) + peerPublicKey, digestLength: 32)
    }

    /// 生成握手 initiation。`senderIndex` 随机产生，调用方拿它来校验回包。
    static func buildInitiation(privateKey: [UInt8],
                                peerPublicKey: [UInt8],
                                senderIndex: UInt32,
                                timestamp: [UInt8]? = nil,
                                crypto: WireGuardCrypto) -> [UInt8]? {
        guard privateKey.count == 32, peerPublicKey.count == 32 else { return nil }
        guard let staticPublic = crypto.publicKey(fromPrivate: privateKey) else { return nil }
        let ephemeralPrivate = crypto.randomBytes(32)
        guard ephemeralPrivate.count == 32,
              let ephemeralPublic = crypto.publicKey(fromPrivate: ephemeralPrivate) else { return nil }
        guard let ephemeralSecret = crypto.sharedSecret(privateKey: ephemeralPrivate, publicKey: peerPublicKey) else { return nil }
        guard let staticSecret = crypto.sharedSecret(privateKey: privateKey, publicKey: peerPublicKey) else { return nil }

        let initialChain = Blake2s.hash(Array(construction.utf8), digestLength: 32)
        var hash = Blake2s.hash(initialChain + Array(identifier.utf8), digestLength: 32)
        hash = Blake2s.hash(hash + peerPublicKey, digestLength: 32)

        var chain = initialChain

        // C = KDF1(C, Epub); H = HASH(H || Epub)
        let step1 = kdf1(chainKey: chain, input: ephemeralPublic)
        chain = step1.chain
        hash = Blake2s.hash(hash + ephemeralPublic, digestLength: 32)

        // (C, k) = KDF2(C, DH(Epriv, Spub_r)); encrypted_static
        let step2 = kdf2(chainKey: chain, input: ephemeralSecret)
        chain = step2.chain
        let nonce = [UInt8](repeating: 0, count: 12)
        guard let encryptedStatic = crypto.seal(key: step2.key, nonce: nonce,
                                               plaintext: staticPublic, aad: hash),
              encryptedStatic.count == 48 else { return nil }
        hash = Blake2s.hash(hash + encryptedStatic, digestLength: 32)

        // (C, k) = KDF2(C, DH(Spriv, Spub_r)); encrypted_timestamp
        let step3 = kdf2(chainKey: chain, input: staticSecret)
        let stamp = timestamp ?? tai64n()
        guard stamp.count == 12,
              let encryptedTimestamp = crypto.seal(key: step3.key, nonce: nonce,
                                                  plaintext: stamp, aad: hash),
              encryptedTimestamp.count == 28 else { return nil }
        hash = Blake2s.hash(hash + encryptedTimestamp, digestLength: 32)

        var message: [UInt8] = []
        message.reserveCapacity(initiationSize)
        message.append(initiationType)
        message.append(contentsOf: [0, 0, 0])
        message.append(UInt8(senderIndex & 0xFF))
        message.append(UInt8((senderIndex >> 8) & 0xFF))
        message.append(UInt8((senderIndex >> 16) & 0xFF))
        message.append(UInt8((senderIndex >> 24) & 0xFF))
        message.append(contentsOf: ephemeralPublic)
        message.append(contentsOf: encryptedStatic)
        message.append(contentsOf: encryptedTimestamp)

        // mac1 = MAC(key, msg) = keyed BLAKE2s，16 字节输出（不是 HMAC）
        let mac = Blake2s.hash(Array(message.prefix(mac1Offset)),
                               digestLength: 16,
                               key: mac1Key(peerPublicKey: peerPublicKey))
        message.append(contentsOf: mac)
        // mac2 留空（未收到 cookie 时按规范填 0）
        message.append(contentsOf: [UInt8](repeating: 0, count: 16))
        return message.count == initiationSize ? message : nil
    }

    /// 从回包中取 receiver index，用来确认这是对我们这次握手的响应。
    ///
    /// 回包（type 2）布局：type(1) + reserved(3) + sender(4) + **receiver(4)** + ephemeral(32)
    /// + empty(16) + mac1(16) + mac2(16) = 92 字节，receiver 在偏移 8。
    /// （initiation 里 sender 在偏移 4，两者位置不同，弄错会把所有真实回包误判成超时。）
    static func receiverIndex(inResponse data: [UInt8]) -> UInt32? {
        guard data.count >= responseSize, data[0] == responseType else { return nil }
        guard data.count >= 12 else { return nil }
        return UInt32(data[8]) | (UInt32(data[9]) << 8) | (UInt32(data[10]) << 16) | (UInt32(data[11]) << 24)
    }

    /// base64 私钥 / 公钥 → 32 字节
    static func keyBytes(_ base64: String) -> [UInt8]? {
        let trimmed = base64.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = Data(base64Encoded: trimmed), data.count == 32 else { return nil }
        return [UInt8](data)
    }
}
