#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
xcodebuild -version
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
APP="build/Payload/Quinta.app"
mkdir -p "$APP/web"
python3 - <<'PY'
import pathlib, json, shutil, re, plistlib
src=pathlib.Path('quinta2')
app=pathlib.Path('build/Payload/Quinta.app')
assets={'.html','.js','.css','.json','.webmanifest','.png','.jpg','.jpeg','.webp','.svg','.ico','.woff','.woff2','.mp3','.wav','.ogg','.m4a','.txt'}
for p in src.rglob('*'):
    if p.is_file() and p.suffix.lower() in assets and not any(x.startswith('.') for x in p.relative_to(src).parts):
        out=app/'web'/p.relative_to(src)
        out.parent.mkdir(parents=True,exist_ok=True)
        shutil.copy2(p,out)
v=json.loads((src/'version.json').read_text())['version']
assert re.fullmatch(r'\d+\.\d+\.\d+',v)
assert f'const VERSION = "{v}";' in (src/'app.js').read_text()
html=(src/'index.html').read_text()
for f in ['app.js','audioPack.js','styles.css']: assert f'{f}?v={v}' in html
for needle in ['if(requestedVersion!==remoteVersion)updateApp();','function updateApp() {','window.location.replace(url.href);']:
    assert (src/'app.js').read_text().count(needle)==1,needle
audio=(src/'audioPack.js').read_text()
for needle in ['const db=await openDatabase();\n      try {','const clips=unzipMp3(buffer);','async function clear() {\n    const db=await openDatabase();']:
    assert audio.count(needle)==1,needle
d={'CFBundleDevelopmentRegion':'pt_BR','CFBundleDisplayName':'QUINTA','CFBundleExecutable':'Quinta','CFBundleIdentifier':'com.demianmax.quinta','CFBundleInfoDictionaryVersion':'6.0','CFBundleName':'QUINTA','CFBundlePackageType':'APPL','CFBundleShortVersionString':v,'CFBundleVersion':'2.2.12','CFBundleSupportedPlatforms':['iPhoneOS'],'LSRequiresIPhoneOS':True,'MinimumOSVersion':'15.4','UIDeviceFamily':[1],'UIRequiredDeviceCapabilities':['arm64'],'UISupportedInterfaceOrientations':['UIInterfaceOrientationPortrait'],'UIViewControllerBasedStatusBarAppearance':True,'UILaunchScreen':{'UIColorName':'LaunchBackground'},'CFBundleIcons':{'CFBundlePrimaryIcon':{'CFBundleIconFiles':['AppIcon60x60'],'UIPrerenderedIcon':False}}} 
with (app/'Info.plist').open('wb') as f:plistlib.dump(d,f)
PY
cp ios-wrapper/NativeBridge.js "$APP/"
# Compile the original artwork plus a matching native launch background.
mkdir -p build/Assets.xcassets/LaunchBackground.colorset
cat > build/Assets.xcassets/Contents.json <<'JSON'
{"info":{"author":"xcode","version":1}}
JSON
cat > build/Assets.xcassets/LaunchBackground.colorset/Contents.json <<'JSON'
{"colors":[{"idiom":"universal","color":{"color-space":"srgb","components":{"red":"0.039216","green":"0.043137","blue":"0.050980","alpha":"1.000000"}}}],"info":{"author":"xcode","version":1}}
JSON
xcrun actool build/Assets.xcassets --compile "$APP" --platform iphoneos --minimum-deployment-target 15.4 --target-device iphone --output-partial-info-plist build/assets-info.plist
sips -z 120 120 quinta2/icon-512.png --out "$APP/AppIcon60x60@2x.png"
sips -z 180 180 quinta2/icon-512.png --out "$APP/AppIcon60x60@3x.png"
node --check ios-wrapper/NativeBridge.js
node --check quinta2/app.js
node --check quinta2/audioPack.js
xcrun --sdk iphoneos swiftc -swift-version 5 -parse-as-library -O -target arm64-apple-ios15.4 -sdk "$SDK" ios-wrapper/Main.swift -o "$APP/Quinta" -framework UIKit -framework WebKit -framework CryptoKit -framework AVFoundation
codesign --force --sign - --timestamp=none "$APP"
codesign --verify --deep --strict "$APP"
file "$APP/Quinta"
otool -l "$APP/Quinta" | grep -A 6 LC_BUILD_VERSION
(cd build && zip -qry ../QUINTA.ipa Payload)
unzip -t QUINTA.ipa
