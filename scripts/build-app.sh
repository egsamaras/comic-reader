#!/bin/zsh
# Builds build/Comic Reader.app and signs it.
# Signs with your "Apple Development" certificate when there is one, so the Downloads permission survives rebuilds.
set -e
cd "${0:A:h}/.."
{ swift build -c release --product ComicReader && swift build -c release --product ComicQuickLook; } 2>&1 | sed $'s/\e\\[[0-9;]*m//g' | grep -E 'error|warning: [^ ]*(var|unused)|Build' || true
bin="$(swift build -c release --show-bin-path)/ComicReader"
app="build/Comic Reader.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$bin" "$app/Contents/MacOS/"
cp Resources/Info.plist "$app/Contents/"
# The panel detector (RF-DETR, Apache-2.0).
model=manga-panel-rfdetr-med-576-fp16
[[ -d Models/rfdetr/$model.mlmodelc ]] || xcrun coremlcompiler compile Models/rfdetr/$model.mlpackage Models/rfdetr
# Every licence travels with the app, and Credits.rtf shows in its About window.
licences="$app/Contents/Resources/Licences"
mkdir -p "$licences/Panel detector"
cp Store/Credits.rtf "$app/Contents/Resources/"
cp Sources/CArchive/libarchive/COPYING Sources/CLZMA/COPYING.0BSD "$licences/"
cp Resources/AppIcon.icns "$app/Contents/Resources/"
cp -R Models/rfdetr/$model.mlmodelc "$app/Contents/Resources/"
cp Models/rfdetr/{LICENSE,NOTICE} "$licences/Panel detector/"
# Quick Look: the same program packed twice, once for thumbnails and once for the space-bar preview. macOS insists these are sandboxed.
plugins=()
for kind in Thumbnail Preview; do
  x="$app/Contents/PlugIns/Comic Reader $kind.appex"; plugins+=("$x")
  mkdir -p "$x/Contents/MacOS"
  cp "${bin:h}/ComicQuickLook" "$x/Contents/MacOS/"
  cp Resources/$kind-Info.plist "$x/Contents/Info.plist"
done
# Debugging information names folders on the Mac that built the app, which do not belong in a download.
xcrun strip -S "$app/Contents/MacOS/ComicReader" $app/Contents/PlugIns/*/Contents/MacOS/ComicQuickLook
identity=$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')
if [[ -n $identity ]]; then
  codesign --force --options runtime --entitlements Resources/QuickLook.entitlements --sign "$identity" $plugins
  codesign --force --options runtime --sign "$identity" "$app"
  echo "Signed with your Apple Development certificate."
else
  codesign --force --entitlements Resources/QuickLook.entitlements --sign - $plugins
  codesign --force --sign - "$app"
  echo "No signing certificate found: signed for this Mac only. macOS may ask for Downloads access again after each rebuild."
fi
codesign --verify --strict --deep "$app"
echo "Built: $PWD/$app ($(du -sh "$app" | cut -f1))"
