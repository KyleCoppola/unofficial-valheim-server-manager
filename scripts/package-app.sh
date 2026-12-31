#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
# Keep compilation caches local; this also works in an isolated source copy.
export CLANG_MODULE_CACHE_PATH="$root/.build/module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$root/.build/module-cache"
# Map source paths out of binaries. No developer identity or notarization is implied.
build_args=(--build-system native -c release -Xswiftc -debug-prefix-map -Xswiftc "$root=/UVSM" -Xswiftc -file-prefix-map -Xswiftc "$root=/UVSM" -Xcc "-ffile-prefix-map=$root=/UVSM")
# Opt in only for a trusted local tree inside an already restricted builder.
if [[ "${UVSM_ISOLATED_BUILD:-0}" == 1 ]]; then
    build_args+=(--disable-sandbox)
fi
for product in ValheimServerManager ValheimServerAgent ValheimCPUThrottle; do
    swift build "${build_args[@]}" --product "$product"
done
bin="$(swift build "${build_args[@]}" --show-bin-path)"
output="$root/dist"
mkdir -p "$output"
stage="$(mktemp -d "$output/.uvsm-package.XXXXXX")"
app="$stage/Unofficial Valheim Server Manager.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/Legal"
cp "$root/App/Info.plist" "$app/Contents/Info.plist"
cp "$root/App/AppIcon.icns" "$app/Contents/Resources/AppIcon.icns"
cp "$root/LICENSE" "$app/Contents/Resources/Legal/LICENSE.txt"
cp "$root/docs/USE_TERMS.md" "$root/docs/PRIVACY_AND_THIRD_PARTIES.md" "$app/Contents/Resources/Legal/"
printf 'APPL????' > "$app/Contents/PkgInfo"
for product in ValheimServerManager ValheimServerAgent ValheimCPUThrottle; do
    ditto "$bin/$product" "$app/Contents/MacOS/$product"
    chmod +x "$app/Contents/MacOS/$product"
    # Remove linker debug-map paths before signing the copied release executable.
    strip -S "$app/Contents/MacOS/$product"
    # Swift can add the build toolchain as a runtime search path. Only
    # system libraries should be used on the customer's Mac.
    binary="$app/Contents/MacOS/$product"
    rpaths="$(otool -l "$binary" | awk '/cmd LC_RPATH/{r=1;next} r && /path .* \(offset /{sub(/^ *path /,"");sub(/ \(offset .*/,"");print;r=0}')"
    while IFS= read -r path; do
        case "$path" in
            ""|/usr/lib/swift|@loader_path) ;;
            */Toolchains/*.xctoolchain/usr/lib/swift*) install_name_tool -delete_rpath "$path" "$binary" ;;
            *) echo "Unexpected runtime search path in $product" >&2; exit 1 ;;
        esac
    done <<< "$rpaths"
    codesign --force --sign - "$binary"
done
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
final="$output/Unofficial Valheim Server Manager.app"
if [[ -e "$final" ]]; then
    previous="$output/previous-$(date +%Y%m%d-%H%M%S)-$(uuidgen).app"
    mv "$final" "$previous"
    echo "Preserved previous build: $previous"
fi
mv "$app" "$final"
rmdir "$stage"
echo "Built app $final (ad-hoc signed; not notarized)"
