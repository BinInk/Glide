#!/bin/bash
set -euo pipefail
source "$(dirname "$0")/Signing/local.sh"
glide_check_local_identity
current="${1:-/Applications/Glide.app}"
glide_verify_bundle "$current"
if [[ -n "${2:-}" ]]; then
    previous="$2"
    glide_verify_bundle "$previous"
    for suffix in '' '/Contents/PlugIns/FinderMenu.appex' '/Contents/Helpers/mackit'; do
        before=$(glide_requirement "$previous$suffix")
        after=$(glide_requirement "$current$suffix")
        /usr/bin/codesign --verify --strict --test-requirement "=$before" "$current$suffix"
        /usr/bin/codesign --verify --strict --test-requirement "=$after" "$previous$suffix"
        printf 'PASS  双向签名要求匹配  %s\n' "$after"
    done
fi
printf 'PASS  Glide 固定签名  %s\n' "$glide_sha256"
