#!/bin/bash
# Dựng "VnE Downloader.app" cạnh file này
#   --dist   tạo thêm dist/VnE-Downloader.dmg (gửi đồng nghiệp) và dist/VnE-Downloader.zip (cho nút cập nhật trong app)
# Cần Vendor/ffmpeg, Vendor/ffprobe (Vendor/build-ffmpeg.sh) và Vendor/uv.
set -euo pipefail
cd "$(dirname "$0")"
NAME="VnE Downloader"; APP="$NAME.app"
for f in ffmpeg ffprobe uv; do [ -x "Vendor/$f" ] || { echo "Thiếu Vendor/$f" >&2; exit 1; }; done

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/bin"
xcrun swiftc -O -swift-version 5 -enable-bare-slash-regex -target arm64-apple-macos14.0 Sources/*.swift -o "$APP/Contents/MacOS/VnEDownloader"
if [ ! -f Resources/AppIcon.icns ] || [ tools/make-icon.swift -nt Resources/AppIcon.icns ]; then
  I="$(mktemp -d)/AppIcon.iconset"
  xcrun swift tools/make-icon.swift "$I"
  iconutil -c icns "$I" -o Resources/AppIcon.icns
fi
cp Resources/Info.plist Resources/AppIcon.icns "$APP/Contents/"
mv "$APP/Contents/AppIcon.icns" "$APP/Contents/Resources/"
cp Resources/commands.zsh Resources/gallery-dl.json Resources/ten-* Vendor/FFMPEG-LICENSE.txt Vendor/UV-LICENSE.txt "$APP/Contents/Resources/"
cp Vendor/ffmpeg Vendor/ffprobe Vendor/uv Resources/security "$APP/Contents/Resources/bin/"
chmod 755 "$APP/Contents/Resources/bin/"*
xattr -cr "$APP"
for f in ffmpeg ffprobe uv; do codesign --force --sign - "$APP/Contents/Resources/bin/$f" 2>/dev/null; done
codesign --force --sign - "$APP" 2>/dev/null
codesign --verify --deep --strict "$APP"
echo "Đã dựng: $APP ($(du -sh "$APP" | cut -f1))"

if [ "${1:-}" = "--dist" ]; then
  mkdir -p dist; rm -f dist/VnE-Downloader.*
  ditto -c -k --sequesterRsrc --keepParent "$APP" dist/VnE-Downloader.zip
  STAGE="$(mktemp -d)/$NAME"; mkdir -p "$STAGE"
  cp -R "$APP" "Resources/Cách mở lần đầu.txt" "$STAGE/"
  ln -s /Applications "$STAGE/Applications"
  hdiutil create -quiet -volname "$NAME" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov dist/VnE-Downloader.dmg
  rm -rf "$(dirname "$STAGE")"
  ls -lh dist | awk 'NR>1 {print "dist/" $NF " (" $5 ")"}'
fi
