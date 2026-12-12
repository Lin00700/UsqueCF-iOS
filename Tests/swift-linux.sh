#!/bin/sh
# Linux Swift 6.0.3 类型检查 / 编译辅助脚本（工作区自带工具链）
set -e
TOOLCHAIN=/workspace/toolchain/swift-6.0.3-RELEASE-ubuntu22.04
SYSROOT=/workspace/toolchain/sysroot
BINUTILS=/workspace/toolchain/binutils/usr/bin
CRT=/workspace/toolchain/crt
export PATH="$BINUTILS:$PATH"
export LD_LIBRARY_PATH="$TOOLCHAIN/usr/lib/swift/linux:$BINUTILS/../lib/x86_64-linux-gnu:/workspace/.cache/swift/lib:/workspace/toolchain/libs/usr/lib/x86_64-linux-gnu:${LD_LIBRARY_PATH:-}"
FLAGS="-Xcc -fmodule-map-file=$TOOLCHAIN/usr/lib/swift/linux/x86_64/glibc.modulemap -Xcc -isystem -Xcc $SYSROOT/usr/include -Xcc -isystem -Xcc $SYSROOT/usr/include/x86_64-linux-gnu"
exec "$TOOLCHAIN/usr/bin/swiftc" "$@" $FLAGS
