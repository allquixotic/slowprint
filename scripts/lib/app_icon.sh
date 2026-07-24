#!/usr/bin/env bash

create_macos_icns() {
  local master_png="$1"
  local output_icns="$2"
  local width
  local height
  local workspace
  local iconset

  command -v sips >/dev/null 2>&1 || {
    echo "Required command not found: sips"
    return 2
  }
  command -v iconutil >/dev/null 2>&1 || {
    echo "Required command not found: iconutil"
    return 2
  }
  [[ -f "$master_png" ]] || {
    echo "App icon master not found: $master_png"
    return 2
  }

  width="$(sips -g pixelWidth "$master_png" | awk '/pixelWidth/ { print $2 }')"
  height="$(sips -g pixelHeight "$master_png" | awk '/pixelHeight/ { print $2 }')"
  [[ "$width" == "1024" && "$height" == "1024" ]] || {
    echo "App icon master must be exactly 1024x1024 pixels."
    return 2
  }

  workspace="$(mktemp -d "${TMPDIR:-/tmp}/slowprint-icon.XXXXXX")"
  iconset="$workspace/slowprint.iconset"

  if ! (
    set -e
    mkdir -p "$iconset" "$(dirname "$output_icns")"
    sips -z 16 16 "$master_png" \
      --out "$iconset/icon_16x16.png" >/dev/null
    sips -z 32 32 "$master_png" \
      --out "$iconset/icon_16x16@2x.png" >/dev/null
    sips -z 32 32 "$master_png" \
      --out "$iconset/icon_32x32.png" >/dev/null
    sips -z 64 64 "$master_png" \
      --out "$iconset/icon_32x32@2x.png" >/dev/null
    sips -z 128 128 "$master_png" \
      --out "$iconset/icon_128x128.png" >/dev/null
    sips -z 256 256 "$master_png" \
      --out "$iconset/icon_128x128@2x.png" >/dev/null
    sips -z 256 256 "$master_png" \
      --out "$iconset/icon_256x256.png" >/dev/null
    sips -z 512 512 "$master_png" \
      --out "$iconset/icon_256x256@2x.png" >/dev/null
    sips -z 512 512 "$master_png" \
      --out "$iconset/icon_512x512.png" >/dev/null
    cp "$master_png" "$iconset/icon_512x512@2x.png"
    iconutil --convert icns --output "$output_icns" "$iconset"
  ); then
    rm -rf -- "$workspace"
    return 1
  fi

  rm -rf -- "$workspace"
}

install_macos_app_icon() {
  local master_png="$1"
  local app_bundle="$2"
  local resources="$app_bundle/Contents/Resources"

  mkdir -p "$resources"
  create_macos_icns "$master_png" "$resources/slowprint.icns"
}

validate_macos_app_icon() {
  local app_bundle="$1"
  local plist="$app_bundle/Contents/Info.plist"
  local icon_name
  local icon_path
  local icon_format

  [[ -f "$plist" ]] || {
    echo "App Info.plist not found: $plist"
    return 2
  }
  icon_name="$(plutil -extract CFBundleIconFile raw "$plist")"
  [[ "$icon_name" == "slowprint.icns" ]] || {
    echo "CFBundleIconFile must be slowprint.icns."
    return 2
  }

  icon_path="$app_bundle/Contents/Resources/$icon_name"
  [[ -s "$icon_path" ]] || {
    echo "Declared app icon is missing or empty: $icon_path"
    return 2
  }
  icon_format="$(sips -g format "$icon_path" | awk '/format/ { print $2 }')"
  [[ "$icon_format" == "icns" ]] || {
    echo "Declared app icon is not a valid ICNS file."
    return 2
  }
}
