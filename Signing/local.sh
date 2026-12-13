# Sourced by the build, enrolment and verification scripts (macOS Bash 3.2).
# The pin is public certificate metadata. The key stays in the login keychain.
glide_common_name='Glide Local Signing (local.mackit.workbench)'
glide_keychain="$HOME/Library/Keychains/login.keychain-db"
glide_pin_dir="$HOME/Library/Application Support/Glide Signing"
glide_pin="$glide_pin_dir/local.mackit.workbench.sha256"

glide_stop_signing() {
    printf 'Glide 签名检查未通过。%s\n' "$*" >&2
    exit 1
}

glide_read_certificate() {
    local certs
    certs=$(/usr/bin/security find-certificate -a -Z -c "$glide_common_name" "$glide_keychain") ||
        glide_stop_signing '无法读取登录钥匙串。'
    glide_sha256=$(printf '%s\n' "$certs" | /usr/bin/awk '/^SHA-256 hash:/ {print $3}')
    # codesign selects an identity by the SHA-1 of the certificate, not by name.
    glide_signer=$(printf '%s\n' "$certs" | /usr/bin/awk '/^SHA-1 hash:/ {print $3}')
    [[ "$glide_sha256" =~ ^[A-F0-9]{64}$ && "$glide_signer" =~ ^[A-F0-9]{40}$ ]] ||
        glide_stop_signing '需要且只能有一份匹配的 Glide 本机证书。不会重新生成或改用临时签名。'
}

glide_check_local_identity() {
    [[ -f "$glide_pin" && ! -L "$glide_pin" && -O "$glide_pin" ]] ||
        glide_stop_signing '找不到本机证书指纹。首次构建请先执行 ./setup-signing.sh。'
    glide_read_certificate
    [[ "$(<"$glide_pin")" == "$glide_sha256" ]] ||
        glide_stop_signing '钥匙串证书与本机记录不同，已停止更新。'
    # A local leaf is intentionally not installed as a trusted root. Do not use
    # find-identity -v, which filters out identities outside Apple trust chains.
    /usr/bin/security find-identity -p codesigning "$glide_keychain" |
        /usr/bin/grep -F " $glide_signer \"$glide_common_name\"" >/dev/null ||
        glide_stop_signing '找不到对应的私钥。请检查登录钥匙串。'
    /usr/bin/security find-certificate -p -c "$glide_common_name" "$glide_keychain" |
        /usr/bin/openssl x509 -noout -checkend 0 >/dev/null ||
        glide_stop_signing '本机证书已过期或不可读。'
}

glide_requirement() {
    /usr/bin/codesign -d -r- "$1" 2>&1 | /usr/bin/sed -n 's/^designated => //p'
}

glide_verify_component() {
    local binary="$1" id="$2" required actual
    required="identifier \"$id\" and certificate leaf = H\"$(printf '%s' "$glide_signer" | /usr/bin/tr 'A-F' 'a-f')\""
    actual=$(glide_requirement "$binary") || glide_stop_signing "无法读取 $id 的签名要求。"
    [[ "$actual" == "$required" ]] || glide_stop_signing "$id 的更新身份已改变。"
    /usr/bin/codesign --verify --strict --test-requirement "=$required" "$binary" ||
        glide_stop_signing "$id 未通过指定证书验证。"
}

glide_verify_bundle() {
    local app="$1"
    /usr/bin/codesign --verify --deep --strict "$app" || glide_stop_signing '应用或嵌套组件不完整。'
    glide_verify_component "$app" local.mackit.workbench
    glide_verify_component "$app/Contents/PlugIns/FinderMenu.appex" local.mackit.workbench.finder
    glide_verify_component "$app/Contents/Helpers/mackit" local.mackit.workbench.cli
}

glide_check_installed() {
    local app=/Applications/Glide.app
    [[ -e "$app" ]] || return 0
    [[ "$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - "$app/Contents/Info.plist")" == local.mackit.workbench ]] ||
        glide_stop_signing '应用程序目录中的 Glide 属于其他产品。'
    if /usr/bin/codesign -dvv "$app" 2>&1 | /usr/bin/grep -Fx 'Signature=adhoc' >/dev/null; then
        printf '%s\n' '当前安装仍为临时签名。首次迁移到固定证书后，macOS 可能要求重新授权。' >&2
    else
        glide_verify_bundle "$app"
    fi
}

glide_sign_bundle() {
    local app="$1"
    local args=(--force --options runtime --timestamp=none --keychain "$glide_keychain" --sign "$glide_signer")
    /usr/bin/codesign "${args[@]}" --identifier local.mackit.workbench.cli "$app/Contents/Helpers/mackit"
    /usr/bin/codesign "${args[@]}" --entitlements Bundle/Finder.entitlements "$app/Contents/PlugIns/FinderMenu.appex"
    /usr/bin/codesign "${args[@]}" --entitlements Bundle/Glide.entitlements "$app"
    glide_verify_bundle "$app"
}
