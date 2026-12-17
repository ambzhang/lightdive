#!/bin/bash
# Generated speech only. Never opens a chat app or a microphone.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ ! -x .build/local-tests ]]; then bash check-local.sh --build; fi
mkdir -p .build/replay
paths=()
for utterance in '打开微信' '给聊天框第一个人发消息' '你好' '打开微信，给聊天框第一个人发消息说你好' '向下滚动' '第二个'; do
    base=".build/replay/turn-${#paths[@]}"
    say -v Tingting -o "$base.aiff" "$utterance"
    afconvert -f WAVE -d LEI16@16000 -c 1 "$base.aiff" "$base.wav"
    paths+=("$base.wav")
done
.build/local-tests --replay "${paths[@]}"
