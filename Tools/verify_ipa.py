#!/usr/bin/env python3
"""校验 UsqueCF 的 .app / .ipa 是否满足全能签自签安装要求。

用法：
  python3 Tools/verify_ipa.py <UsqueCF.app 路径> [<ipa 路径>]

检查项：
  1. 主 App 与两个 appex 的 CFBundleShortVersionString / CFBundleVersion 非空且完全一致
  2. 隧道扩展的 NSExtensionPointIdentifier 是 packet-tunnel
  3. 扩展恰好两个（隧道 + 控件），主 App 内不含多余 appex
  4. 主二进制包含 arm64
  5. 图标资源 Assets.car 存在
  6. 权限：隧道扩展保留 packet-tunnel-provider，任何 target 都不得带 application-groups
  7. 如果给了 ipa，zip 完整性 OK
"""
import plistlib
import subprocess
import sys
import zipfile
from pathlib import Path

EXPECTED_APPEXES = {"UsqueCFTunnel.appex", "UsqueCFControl.appex"}


def fail(message):
    print("FAIL " + message)
    return 1


def read_plist(path):
    with open(path, "rb") as handle:
        return plistlib.load(handle)


def read_entitlements(bundle_path):
    """用 codesign 读出嵌入的 entitlements；非 macOS / 解析失败时返回 (None, 说明)。"""
    try:
        result = subprocess.run(
            ["codesign", "-d", "--entitlements", ":-", str(bundle_path)],
            capture_output=True, text=True)
    except FileNotFoundError:
        return None, "codesign 不可用（非 macOS），跳过权限检查"
    text = (result.stdout or "") + "\n" + (result.stderr or "")
    start = text.find("<?xml")
    if start < 0:
        start = text.find("<plist")
    if start < 0:
        return None, "codesign 没有输出 entitlements（可能未签名）"
    end = text.rfind(">")
    try:
        return plistlib.loads(text[start:end + 1].encode()), None
    except Exception as error:  # noqa: BLE001
        return None, f"entitlements 解析失败：{error}"


def check_entitlements(bundle_path, label, need_tunnel=False):
    """返回问题数；没有 App Group 是硬要求，packet-tunnel-provider 看 need_tunnel。"""
    entitlements, note = read_entitlements(bundle_path)
    if entitlements is None:
        print(f"  {label} 权限：跳过（{note}）")
        return 0
    groups = entitlements.get("com.apple.security.application-groups") or []
    extensions = entitlements.get("com.apple.developer.networking.networkextension") or []
    print(f"  {label} 权限：NetworkExtension {extensions} / App Group {groups or '无'}")
    problems = 0
    if groups:
        problems += fail(f"{label} 带了 application-groups {groups}：自签证书没有该 Group，扩展会被 iOS 拒绝启动")
    if need_tunnel and "packet-tunnel-provider" not in extensions:
        problems += fail(f"{label} 缺少 packet-tunnel-provider 权限")
    return problems


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    app = Path(sys.argv[1])
    ipa = Path(sys.argv[2]) if len(sys.argv) > 2 else None
    problems = 0

    if not app.is_dir():
        return fail(f"找不到 .app：{app}")

    info = read_plist(app / "Info.plist")
    short = info.get("CFBundleShortVersionString")
    build = info.get("CFBundleVersion")
    bundle_id = info.get("CFBundleIdentifier")
    print(f"主 App：{bundle_id} 版本 {short} ({build})")
    if not short or not build:
        problems += fail("主 App 版本号为空")

    appexes = sorted((app / "PlugIns").glob("*.appex")) if (app / "PlugIns").is_dir() else []
    print(f"扩展数量：{len(appexes)} → {[p.name for p in appexes]}")
    if len(appexes) != 2:
        problems += fail("扩展数量不是 2（应为隧道 + 控件）")
    names = {p.name for p in appexes}
    for expected in sorted(EXPECTED_APPEXES):
        if expected not in names:
            problems += fail(f"缺少 {expected}")
    problems += check_entitlements(app, "主 App")

    tunnel_found = False
    for appex in appexes:
        appex_info = read_plist(appex / "Info.plist")
        a_short = appex_info.get("CFBundleShortVersionString")
        a_build = appex_info.get("CFBundleVersion")
        extension = appex_info.get("NSExtension") or {}
        point = extension.get("NSExtensionPointIdentifier", "")
        print(f"  {appex.name}：{appex_info.get('CFBundleIdentifier')} 版本 {a_short} ({a_build}) 扩展点 {point}")
        if not a_short or not a_build:
            problems += fail(f"{appex.name} 版本号为空")
        if a_short != short or a_build != build:
            problems += fail(f"{appex.name} 版本与主 App 不一致")
        if point == "com.apple.networkextension.packet-tunnel":
            tunnel_found = True
            problems += check_entitlements(appex, appex.name, need_tunnel=True)
        else:
            problems += check_entitlements(appex, appex.name)
        if not appex_info.get("CFBundleIdentifier"):
            problems += fail(f"{appex.name} 缺少 Bundle ID")

    if not tunnel_found:
        problems += fail("没有找到 packet-tunnel 扩展：VPN 无法启动")
    if not (app / "Assets.car").is_file():
        problems += fail("缺少 Assets.car（图标与主题资源）")

    binary = app / (info.get("CFBundleExecutable") or "UsqueCF")
    if binary.is_file():
        try:
            archs = subprocess.run(["lipo", "-archs", str(binary)], capture_output=True, text=True).stdout.strip()
            print(f"主二进制架构：{archs}")
            if "arm64" not in archs:
                problems += fail("主二进制缺少 arm64")
        except Exception as error:  # lipo 不可用时只提示
            print(f"WARN 无法检查架构：{error}")
    else:
        problems += fail(f"找不到主二进制：{binary}")

    if ipa is not None:
        if not ipa.is_file():
            problems += fail(f"找不到 IPA：{ipa}")
        else:
            print(f"IPA 大小：{ipa.stat().st_size / 1024 / 1024:.2f} MB")
            with zipfile.ZipFile(ipa) as archive:
                if archive.testzip() is not None:
                    problems += fail("IPA zip 校验失败（可能下载截断）")
                names = archive.namelist()
                if not any(name.startswith("Payload/") for name in names):
                    problems += fail("IPA 缺少 Payload 目录")

    if problems:
        print(f"\n共 {problems} 项问题")
        return 1
    print("\n全部检查通过：三个 target 版本一致、隧道扩展正确、资源齐全")
    return 0


if __name__ == "__main__":
    sys.exit(main())
