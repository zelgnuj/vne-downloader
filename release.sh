#!/bin/bash
# Phát hành bản mới lên GitHub Releases; app của đồng nghiệp sẽ tự hỏi cập nhật.
#   ./release.sh 1.2 "Ghi chú thay đổi"
#   ./release.sh            # phát hành phiên bản đang ghi trong Info.plist
set -euo pipefail
cd "$(dirname "$0")"
PLIST=Resources/Info.plist; PB=/usr/libexec/PlistBuddy
[ $# -ge 1 ] && $PB -c "Set :CFBundleShortVersionString $1" -c "Set :CFBundleVersion $1" "$PLIST"
V=$($PB -c "Print :CFBundleShortVersionString" "$PLIST")
if git rev-parse "v$V" >/dev/null 2>&1; then echo "v$V đã phát hành, hãy dùng số mới." >&2; exit 1; fi
./build.sh --dist
git add -A
git diff --cached --quiet || git commit -q -m "Release $V"
git tag "v$V"
git push -q origin HEAD "v$V"
gh release create "v$V" dist/VnE-Downloader.dmg dist/VnE-Downloader.zip --title "VnE Downloader $V" --notes "${2:-Phiên bản $V}"
