#!/usr/bin/env python3
"""生成前静态检查：project.yml / entitlements / Info.plist 的版本号与 Bundle ID。

用法：python3 Tools/check_versions.py
"""
import plistlib
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
problems = []


def load_plist(path):
    if not path.is_file():
        return {}
    with open(path, "rb") as handle:
        return plistlib.load(handle)


def main():
    project = (ROOT / "project.yml").read_text(encoding="utf-8")

    marketing = re.search(r'MARKETING_VERSION: "([^"]+)"', project)
    current = re.search(r'CURRENT_PROJECT_VERSION: "([^"]+)"', project)
    if not marketing or not marketing.group(1):
        problems.append("project.yml 缺少 MARKETING_VERSION")
    if not current or not current.group(1):
        problems.append("project.yml 缺少 CURRENT_PROJECT_VERSION")
    expected = (marketing.group(1) if marketing else "", current.group(1) if current else "")
    print(f"project.yml 版本：{expected[0]} ({expected[1]})")

    # XcodeGen 生成的 Info.plist 里版本号可能是 $(MARKETING_VERSION) 这类变量，
    # 会在构建时被 Xcode 替换成上面的值，所以检查时先做变量展开。
    tokens = {
        "$(MARKETING_VERSION)": expected[0],
        "$(CURRENT_PROJECT_VERSION)": expected[1],
    }

    for name in ["UsqueCF-Info.plist", "UsqueCFTunnel-Info.plist", "UsqueCFControl-Info.plist"]:
        info = load_plist(ROOT / name)
        if not info:
            # 这三个文件由 `xcodegen generate` 生成，未生成时只跳过（构建产物另行校验）。
            print(f"{name}: 尚未生成，跳过")
            continue
        short = tokens.get(info.get("CFBundleShortVersionString"), info.get("CFBundleShortVersionString"))
        build = tokens.get(info.get("CFBundleVersion"), info.get("CFBundleVersion"))
        print(f"{name}: {short} ({build})")
        if not short or not build:
            problems.append(f"{name} 版本号为空")
        elif (short, build) != expected:
            problems.append(f"{name} 版本与 project.yml 不一致")

    for name in ["UsqueCF.entitlements", "UsqueCFTunnel.entitlements", "UsqueCFControl.entitlements"]:
        path = ROOT / name
        if not path.is_file():
            problems.append(f"缺少 {name}")
            continue
        data = load_plist(path)
        groups = data.get("com.apple.security.application-groups") or []
        extensions = data.get("com.apple.developer.networking.networkextension") or []
        print(f"{name}: NetworkExtension {extensions} / App Group {groups or '无（正确）'}")
        # 全能签自签证书没有自定义 App Group，带上这个权限 iOS 会拒绝启动扩展，
        # 所以这里反而是「出现就该报错」。
        if groups:
            problems.append(f"{name} 不应再包含 App Group（自签证书没有该权限，扩展会起不来）")
        if name == "UsqueCFTunnel.entitlements" and "packet-tunnel-provider" not in extensions:
            problems.append("隧道扩展 entitlements 缺少 packet-tunnel-provider")

    if "application-groups" in project:
        problems.append("project.yml 仍声明 application-groups（会覆盖 entitlements 重新写回 App Group）")

    for token in ["com.lin.usquecf", "com.lin.usquecf.tunnel", "com.lin.usquecf.control"]:
        if token not in project:
            problems.append(f"project.yml 缺少 Bundle ID {token}")

    if problems:
        print("\n".join("FAIL " + item for item in problems))
        return 1
    print("版本与 Bundle ID 检查通过")
    return 0


if __name__ == "__main__":
    sys.exit(main())
