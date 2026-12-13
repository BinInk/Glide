#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
source Signing/local.sh
umask 077

if [[ -e "$glide_pin" || -L "$glide_pin" ]]; then
    glide_check_local_identity
    glide_check_installed
    echo '已验证原有 Glide 签名身份，没有创建新密钥。'
    exit 0
fi
[[ -f "$glide_keychain" ]] || glide_stop_signing '请先解锁本机登录钥匙串。'
mkdir -p "$glide_pin_dir"
scratch=$(mktemp -d "${TMPDIR%/}/glide-enroll.XXXXXXXX")
cleanup_enrollment() {
    if [[ -f "$scratch/identity.pem" ]]; then rm -- "$scratch/identity.pem"; fi
    rmdir "$scratch"
}
trap cleanup_enrollment EXIT
if ! /usr/bin/security find-certificate -c "$glide_common_name" "$glide_keychain" >/dev/null 2>&1; then
    if [[ -e /Applications/Glide.app ]] && ! /usr/bin/codesign -dvv /Applications/Glide.app 2>&1 | /usr/bin/grep -Fx 'Signature=adhoc' >/dev/null; then
        glide_stop_signing '已安装的版本使用证书签名，请恢复原身份。不会生成替代密钥。'
    fi
    # Never add a trusted root or change global keychain ACLs. Only codesign
    # is listed for this non-exportable key. macOS may ask for confirmation.
    /usr/bin/openssl genrsa -out "$scratch/identity.pem" 3072
    /usr/bin/openssl req -new -key "$scratch/identity.pem" -sha256 -batch -x509 -days 3650 \
        -subj "/CN=$glide_common_name" -addext 'basicConstraints=critical,CA:FALSE' \
        -addext 'keyUsage=critical,digitalSignature' -addext 'extendedKeyUsage=critical,codeSigning' \
        -addext 'subjectKeyIdentifier=hash' >> "$scratch/identity.pem"
    /usr/bin/security import "$scratch/identity.pem" -k "$glide_keychain" -f pemseq -x -T /usr/bin/codesign
    rm -- "$scratch/identity.pem"
fi
glide_read_certificate
glide_check_installed
(set -C; printf '%s\n' "$glide_sha256" > "$glide_pin")
glide_check_local_identity
echo '已固定本机 Glide 签名证书。证书指纹保存在项目目录之外。'
