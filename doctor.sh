#!/usr/bin/env bash
set -uo pipefail
cd "$(dirname "$0")" || exit 1

WHISPER_VERSION="v1.9.6"
WHISPER_DIR="${WHISPER_DIR:-$HOME/.local/share/whisper.cpp}"
TELEGRAM_DIR="${TELEGRAM_STATE_DIR:-$HOME/.claude/channels/telegram}"
PLUGIN_CACHE="$HOME/.claude/plugins/cache/claude-plugins-official/telegram"
TRANSCRIBER="voice-transcriber/build/transcribe-pt-en"
LOG_FILE="$HOME/.local/state/phone-issue-drafting/transcriber.log"
SMALL_SHA1="55356645c2b361a969dfd0ef2c5a50d530afd8d5"
LARGE_SHA1="4af2b29d7ec73d781377bfd1758ca957a807e941"

problems=0
ok() { printf '✅ %s\n' "$1"; }
problem() { printf '❌ %s\n   → %s\n' "$1" "$2"; problems=$((problems + 1)); }
heads_up() { printf '⚠️  %s\n   → %s\n' "$1" "$2"; }
section() { printf '\n%s\n' "$1"; }
json_query() { python3 -I -c "import json, sys; data = json.load(open(sys.argv[1])); print($2)" "$1" 2>/dev/null; }

section "Tools"
if command -v claude >/dev/null 2>&1; then
  ok "Claude Code $(claude --version 2>/dev/null | cut -d' ' -f1)"
else
  problem "Claude Code is missing" "Install it: https://code.claude.com"
fi
if command -v bun >/dev/null 2>&1 || [ -x "$HOME/.bun/bin/bun" ]; then
  ok "Bun $(PATH="$HOME/.bun/bin:$PATH" bun --version)"
else
  problem "Bun is missing" "curl -fsSL https://bun.sh/install | bash"
fi
if command -v ffmpeg >/dev/null 2>&1; then
  ok "ffmpeg"
else
  problem "ffmpeg is missing" "sudo apt install ffmpeg"
fi
if python3 -c 'import sys; sys.exit(sys.version_info < (3, 9))' 2>/dev/null; then
  ok "Python $(python3 -c 'import platform; print(platform.python_version())')"
else
  problem "Python 3.9 or newer is missing" "sudo apt install python3"
fi

section "Speech to text"
if [ -d "$WHISPER_DIR/.git" ]; then
  version="$(git -C "$WHISPER_DIR" describe --tags --exact-match 2>/dev/null || echo unknown)"
  if [ "$version" = "$WHISPER_VERSION" ]; then
    ok "whisper.cpp $version"
  else
    problem "whisper.cpp is at $version, not $WHISPER_VERSION" "./voice-transcriber/install-whisper.sh"
  fi
else
  problem "whisper.cpp isn't installed" "./voice-transcriber/install-whisper.sh"
fi
if [ -f "$WHISPER_DIR/build/bin/libwhisper.so" ]; then
  ok "CPU build"
else
  problem "The CPU build is missing" "./voice-transcriber/install-whisper.sh"
fi

nvidia_gpu=false
if command -v nvidia-smi >/dev/null 2>&1 && nvidia-smi -L >/dev/null 2>&1; then
  nvidia_gpu=true
  ok "NVIDIA GPU: $(nvidia-smi --query-gpu=name --format=csv,noheader | head -1)"
  if [ -f "$WHISPER_DIR/build-vulkan/bin/libwhisper.so" ]; then
    ok "GPU build (Vulkan)"
  else
    heads_up "No GPU build, so voice notes run on the CPU" "sudo apt install libvulkan-dev glslc spirv-headers, then ./voice-transcriber/install-whisper.sh"
  fi
else
  heads_up "No NVIDIA GPU found, so voice notes run on the CPU" "Fine as is. With an NVIDIA GPU, check the graphics mode isn't set to integrated."
fi

check_model() {
  local name="$1" expected_sha1="$2" file="$WHISPER_DIR/models/ggml-$1.bin"
  if [ ! -f "$file" ]; then
    problem "Model $name is missing" "./voice-transcriber/install-whisper.sh"
  elif [ "$(sha1sum "$file" | cut -d' ' -f1)" != "$expected_sha1" ]; then
    problem "Model $name doesn't match its checksum" "rm $file, then ./voice-transcriber/install-whisper.sh"
  else
    ok "Model $name (checksum OK)"
  fi
}
check_model small "$SMALL_SHA1"
if [ -f "$WHISPER_DIR/build-vulkan/bin/libwhisper.so" ]; then
  check_model large-v3-turbo "$LARGE_SHA1"
fi

if [ ! -x "$TRANSCRIBER" ]; then
  problem "The transcriber isn't built" "./voice-transcriber/build.sh"
else
  linked="$(ldd "$TRANSCRIBER" 2>/dev/null | grep -o "$WHISPER_DIR/[^/]*/bin/libwhisper.so[^ ]*" | head -1)"
  if [ -z "$linked" ]; then
    problem "The transcriber can't find whisper's library" "./voice-transcriber/build.sh"
  elif [ "$TRANSCRIBER" -ot voice-transcriber/transcribe_pt_en.cpp ]; then
    problem "The transcriber is older than its source" "./voice-transcriber/build.sh, then restart the bot"
  elif [ "$nvidia_gpu" = true ] && [ -f "$WHISPER_DIR/build-vulkan/bin/libwhisper.so" ] && [[ "$linked" != *build-vulkan* ]]; then
    heads_up "The transcriber is built for the CPU, though a GPU build exists" "./voice-transcriber/build.sh, then restart the bot"
  else
    if [[ "$linked" == *build-vulkan* ]]; then
      ok "Transcriber (GPU build)"
    else
      ok "Transcriber (CPU build)"
    fi
  fi
fi

section "Telegram"
if [ "$(json_query .claude/settings.local.json "data.get('enabledPlugins', {}).get('telegram@claude-plugins-official')")" = "True" ]; then
  ok "Plugin enabled for this folder"
else
  problem "The Telegram plugin isn't enabled here" "In Claude Code in this folder: /plugin install telegram@claude-plugins-official (local scope)"
fi
latest_plugin="$(find "$PLUGIN_CACHE" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sort -V | tail -1)"
if [ -z "$latest_plugin" ]; then
  problem "The Telegram plugin isn't downloaded" "/plugin install telegram@claude-plugins-official"
elif grep -q "link_preview_options" "$latest_plugin/server.ts" 2>/dev/null; then
  ok "Plugin $(basename "$latest_plugin"), link previews off"
else
  heads_up "Plugin $(basename "$latest_plugin") still shows link previews" "./start-telegram.sh turns them off when it starts"
fi
if grep -q '^TELEGRAM_BOT_TOKEN=.' "$TELEGRAM_DIR/.env" 2>/dev/null; then
  mode="$(stat -c %a "$TELEGRAM_DIR/.env")"
  if [ "$mode" = "600" ]; then
    ok "Bot token saved, readable only by you"
  else
    heads_up "Bot token saved, but other users can read the file (mode $mode)" "chmod 600 $TELEGRAM_DIR/.env"
  fi
else
  problem "No bot token saved" "In Claude Code in this folder: /telegram:configure <token>"
fi
policy="$(json_query "$TELEGRAM_DIR/access.json" "data.get('dmPolicy')")"
allowed="$(json_query "$TELEGRAM_DIR/access.json" "len(data.get('allowFrom', []))")"
if [ "$policy" = "allowlist" ] && [ "${allowed:-0}" -ge 1 ]; then
  ok "Allowlist on, $allowed account(s) allowed"
elif [ "${allowed:-0}" -ge 1 ]; then
  problem "Paired, but the allowlist is off (policy: ${policy:-none})" "In the bot session: /telegram:access policy allowlist"
else
  problem "No Telegram account is paired" "Message the bot, then /telegram:access pair <code> in the bot session"
fi

section "Session"
if [ "$(json_query "$HOME/.claude.json" "'linear' in data.get('mcpServers', {})")" = "True" ]; then
  ok "Linear MCP server"
else
  problem "Linear's MCP server isn't set up" "claude mcp add --transport http --scope user linear https://mcp.linear.app/mcp"
fi
denied="$(json_query .claude/settings.json "all(t in data['permissions']['deny'] for t in ('Bash', 'Edit', 'Write', 'WebFetch'))")"
if [ "$denied" = "True" ]; then
  ok "Commands, file edits and web fetches are denied"
else
  problem ".claude/settings.json doesn't deny Bash, Edit, Write and WebFetch" "Restore it from git: git checkout .claude/settings.json"
fi
bot_pid="$(pgrep -f "claude --channels plugin:telegram" | head -1)"
if [ -n "$bot_pid" ]; then
  ok "Bot running since $(ps -o lstart= -p "$bot_pid" | xargs)"
else
  heads_up "The bot isn't running" "./start-telegram.sh"
fi
if [ -f "$LOG_FILE" ]; then
  ok "Last voice note: $(tail -1 "$LOG_FILE" | cut -c1-110)"
fi

echo
if [ "$problems" -eq 0 ]; then
  echo "Everything needed is in place."
else
  echo "$problems problem(s) to fix."
  exit 1
fi
