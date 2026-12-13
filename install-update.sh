#!/bin/bash
set -euo pipefail
root=$(cd "$(dirname "$0")" && pwd)
source "$root/Signing/local.sh"
[[ $# -le 1 ]] || glide_stop_signing '用法为 ./install-update.sh [新版 Glide.app 的路径]'
candidate=${1:-"$root/build/Glide.app"}
dest=/Applications/Glide.app
[[ -d "$dest/Contents" && ! -L "$dest" && ! -L "$dest/Contents" && -O "$dest" && -w "$dest" ]] ||
    glide_stop_signing '仅支持当前用户已安装的 /Applications/Glide.app。'
[[ -d "$candidate/Contents" && ! -L "$candidate" && ! -L "$candidate/Contents" ]] ||
    glide_stop_signing '找不到签名完成的 Glide.app。'
stage=$(mktemp -d "${TMPDIR%/}/glide-update.XXXXXXXX")
next="$stage/Glide.app"
cleanup() { rm -r -- "$stage"; }
trap cleanup EXIT
/usr/bin/ditto "$candidate" "$next"
"$root/verify-signing.sh" "$next" "$dest"
version() { /usr/bin/plutil -extract CFBundleVersion raw -o - "$1/Contents/Info.plist"; }
before=$(version "$dest")
after=$(version "$next")
[[ $before =~ ^[0-9]+$ && $after =~ ^[0-9]+$ && $after -gt $before ]] ||
    glide_stop_signing "只接受更新的构建。已安装 ${before}，待安装 ${after}。"

# Keep the app directory itself so Dock bookmarks continue to resolve.
swap_contents() {
    /usr/bin/xcrun swift - "$next" "$dest" "$1" "$before" <<'SWIFT'
import AppKit
let args = CommandLine.arguments
if args[3] == "install" {
    guard NSRunningApplication.runningApplications(withBundleIdentifier: "local.mackit.workbench").isEmpty else {
        FileHandle.standardError.write(Data("请先保存工作，从菜单退出 Glide 后再更新。\n".utf8))
        exit(2)
    }
    guard Bundle(path: args[2])?.object(forInfoDictionaryKey: "CFBundleVersion") as? String == args[4] else {
        FileHandle.standardError.write(Data("安装版本已变化，已停止此次更新。\n".utf8))
        exit(3)
    }
}
guard renamex_np(args[1]+"/Contents", args[2]+"/Contents", UInt32(RENAME_SWAP)) == 0 else {
    perror("无法原子替换 Glide")
    exit(1)
}
SWIFT
}
swap_contents install
trap - EXIT
if ! "$root/verify-signing.sh" "$dest" || [[ $(version "$dest") != "$after" ]]; then
    if swap_contents rollback; then
        cleanup
        glide_stop_signing '更新后复核失败，已还原旧版。'
    fi
    glide_stop_signing "更新后复核失败。旧版保存在 ${next}。"
fi
cleanup
touch "$dest"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$dest" ||
    echo '更新成功，系统尚未刷新应用注册，请重新打开 Glide。' >&2
/usr/bin/pluginkit -a "$dest/Contents/PlugIns/FinderMenu.appex" ||
    echo '更新成功，Finder 菜单可能需要手动重新启用。' >&2
echo "已验证并更新 Glide（$before → ${after}）。"
