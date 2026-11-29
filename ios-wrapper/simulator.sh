#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
UDID=$(xcrun simctl list devices available -j | python3 -c 'import json,sys;d=json.load(sys.stdin)["devices"];xs=[(r,x) for r,v in d.items() for x in v if x.get("isAvailable") and x["name"].startswith("iPhone")];assert xs; print(sorted(xs,key=lambda t:("Pro Max" in t[1]["name"],t[0],t[1]["name"]),reverse=True)[0][1]["udid"])')
echo "SIMULATOR=$UDID"
SIM="build/QuintaSim.app"
cp -R build/Payload/Quinta.app "$SIM"
rm -rf "$SIM/_CodeSignature"
python3 - <<'PY'
import plistlib
p='build/QuintaSim.app/Info.plist'
with open(p,'rb') as f: d=plistlib.load(f)
d['CFBundleSupportedPlatforms']=['iPhoneSimulator']
d.pop('UIRequiredDeviceCapabilities',None)
d['UILaunchScreen']={}
with open(p,'wb') as f: plistlib.dump(d,f)
PY
SDK="$(xcrun --sdk iphonesimulator --show-sdk-path)"
ARCH="$(uname -m)"
xcrun --sdk iphonesimulator swiftc -swift-version 5 -parse-as-library -D SIMULATOR_TEST -Onone -target "$ARCH-apple-ios15.4-simulator" -sdk "$SDK" ios-wrapper/Main.swift -o "$SIM/Quinta" -framework UIKit -framework WebKit -framework CryptoKit -framework AVFoundation
rm -f "$SIM/Assets.car"
codesign --force --sign - --timestamp=none "$SIM"
mkdir -p build/qa
xcrun simctl boot "$UDID" || true
xcrun simctl bootstatus "$UDID" -b
xcrun simctl install "$UDID" "$SIM"
mkdir -p build/qa
DIR=$(xcrun simctl get_app_container "$UDID" com.demianmax.quinta data)
for i in 1 2 3; do
  xcrun simctl terminate "$UDID" com.demianmax.quinta || true
  rm -f "$DIR/Documents/qa.json"
  xcrun simctl launch "$UDID" com.demianmax.quinta --quinta-self-test
  for attempt in $(seq 1 150); do
     if [[ -f "$DIR/Documents/qa.json" ]]; then break; fi
     sleep 1
  done
  xcrun simctl io "$UDID" screenshot "build/qa/launch-$i.png" || true
  if [[ ! -f "$DIR/Documents/qa.json" ]]; then
    echo "No native QA result, collecting logs"
    xcrun simctl spawn "$UDID" log show --last 3m --predicate 'process == "Quinta"' > "build/qa/launch-$i.log" || true
    exit 1
  fi
  cp "$DIR/Documents/qa.json" "build/qa/launch-$i.json"
  cat "build/qa/launch-$i.json"
done
python3 - <<'PY'
import json, pathlib
for i in range(1,4):
    d=json.loads(pathlib.Path(f'build/qa/launch-{i}.json').read_text())
    assert d['storage'] and d['audioStore'] and d['imported'] and d['played'] and d['stable'] and all(x.get('inside') for x in d['bounds']),d
    if i>1: assert d['previous'] and d['previousAudio'],d
print('PASS: 3 cold simulator launches, real MP3 ZIP import, persistent voice playback, stable geometry and preferences')
PY
