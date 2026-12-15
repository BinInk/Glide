# Explicit public preview only. No keychain access and no local developer identity.
glide_verify_preview() {
    local app="$1" component
    /usr/bin/codesign --verify --deep --strict "$app"
    for component in "$app/Contents/Helpers/mackit" "$app/Contents/PlugIns/FinderMenu.appex" "$app"; do
        /usr/bin/codesign --verify --strict "$component"
        /usr/bin/codesign -dvv "$component" 2>&1 | grep -Fx 'Signature=adhoc' >/dev/null ||
            { echo '公开预览包中出现非临时签名，停止打包。' >&2; return 1; }
    done
    printf 'PASS  公开预览版临时签名与三个组件完整性\n'
}

glide_sign_preview() {
    local app="$1"
    local args=(--force --options runtime --timestamp=none --sign -)
    /usr/bin/codesign "${args[@]}" --identifier local.mackit.workbench.cli "$app/Contents/Helpers/mackit"
    /usr/bin/codesign "${args[@]}" --entitlements Bundle/Finder.entitlements "$app/Contents/PlugIns/FinderMenu.appex"
    /usr/bin/codesign "${args[@]}" --entitlements Bundle/Glide.entitlements "$app"
    glide_verify_preview "$app"
}
