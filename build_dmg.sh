#!/bin/bash
# Builds dist/June.dmg, a self-contained app. Needs: Xcode command line tools and uv (https://docs.astral.sh/uv).
# To notarize: SIGN_ID="Developer ID Application: ..." NOTARY_PROFILE=name ./build_dmg.sh
set -e
cd "$(dirname "$0")"
B="$PWD/build"; W=1.9.6
mkdir -p "$B/dl" "$B/src" dist
[ -d "$B/src/whisper.cpp-$W" ] || { curl -fsSL -o "$B/dl/whisper.tar.gz" "https://github.com/ggml-org/whisper.cpp/archive/refs/tags/v$W.tar.gz"; tar -xzf "$B/dl/whisper.tar.gz" -C "$B/src"; }
[ -x "$B/tools/bin/cmake" ] || { uv venv -q "$B/tools" -p 3.13; VIRTUAL_ENV="$B/tools" uv pip install -q cmake; }
MAP="-ffile-prefix-map=$PWD=."  # keep the builder's folder names out of the binary
"$B/tools/bin/cmake" -S "$B/src/whisper.cpp-$W" -B "$B/whisper" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
  -DGGML_METAL_EMBED_LIBRARY=ON -DGGML_NATIVE=OFF -DGGML_OPENMP=OFF -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 \
  -DCMAKE_C_FLAGS="$MAP" -DCMAKE_CXX_FLAGS="$MAP" >"$B/cmake.log"
"$B/tools/bin/cmake" --build "$B/whisper" --target whisper-server -j8 >>"$B/cmake.log"
if [ ! -d "$B/python" ]; then
  uv python install -q 3.13.14
  cp -R "$(dirname "$(dirname "$(readlink -f "$(uv python find --managed-python 3.13.14)")")")" "$B/python"
  rm -f "$B/python/lib/python3.13/EXTERNALLY-MANAGED"
  "$B/python/bin/python3.13" -m ensurepip -q
  "$B/python/bin/python3.13" -m pip install -q -r requirements.txt
fi

A="$B/June.app/Contents"; R="$A/Resources"
rm -rf "$B/June.app"; mkdir -p "$A/MacOS" "$R"
swiftc -O -target arm64-apple-macos14 June.swift -o "$A/MacOS/June"
cp -R "$B/python" sounds server.py June.icns "$R/"
cp "$B/whisper/bin/whisper-server" "$R/"
# drop anything that records where it was built
find "$R/python" -name __pycache__ -type d -prune -exec rm -rf {} +
find "$R/python/bin" -mindepth 1 ! -name python3.13 ! -name python3 ! -name python -delete
find "$R/python" -name direct_url.json -delete
# unused parts of Python, and the folder it was installed in
(cd "$R/python/lib" && rm -rf tcl* tk* libtcl* libtk* itcl* thread* pkgconfig python3.13/{idlelib,tkinter,turtledemo,ensurepip,test} \
  python3.13/site-packages/pip* python3.13/lib-dynload/_tkinter*)
install_name_tool -id @rpath/libpython3.13.dylib "$R/python/lib/libpython3.13.dylib" 2>/dev/null
LC_ALL=C sed -i '' "s|$HOME/[^\"' ]*cpython-[^/\"' ]*|/install|g" "$R"/python/lib/python3.13/_sysconfigdata_*.py
cat > "$A/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>app.june.assistant</string>
<key>CFBundleName</key><string>June</string>
<key>CFBundleExecutable</key><string>June</string>
<key>CFBundleIconFile</key><string>June</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.6</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSMicrophoneUsageDescription</key><string>June listens while you hold the talk key.</string>
<key>NSAppleEventsUsageDescription</key><string>June controls apps when you ask it to.</string>
</dict></plist>
PL
cat > "$B/entitlements.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>com.apple.security.device.audio-input</key><true/>
<key>com.apple.security.automation.apple-events</key><true/>
<key>com.apple.security.cs.disable-library-validation</key><true/>
<key>com.apple.security.cs.allow-unsigned-executable-memory</key><true/>
</dict></plist>
PL
OPTS=(--force -s "${SIGN_ID:--}"); [ -n "$SIGN_ID" ] && OPTS+=(--options runtime --timestamp --entitlements "$B/entitlements.plist")
find "$R" -type f \( -name '*.so' -o -name '*.dylib' -o -perm +111 \) -print0 | while IFS= read -r -d '' f; do
  file -b "$f" | grep -q Mach-O && codesign "${OPTS[@]}" "$f" 2>/dev/null
done
codesign "${OPTS[@]}" "$B/June.app"

S="$B/dmg"; rm -rf "$S"; mkdir "$S"; cp -R "$B/June.app" "$S/"; ln -s /Applications "$S/Applications"
hdiutil create -quiet -ov -volname June -srcfolder "$S" -format UDZO dist/June.dmg
if [ -n "$NOTARY_PROFILE" ]; then
  xcrun notarytool submit dist/June.dmg --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple dist/June.dmg
fi
echo "Built dist/June.dmg"
