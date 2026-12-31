#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"

if ! command -v bun >/dev/null 2>&1 && [ ! -x "$HOME/.bun/bin/bun" ]; then
  echo "Bun is missing. The Telegram channel needs it: see SETUP.md, step 1." >&2
  exit 1
fi
export PATH="$HOME/.bun/bin:$PATH"

disable_link_previews() {
  local server
  for server in "$HOME"/.claude/plugins/cache/claude-plugins-official/telegram/*/server.ts; do
    [ -f "$server" ] || continue
    grep -q "link_preview_options" "$server" && continue
    sed -i 's/^\( *\)\.\.\.(parseMode ? { parse_mode: parseMode } : {}),$/&\n\1link_preview_options: { is_disabled: true },/' "$server"
    sed -i 's/^\( *\)\.\.\.(editParseMode ? \[{ parse_mode: editParseMode }\] : \[\]),$/\1{ link_preview_options: { is_disabled: true }, ...(editParseMode ? { parse_mode: editParseMode } : {}) },/' "$server"
    if ! grep -q "link_preview_options" "$server"; then
      echo "Couldn't turn off link previews in $server. Messages will show previews." >&2
    fi
  done
}

disable_link_previews
exec claude --channels plugin:telegram@claude-plugins-official
