import Foundation

/// BLAKE2s-256（RFC 7693），支持任意 1...32 字节摘要与 keyed 模式。
/// WireGuard 的 HMAC-BLAKE2s、mac1（keyed / 16 字节）都依赖这两个能力，
/// 而 CryptoKit 没有 BLAKE2s，所以这里自己实现。
enum Blake2s {
    static let blockSize = 64

    private static let iv: [UInt32] = [
        0x6A09E667, 0xBB67AE85, 0x3C6EF372, 0xA54FF53A,
        0x510E527F, 0x9B05688C, 0x1F83D9AB, 0x5BE0CD19
    ]

    private static let sigma: [[Int]] = [
        [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15],
        [14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3],
        [11, 8, 12, 0, 5, 2, 15, 13, 10, 14, 3, 6, 7, 1, 9, 4],
        [7, 9, 3, 1, 13, 12, 11, 14, 2, 6, 5, 10, 4, 0, 15, 8],
        [9, 0, 5, 7, 2, 4, 10, 15, 14, 1, 11, 12, 6, 8, 3, 13],
        [2, 12, 6, 10, 0, 11, 8, 3, 4, 13, 7, 5, 15, 14, 1, 9],
        [12, 5, 1, 15, 14, 13, 4, 10, 0, 7, 6, 3, 9, 2, 8, 11],
        [13, 11, 7, 14, 12, 1, 3, 9, 5, 0, 15, 4, 8, 6, 2, 10],
        [6, 15, 14, 9, 11, 3, 0, 8, 12, 2, 13, 7, 1, 4, 10, 5],
        [10, 2, 8, 4, 7, 6, 1, 5, 15, 11, 9, 14, 3, 12, 13, 0]
    ]

    static func hash(_ data: [UInt8], digestLength: Int = 32, key: [UInt8] = []) -> [UInt8] {
        let outLength = min(32, max(1, digestLength))
        let safeKey = key.count > 32 ? Array(key.prefix(32)) : key

        var h = iv
        h[0] ^= 0x01010000 ^ (UInt32(safeKey.count) << 8) ^ UInt32(outLength)

        var message: [UInt8] = []
        if !safeKey.isEmpty {
            var block = Array(safeKey)
            block.append(contentsOf: [UInt8](repeating: 0, count: blockSize - block.count))
            message.append(contentsOf: block)
        }
        message.append(contentsOf: data)

        var counter: UInt64 = 0
        var offset = 0
        while message.count - offset > blockSize {
            let block = Array(message[offset..<(offset + blockSize)])
            counter += UInt64(blockSize)
            compress(state: &h, block: block, counter: counter, last: false)
            offset += blockSize
        }
        var last = Array(message[offset...])
        let actual = last.count
        if last.count < blockSize {
            last.append(contentsOf: [UInt8](repeating: 0, count: blockSize - last.count))
        }
        counter += UInt64(actual)
        compress(state: &h, block: last, counter: counter, last: true)

        var out: [UInt8] = []
        out.reserveCapacity(outLength)
        for word in h {
            out.append(UInt8(word & 0xFF))
            out.append(UInt8((word >> 8) & 0xFF))
            out.append(UInt8((word >> 16) & 0xFF))
            out.append(UInt8((word >> 24) & 0xFF))
        }
        return Array(out.prefix(outLength))
    }

    private static func rotateRight(_ value: UInt32, _ count: UInt32) -> UInt32 {
        (value >> count) | (value << (32 - count))
    }

    private static func compress(state: inout [UInt32], block: [UInt8], counter: UInt64, last: Bool) {
        var m = [UInt32](repeating: 0, count: 16)
        for index in 0..<16 {
            let base = index * 4
            m[index] = UInt32(block[base])
                | (UInt32(block[base + 1]) << 8)
                | (UInt32(block[base + 2]) << 16)
                | (UInt32(block[base + 3]) << 24)
        }
        var v = [UInt32](repeating: 0, count: 16)
        for index in 0..<8 { v[index] = state[index] }
        for index in 0..<8 { v[index + 8] = iv[index] }
        v[12] ^= UInt32(counter & 0xFFFFFFFF)
        v[13] ^= UInt32(counter >> 32)
        if last { v[14] = ~v[14] }

        func g(_ a: Int, _ b: Int, _ c: Int, _ d: Int, _ x: UInt32, _ y: UInt32) {
            v[a] = v[a] &+ v[b] &+ x
            v[d] = rotateRight(v[d] ^ v[a], 16)
            v[c] = v[c] &+ v[d]
            v[b] = rotateRight(v[b] ^ v[c], 12)
            v[a] = v[a] &+ v[b] &+ y
            v[d] = rotateRight(v[d] ^ v[a], 8)
            v[c] = v[c] &+ v[d]
            v[b] = rotateRight(v[b] ^ v[c], 7)
        }

        for round in 0..<10 {
            let s = sigma[round]
            g(0, 4, 8, 12, m[s[0]], m[s[1]])
            g(1, 5, 9, 13, m[s[2]], m[s[3]])
            g(2, 6, 10, 14, m[s[4]], m[s[5]])
            g(3, 7, 11, 15, m[s[6]], m[s[7]])
            g(0, 5, 10, 15, m[s[8]], m[s[9]])
            g(1, 6, 11, 12, m[s[10]], m[s[11]])
            g(2, 7, 8, 13, m[s[12]], m[s[13]])
            g(3, 4, 9, 14, m[s[14]], m[s[15]])
        }

        for index in 0..<8 {
            state[index] ^= v[index] ^ v[index + 8]
        }
    }

    // MARK: - HMAC

    /// RFC 2104 结构的 HMAC-BLAKE2s（块长 64），WireGuard 的 KDF 与 mac1 都基于它。
    static func hmac(key: [UInt8], message: [UInt8], digestLength: Int = 32) -> [UInt8] {
        var normalizedKey = key
        if normalizedKey.count > blockSize {
            normalizedKey = hash(normalizedKey, digestLength: 32)
        }
        if normalizedKey.count < blockSize {
            normalizedKey.append(contentsOf: [UInt8](repeating: 0, count: blockSize - normalizedKey.count))
        }
        let ipad = normalizedKey.map { $0 ^ 0x36 }
        let opad = normalizedKey.map { $0 ^ 0x5C }
        let inner = hash(ipad + message, digestLength: 32)
        return hash(opad + inner, digestLength: digestLength)
    }

    /// 十六进制小工具（单元测试与日志用）
    static func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }
}
