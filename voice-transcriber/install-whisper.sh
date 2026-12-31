#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

WHISPER_VERSION="v1.9.6"
WHISPER_DIR="${WHISPER_DIR:-$HOME/.local/share/whisper.cpp}"
JOBS="${JOBS:-6}"
SMALL_SHA1="55356645c2b361a969dfd0ef2c5a50d530afd8d5"
LARGE_SHA1="4af2b29d7ec73d781377bfd1758ca957a807e941"

step() { printf '\n== %s\n' "$*"; }
fail() { printf 'Error: %s\n' "$*" >&2; exit 1; }

for tool in git cmake make g++ ffmpeg; do
  command -v "$tool" >/dev/null 2>&1 || fail "$tool is missing. Install it first (ffmpeg: sudo apt install ffmpeg)."
done

step "whisper.cpp $WHISPER_VERSION in $WHISPER_DIR"
if [ -d "$WHISPER_DIR/.git" ]; then
  current="$(git -C "$WHISPER_DIR" describe --tags --exact-match 2>/dev/null || echo unknown)"
  if [ "$current" != "$WHISPER_VERSION" ]; then
    fail "$WHISPER_DIR is at $current, not $WHISPER_VERSION. Move it away or check out $WHISPER_VERSION, then run this again."
  fi
  echo "Already there."
else
  git clone --depth 1 --branch "$WHISPER_VERSION" https://github.com/ggml-org/whisper.cpp.git "$WHISPER_DIR"
fi

build_whisper() {
  local build_dir="$1"; shift
  if [ -f "$WHISPER_DIR/$build_dir/bin/libwhisper.so" ] && [ -x "$WHISPER_DIR/$build_dir/bin/whisper-cli" ]; then
    echo "Already built."
    return
  fi
  cmake -S "$WHISPER_DIR" -B "$WHISPER_DIR/$build_dir" -DCMAKE_BUILD_TYPE=Release -DWHISPER_BUILD_TESTS=OFF "$@"
  cmake --build "$WHISPER_DIR/$build_dir" -j "$JOBS" --config Release --target whisper-cli
}

step "CPU build (the fallback)"
build_whisper build

has_nvidia_gpu() { command -v nvidia-smi >/dev/null 2>&1 && nvidia-smi -L >/dev/null 2>&1; }
has_vulkan_tools() {
  command -v glslc >/dev/null 2>&1 && [ -f /usr/include/vulkan/vulkan.h ] \
    && [ -f /usr/share/cmake/SPIRV-Headers/SPIRV-HeadersConfig.cmake ]
}

gpu_build=false
step "GPU build (Vulkan)"
if ! has_nvidia_gpu; then
  echo "No NVIDIA GPU found. Skipping: voice notes will run on the CPU."
elif ! has_vulkan_tools; then
  echo "An NVIDIA GPU is here, but the Vulkan build tools aren't. To use the GPU, run:"
  echo "  sudo apt install libvulkan-dev glslc spirv-headers"
  echo "then run this script again. Continuing with the CPU only."
else
  build_whisper build-vulkan -DGGML_VULKAN=ON
  gpu_build=true
fi

download_model() {
  local name="$1" expected_sha1="$2"
  local file="$WHISPER_DIR/models/ggml-$name.bin"
  if [ ! -f "$file" ]; then
    sh "$WHISPER_DIR/models/download-ggml-model.sh" "$name" "$WHISPER_DIR/models" >/dev/null
  fi
  local actual_sha1
  actual_sha1="$(sha1sum "$file" | cut -d' ' -f1)"
  if [ "$actual_sha1" != "$expected_sha1" ]; then
    rm -f "$file"
    fail "ggml-$name.bin has checksum $actual_sha1, expected $expected_sha1. Deleted it: run this again to download it fresh."
  fi
  echo "ggml-$name.bin: checksum OK."
}

step "Speech models"
download_model small "$SMALL_SHA1"
if [ "$gpu_build" = true ]; then
  download_model large-v3-turbo "$LARGE_SHA1"
fi

step "Transcriber"
./build.sh

step "Done"
if [ "$gpu_build" = true ]; then
  echo "Voice notes will use large-v3-turbo on the NVIDIA GPU, and small on the CPU as a fallback."
else
  echo "Voice notes will use small on the CPU."
fi
echo "Restart the bot to pick up a new build."
