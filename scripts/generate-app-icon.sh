#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/uvsm-icon
swiftc -parse-as-library Sources/ValheimServerManager/BrandMark.swift scripts/generate-app-icon.swift -o .build/uvsm-icon/generate
.build/uvsm-icon/generate
/usr/bin/iconutil -c icns .build/uvsm-icon/UVSM.iconset -o App/AppIcon.icns
