#!/usr/bin/env python3
"""WireGuard 握手参考实现（仅用于给 Swift 单测生成黄金向量）。

固定静态密钥、临时密钥、对端公钥与时间戳，按 Noise_IKpsk2 流程算出发给对端的
148 字节 initiation；Swift 侧的 Blake2s / HKDF / 报文布局必须逐字节一致。
"""
import hashlib
from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey, X25519PublicKey
from cryptography.hazmat.primitives.ciphers.aead import ChaCha20Poly1305

CONSTRUCTION = b"Noise_IKpsk2_25519_ChaChaPoly_BLAKE2s"
IDENTIFIER = b"WireGuard v1 zx2c4 Jason@zx2c4.com"
LABEL_MAC1 = b"mac1----"


def h(data: bytes) -> bytes:
    return hashlib.blake2s(data, digest_size=32).digest()


def mac(key: bytes, data: bytes, size: int = 16) -> bytes:
    return hashlib.blake2s(data, digest_size=size, key=key).digest()


def hmac_blake2s(key: bytes, data: bytes) -> bytes:
    """RFC 2104 HMAC with BLAKE2s-256 (block 64)."""
    block = 64
    if len(key) > block:
        key = h(key)
    key = key.ljust(block, b"\x00")
    ipad = bytes(b ^ 0x36 for b in key)
    opad = bytes(b ^ 0x5C for b in key)
    return h(opad + h(ipad + data))


def kdf1(chain: bytes, data: bytes):
    prk = hmac_blake2s(chain, data)
    t1 = hmac_blake2s(prk, b"\x01")
    return t1, t1


def kdf2(chain: bytes, data: bytes):
    prk = hmac_blake2s(chain, data)
    t1 = hmac_blake2s(prk, b"\x01")
    t2 = hmac_blake2s(prk, t1 + b"\x02")
    return t1, t2


def x25519_public(private: bytes) -> bytes:
    return X25519PrivateKey.from_private_bytes(private).public_key().public_bytes_raw()


def x25519_shared(private: bytes, public: bytes) -> bytes:
    return X25519PrivateKey.from_private_bytes(private).exchange(X25519PublicKey.from_public_bytes(public))


def seal(key: bytes, plaintext: bytes, aad: bytes) -> bytes:
    nonce = b"\x00" * 12
    return ChaCha20Poly1305(key).encrypt(nonce, plaintext, aad)


def main():
    static_private = bytes(range(0x20))          # 0x00..0x1f
    ephemeral_private = bytes(range(0x40, 0x60))  # 0x40..0x5f
    peer_private = bytes(range(0x60, 0x80))       # 0x60..0x7f

    static_public = x25519_public(static_private)
    ephemeral_public = x25519_public(ephemeral_private)
    peer_public = x25519_public(peer_private)

    sender_index = 0x0A0B0C0D
    timestamp = bytes.fromhex("400000000000000a00000002")  # 12 字节 TAI64N

    chain = h(CONSTRUCTION)
    hash_ = h(chain + IDENTIFIER)
    hash_ = h(hash_ + peer_public)

    chain, _ = kdf1(chain, ephemeral_public)
    hash_ = h(hash_ + ephemeral_public)

    ss1 = x25519_shared(ephemeral_private, peer_public)
    chain, key = kdf2(chain, ss1)
    enc_static = seal(key, static_public, hash_)
    hash_ = h(hash_ + enc_static)

    ss2 = x25519_shared(static_private, peer_public)
    chain, key2 = kdf2(chain, ss2)
    enc_timestamp = seal(key2, timestamp, hash_)
    hash_ = h(hash_ + enc_timestamp)

    header = bytes([1, 0, 0, 0]) + sender_index.to_bytes(4, "little")
    body_before_mac = header + ephemeral_public + enc_static + enc_timestamp
    assert len(body_before_mac) == 116

    mac1_key = h(LABEL_MAC1 + peer_public)
    mac1 = mac(mac1_key, body_before_mac, 16)
    message = body_before_mac + mac1 + b"\x00" * 16
    assert len(message) == 148

    def dump(name, value):
        print(f"{name} = {value.hex() if isinstance(value, bytes) else value}")

    dump("STATIC_PRIVATE", static_private)
    dump("EPHEMERAL_PRIVATE", ephemeral_private)
    dump("PEER_PUBLIC", peer_public)
    dump("STATIC_PUBLIC", static_public)
    dump("EPHEMERAL_PUBLIC", ephemeral_public)
    dump("SS1", ss1)
    dump("SS2", ss2)
    dump("ENC_STATIC", enc_static)
    dump("ENC_TIMESTAMP", enc_timestamp)
    dump("MAC1_KEY", mac1_key)
    dump("MAC1", mac1)
    dump("MESSAGE", message)
    print("SENDER_INDEX =", hex(sender_index))
    print("TIMESTAMP =", timestamp.hex())


if __name__ == "__main__":
    main()
