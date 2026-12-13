#!/bin/sh
# Mac actual-code renders. One build at a time: refuse while xcodebuild runs.
set -eu
if pgrep -x xcodebuild >/dev/null; then echo "Mac build mutex busy"; exit 1; fi
ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
OUT=${1:-/tmp/moliboo-actual-render/out}
WORK=/tmp/moliboo-actual-render
APP=$WORK/ActualRender.app
rm -rf "$WORK"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$OUT" "$WORK/Scenes.xcassets"
cd "$ROOT"
xcrun swiftc -parse-as-library -O -o "$APP/Contents/MacOS/ActualRender" \
  Tools/moliboo/actual-render/main.swift \
  Tools/moliboo/actual-render/GeneratorSheets.swift \
  ios/Modula/DesignSystem/Mascot/MolibooDNAV2.swift \
  ios/Modula/DesignSystem/Mascot/AliveMolibooStagePrototype.swift \
  ios/Modula/DesignSystem/Mascot/AliveMolibooWearables.swift \
  ios/Modula/DesignSystem/Mascot/MolibooRigEvaluator.swift \
  ios/Modula/DesignSystem/Mascot/AliveMolibooBehaviour.swift \
  ios/Modula/DesignSystem/Mascot/MolibooRGB.swift \
  ios/Modula/Features/MolibooGenesis/MolibooGenesisModels.swift \
  ios/Modula/Features/MolibooGenesis/MolibooGenesisDNAFigure.swift \
  ios/Modula/Features/MolibooWorld/MolibooResidentWardrobeContent.swift \
  ios/Modula/DesignSystem/ShellScenes.swift \
  ios/Modula/Core/Networking/JSONValue.swift
cp Tools/moliboo/rig/examples/*.rig.json "$APP/Contents/Resources/"
for s in SceneStudio SceneMeadow SceneLibrary; do
  cp -R "ios/Modula/Assets.xcassets/$s.imageset" "$WORK/Scenes.xcassets/"
done
printf '{"info":{"author":"xcode","version":1}}' > "$WORK/Scenes.xcassets/Contents.json"
xcrun actool "$WORK/Scenes.xcassets" --compile "$APP/Contents/Resources" \
  --platform macosx --minimum-deployment-target 14.0 \
  --output-partial-info-plist "$WORK/partial.plist" >/dev/null
"$APP/Contents/MacOS/ActualRender" "$OUT" ${2:-}
