#!/bin/sh
# 生成 6 份典型 sing-box 配置到指定目录（默认 build-configcheck/out）。
# 本地只用来看结构；CI 会把这些文件交给真正的 `sing-box check`。
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-$ROOT/build-configcheck/out}"
TOOLCHAIN="${SWIFT_TOOLCHAIN:-/workspace/toolchain/swift-6.0.3-RELEASE-ubuntu22.04}"
SYSROOT="${SWIFT_SYSROOT:-/workspace/toolchain/sysroot}"
BINUTILS="${SWIFT_BINUTILS:-/workspace/toolchain/binutils/usr/bin}"
CRT="${SWIFT_CRT:-/workspace/toolchain/crt}"
BUILD="$ROOT/build-configcheck"
export PATH="$BINUTILS:$PATH"
export LD_LIBRARY_PATH="$TOOLCHAIN/usr/lib/swift/linux:$BINUTILS/../lib/x86_64-linux-gnu:/workspace/.cache/swift/lib:${LD_LIBRARY_PATH:-}"
mkdir -p "$BUILD" "$OUT"

CORE="$ROOT/Shared"
SOURCES="$CORE/Model/ProxyNode.swift $CORE/Model/HostValidator.swift $CORE/Model/Warp.swift \
$CORE/Model/EndpointSubscription.swift $CORE/Model/RoutingRule.swift $CORE/Model/EncryptedDNS.swift \
$CORE/Model/Scene.swift $CORE/Model/Diagnostics.swift $CORE/Model/LogSanitizer.swift $CORE/Model/AppEnv.swift \
$CORE/Engine/SingBoxConfig.swift $CORE/Engine/ConfigBuilder.swift \
$CORE/Net/Blake2s.swift $CORE/Net/WireGuardHandshake.swift $CORE/Net/WarpRegistrar.swift \
$ROOT/Tests/ConfigCheck/main.swift"

FLAGS="-Xcc -fmodule-map-file=$TOOLCHAIN/usr/lib/swift/linux/x86_64/glibc.modulemap \
-Xcc -isystem -Xcc $SYSROOT/usr/include \
-Xcc -isystem -Xcc $SYSROOT/usr/include/x86_64-linux-gnu"

cd "$BUILD"
rm -f ./*.o config-check
# shellcheck disable=SC2086
"$TOOLCHAIN/usr/bin/swiftc" -c -module-name UsqueCFConfigCheck $FLAGS $SOURCES
"$TOOLCHAIN/usr/bin/clang" -B"$CRT" -pie -o config-check ./*.o \
  -L"$CRT" -L"$SYSROOT/usr/lib/x86_64-linux-gnu" \
  -L"$TOOLCHAIN/usr/lib/swift/linux" \
  -lswiftSwiftOnoneSupport -lswiftCore -lswift_Concurrency -lswift_StringProcessing \
  -lswift_RegexParser -lswiftGlibc -lBlocksRuntime -ldispatch -lswiftDispatch \
  -lFoundation -lFoundationNetworking -lFoundationEssentials -lFoundationInternationalization \
  -lm -lpthread -lutil -ldl \
  -rpath "$TOOLCHAIN/usr/lib/swift/linux"
cd "$ROOT"
LD_LIBRARY_PATH="$TOOLCHAIN/usr/lib/swift/linux:$BINUTILS/../lib/x86_64-linux-gnu" ./build-configcheck/config-check "$OUT"
