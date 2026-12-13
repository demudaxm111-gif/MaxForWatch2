#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
for target in Phone Watch; do
    platform=ios
    if [[ "$target" == Watch ]]; then platform=watchos; fi
    assets="$target/Assets.xcassets"
    icons="$assets/AppIcon.appiconset"
    mkdir -p "$icons"
    sips -s format png -z 1024 1024 Icon.png --out "$icons/AppIcon.png"
    echo '{"info":{"author":"xcode","version":1}}' > "$assets/Contents.json"
    cat > "$icons/Contents.json" <<JSON
{
  "images": [
    {
      "filename": "AppIcon.png",
      "idiom": "universal",
      "platform": "$platform",
      "size": "1024x1024"
    }
  ],
  "info": {"author":"xcode","version":1}
}
JSON
done
