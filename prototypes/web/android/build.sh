#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Builds the app without Gradle: build.sh FOLDER, where FOLDER/run/authority.pem comes from service.py.
# Needs ANDROID_SDK_ROOT and JAVA_HOME.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
out="$1/apk"
tools="$ANDROID_SDK_ROOT/build-tools/36.0.0"
platform="$ANDROID_SDK_ROOT/platforms/android-36/android.jar"
export PATH="$JAVA_HOME/bin:$PATH"
rm -rf "$out"
mkdir -p "$out/res/xml" "$out/res/raw" "$out/classes"
cp "$1/run/authority.pem" "$out/res/raw/authority.pem"
cat >"$out/res/xml/trust.xml" <<'X'
<network-security-config><debug-overrides><trust-anchors><certificates src="@raw/authority"/></trust-anchors></debug-overrides></network-security-config>
X
"$tools/aapt2" compile --dir "$out/res" -o "$out/res.zip"
"$tools/aapt2" link -I "$platform" --manifest "$here/AndroidManifest.xml" -o "$out/web.apk" "$out/res.zip"
javac -nowarn -source 17 -target 17 -classpath "$platform" -d "$out/classes" "$here/Main.java"
"$tools/d8" --min-api 28 --lib "$platform" --output "$out" $(find "$out/classes" -name '*.class')
(cd "$out" && zip -q web.apk classes.dex)
keytool -genkeypair -keystore "$out/key" -storepass invented -alias a -keyalg RSA -dname CN=invented 2>/dev/null
"$tools/zipalign" -f 4 "$out/web.apk" "$out/aligned.apk"
"$tools/apksigner" sign --ks "$out/key" --ks-pass pass:invented --out "$out/web.apk" "$out/aligned.apk"
