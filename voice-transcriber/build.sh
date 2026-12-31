#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

WHISPER_DIR="${WHISPER_DIR:-$HOME/.local/share/whisper.cpp}"
if [ -z "${WHISPER_BUILD:-}" ]; then
  WHISPER_BUILD="build"
  [ -d "$WHISPER_DIR/build-vulkan/bin" ] && WHISPER_BUILD="build-vulkan"
fi
LIB_DIR="$WHISPER_DIR/$WHISPER_BUILD/bin"

mkdir -p build
g++ -O2 -std=c++17 \
  -I"$WHISPER_DIR/include" -I"$WHISPER_DIR/ggml/include" \
  transcribe_pt_en.cpp \
  -L"$LIB_DIR" -lwhisper -lggml -lggml-base -Wl,-rpath,"$LIB_DIR" \
  -o build/transcribe-pt-en
echo "Built voice-transcriber/build/transcribe-pt-en against $LIB_DIR"

MODEL="${WHISPER_MODEL:-$WHISPER_DIR/models/ggml-small.bin}"
GPU_MODEL="${WHISPER_GPU_MODEL:-$WHISPER_DIR/models/ggml-large-v3-turbo.bin}"
[ -f "$GPU_MODEL" ] || GPU_MODEL="$MODEL"
SAMPLE="$WHISPER_DIR/samples/jfk.wav"
if command -v ffmpeg >/dev/null 2>&1 && [ -f "$MODEL" ] && [ -f "$SAMPLE" ]; then
  echo "Warming up, so the GPU driver compiles its shaders now instead of on the first voice note"
  WARMUP_SAMPLES="$(mktemp)"
  ffmpeg -nostdin -loglevel error -y -i "$SAMPLE" -ar 16000 -ac 1 -f f32le "$WARMUP_SAMPLES"
  build/transcribe-pt-en "$GPU_MODEL" "$MODEL" "$WARMUP_SAMPLES" 6 | head -1
  rm -f "$WARMUP_SAMPLES"
fi
