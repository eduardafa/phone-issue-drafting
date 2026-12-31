#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

WHISPER_DIR="${WHISPER_DIR:-$HOME/.local/share/whisper.cpp}"
mkdir -p build
g++ -O2 -std=c++17 \
  -I"$WHISPER_DIR/include" -I"$WHISPER_DIR/ggml/include" \
  transcribe_pt_en.cpp \
  -L"$WHISPER_DIR/build/bin" -lwhisper -Wl,-rpath,"$WHISPER_DIR/build/bin" \
  -o build/transcribe-pt-en
echo "Built voice-transcriber/build/transcribe-pt-en"
