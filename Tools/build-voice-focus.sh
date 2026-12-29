#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
cache="${LIGHTDIVE_VOXLOCK_DIR:-.build/voxlock-1.2}"
out=lightdive.app/Contents/Resources/VoxLock
mkdir -p "$cache" "$out"
model() {
    local file="$1" hash="$2" base="${3:-https://github.com/arbazsiddiqui/voxlock/releases/download/sherpa-onnx-models-v2}"
    if [[ ! -s "$cache/$file" ]]; then
        curl -fLsS --retry 2 --proto '=https' --proto-redir '=https' \
          "$base/$file" -o "$cache/$file.download"
        echo "$hash  $cache/$file.download" | shasum -a 256 -c -
        mv "$cache/$file.download" "$cache/$file"
    fi
    echo "$hash  $cache/$file" | shasum -a 256 -c -
    install -m 644 "$cache/$file" "$out/$file"
}
model voxlock_enroll.onnx 850ed19ec52ff80421e4746b0028647f36ffba4997ab776b5180c49bd948f41e
model voxlock_chunk_int8_full.onnx b7f4bd6127efc38334501ed2aabfcc53418510ada2267f069b98dd313b96a3e5
model 3dspeaker_speech_campplus_sv_zh-cn_16k-common.onnx e6af4d4c444f3dab01d991bb9b7d5af98eb979e329f6c8880a19d5553561ed25 \
    https://github.com/k2-fsa/sherpa-onnx/releases/download/speaker-recongition-models
