#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build/LightCue.iconset
if [[ ! -f Resources/LightCue.icns || Tools/Icon.swift -nt Resources/LightCue.icns ]]; then
    bash Tools/compiler.sh Tools/Icon.swift -o .build/drawIcon
    .build/drawIcon
    iconutil -c icns .build/LightCue.iconset -o Resources/LightCue.icns
fi
plutil -lint Resources/Info.plist
bash Tools/build-live.sh
bash Tools/build-voice-focus.sh
source Tools/speech-flags.sh
bash Tools/compiler.sh "${speech_flags[@]}" -Xlinker -rpath -Xlinker @executable_path/../Frameworks -parse-as-library -whole-module-optimization -O Sources/*.swift -o .build/lightdive
app=lightdive.app/Contents
mkdir -p "$app/MacOS" "$app/Resources"
mkdir -p "$app/Frameworks" "$app/Resources/Licenses"
mkdir -p "$app/Helpers"
install -m 755 .build/LightdivePeer "$app/Helpers/LightdivePeer"
codesign --force --sign - --timestamp=none "$app/Helpers/LightdivePeer"
cp .build/live-licenses/* "$app/Resources/Licenses/"
for lib in Vendor/Sherpa/*.dylib; do
    dest="$app/Frameworks/$(basename "$lib")"
    install -m 755 "$lib" "$dest"
    codesign --force --sign - --timestamp=none "$dest"
done
cp Vendor/Sherpa/*LICENSE "$app/Resources/Licenses/"
model_name=sherpa-onnx-x-asr-160ms-streaming-zipformer-transducer-zh-en-punct-int8-2026-06-05
model=""
parts=(encoder.int8.onnx decoder.onnx joiner.int8.onnx tokens.txt)
for folder in "${LIGHTCUE_SPEECH_DIR:-}" "$app/Resources/X-ASR" "$HOME/Library/Application Support/LightCue/Speech/$model_name" "$HOME/.cache/open-skydive/$model_name"; do
    [[ -n "$folder" ]] || continue
    complete=1
    for part in "${parts[@]}"; do
        if [[ ! -s "$folder/$part" ]]; then complete=0; break; fi
    done
    if [[ "$complete" == 1 ]]; then model="$folder"; break; fi
done
if [[ -z "$model" ]]; then
    echo "缺少本地 $model_name 权重，请通过 LIGHTCUE_SPEECH_DIR 指定目录。" >&2
    exit 1
fi
mkdir -p "$app/Resources/X-ASR"
for part in "${parts[@]}"; do
    target="$app/Resources/X-ASR/$part"
    if [[ ! "$model/$part" -ef "$target" ]]; then cp "$model/$part" "$target"; fi
done
cp Vendor/Sherpa/README.md "$app/Resources/Licenses/Runtime.md"
qwen="${LIGHTCUE_QWEN_MODEL:-$app/Resources/Qwen.gguf}"
if [[ ! -s "$qwen" ]]; then qwen="$HOME/Library/Application Support/LightCue/Models/Qwen.gguf"; fi
if [[ ! -s "$qwen" ]]; then echo "请设置 LIGHTCUE_QWEN_MODEL 指向本地 Qwen2.5-1.5B-Instruct GGUF。" >&2; exit 1; fi
if [[ ! "$qwen" -ef "$app/Resources/Qwen.gguf" ]]; then cp "$qwen" "$app/Resources/Qwen.gguf"; fi
cp Vendor/Planner/*-LICENSE "$app/Resources/Licenses/"
cp Resources/Info.plist "$app/Info.plist"
cp Resources/LightCue.icns "$app/Resources/"
for locale in Resources/*.lproj; do
    plutil -lint "$locale"/Localizable.strings "$locale"/InfoPlist.strings
    cp -R "$locale" "$app/Resources/"
done
cp LICENSE "$app/Resources/Licenses/Lightdive-LICENSE"
cp NOTICE "$app/Resources/Licenses/"
install -m 755 .build/lightdive "$app/MacOS/lightdive"
codesign --force --sign - --identifier app.lightcue.mac --timestamp=none lightdive.app
codesign --verify --deep --strict --verbose=2 lightdive.app
file "$app/MacOS/lightdive"
