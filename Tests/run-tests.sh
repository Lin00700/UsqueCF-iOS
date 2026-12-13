#!/bin/sh
# UsqueCF · 核心逻辑单元测试（Linux Swift 6.0.3）
#
# 只编译不依赖 SwiftUI / NetworkExtension / CryptoKit 的纯逻辑：
#   节点与链接解析、sing-box 配置生成、端点订阅解析、规则校验、加密 DNS、
#   WARP 配置导入与注册返回解析、诊断统计、日志脱敏、BLAKE2s / HMAC / WireGuard 握手报文。
#
# 用法：./Tests/run-tests.sh
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TOOLCHAIN="${SWIFT_TOOLCHAIN:-/workspace/toolchain/swift-6.0.3-RELEASE-ubuntu22.04}"
SYSROOT="${SWIFT_SYSROOT:-/workspace/toolchain/sysroot}"
BINUTILS="${SWIFT_BINUTILS:-/workspace/toolchain/binutils/usr/bin}"
CRT="${SWIFT_CRT:-/workspace/toolchain/crt}"
BUILD="${BUILD_DIR:-$ROOT/build-tests}"
export PATH="$BINUTILS:$PATH"
export LD_LIBRARY_PATH="$TOOLCHAIN/usr/lib/swift/linux:$BINUTILS/../lib/x86_64-linux-gnu:/workspace/.cache/swift/lib:${LD_LIBRARY_PATH:-}"
mkdir -p "$BUILD"

CORE="$ROOT/Shared"
SOURCES="$CORE/Model/ProxyNode.swift $CORE/Model/HostValidator.swift $CORE/Model/Warp.swift \
$CORE/Model/EndpointSubscription.swift $CORE/Model/RoutingRule.swift $CORE/Model/EncryptedDNS.swift \
$CORE/Model/Scene.swift $CORE/Model/Diagnostics.swift $CORE/Model/DiagReport.swift $CORE/Model/LogSanitizer.swift $CORE/Model/AppEnv.swift \
$CORE/Engine/SingBoxConfig.swift $CORE/Engine/ConfigBuilder.swift \
$CORE/Net/Blake2s.swift $CORE/Net/WireGuardHandshake.swift $CORE/Net/WarpRegistrar.swift \
$CORE/Net/EdgeOptimizer.swift \
$ROOT/Tests/main.swift"

FLAGS="-Xcc -fmodule-map-file=$TOOLCHAIN/usr/lib/swift/linux/x86_64/glibc.modulemap \
-Xcc -isystem -Xcc $SYSROOT/usr/include \
-Xcc -isystem -Xcc $SYSROOT/usr/include/x86_64-linux-gnu"

echo "== 类型检查 =="
# shellcheck disable=SC2086
"$TOOLCHAIN/usr/bin/swiftc" -typecheck $FLAGS $SOURCES

echo "== 编译 =="
cd "$BUILD"
rm -f ./*.o test-run
# shellcheck disable=SC2086
"$TOOLCHAIN/usr/bin/swiftc" -c -module-name UsqueCFCore $FLAGS $SOURCES

echo "== 链接 =="
"$TOOLCHAIN/usr/bin/clang" -B"$CRT" -pie -o test-run ./*.o \
  -L"$CRT" -L"$SYSROOT/usr/lib/x86_64-linux-gnu" \
  -L"$TOOLCHAIN/usr/lib/swift/linux" \
  -lswiftSwiftOnoneSupport -lswiftCore -lswift_Concurrency -lswift_StringProcessing \
  -lswift_RegexParser -lswiftGlibc -lBlocksRuntime -ldispatch -lswiftDispatch \
  -lFoundation -lFoundationNetworking -lFoundationEssentials -lFoundationInternationalization \
  -lm -lpthread -lutil -ldl \
  -rpath "$TOOLCHAIN/usr/lib/swift/linux"

echo "== 运行 =="
cd "$ROOT"
LD_LIBRARY_PATH="$TOOLCHAIN/usr/lib/swift/linux:$BINUTILS/../lib/x86_64-linux-gnu" ./build-tests/test-run
