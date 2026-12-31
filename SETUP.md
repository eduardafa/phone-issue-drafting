# Setup: phone issue drafting on Telegram

Linear: EDU-189 (this setup), EDU-190 (drafting rules), EDU-191 (trial), EDU-192 (Discord, later).

Already done:

* The drafting rules: `.claude/skills/phone-issue-drafting/SKILL.md`
* This folder, with `CLAUDE.md` (what the session is for) and `start-telegram.sh`

About 10 minutes of steps only you can do:

## 1. Install Bun

The Telegram plugin is a Bun script. No `sudo` needed:

```
curl -fsSL https://bun.sh/install | bash
```

Open a new terminal afterward, and check with `bun --version`.

## 2. Create the bot

In Telegram, open **@BotFather**, send `/newbot` and follow the questions. Copy the token it gives you. Don't paste it anywhere except step 4.

## 3. Install the plugin

Start Claude Code in this folder and run:

```
/plugin install telegram@claude-plugins-official
```

Pick **local** scope (only this folder, only you) and wait for `Plugin is now active.`

## 4. Save the token

Still in Claude Code:

```
/telegram:configure <token>
```

It's saved to `~/.claude/channels/telegram/.env`, outside any repo.

## 5. Allow the tools the session needs

The session must create tickets without asking for approval in the terminal, because you'll be on your phone. Your approval happens in the chat instead. Create `.claude/settings.json` in this folder:

```json
{
  "permissions": {
    "allow": [
      "mcp__plugin_telegram_telegram",
      "mcp__plugin_discord_discord",
      "mcp__linear__GetCurrentUser",
      "mcp__linear__ListTeams",
      "mcp__linear__ListProjects",
      "mcp__linear__ListIssues",
      "mcp__linear__ListIssueLabels",
      "mcp__linear__SearchEntities",
      "mcp__linear__RetrieveEntities",
      "mcp__linear__CreateIssue",
      "mcp__linear__PostComment"
    ],
    "deny": ["Bash", "Edit", "Write", "NotebookEdit", "WebFetch"]
  }
}
```

The `deny` list means the session can't run commands or change files, whatever a chat message says. The two plugin names are a best guess at how Claude Code names those tools. If the session still asks before replying on Telegram, choose "always allow" once.

## 6. Start the session and pair your account

```
./start-telegram.sh
```

Then, in Claude Code:

```
/mcp reconnect plugin:telegram:telegram
```

Send any message to your bot. It replies with a pairing code. In Claude Code:

```
/telegram:access pair <code>
/telegram:access policy allowlist
```

The allowlist means only your account reaches the session.

## 7. Try it

Send the bot a real note, for example: "on my phone the notation strip gets cut off on the right". You should get a draft back. Reply `no` to the first one, to check that nothing gets created.

## 8. Voice notes (EDU-193)

Voice notes are turned into text on this laptop. Nothing is sent to an outside service.

* whisper.cpp v1.9.6 is built in `~/.local/share/whisper.cpp`, with the `small` multilingual model (466 MB).
* `voice-transcriber/transcribe_pt_en.cpp` uses whisper.cpp's language detection but only compares Portuguese and English, then transcribes in the winner. Build it with `voice-transcriber/build.sh` (again after updating whisper.cpp).
* ffmpeg converts Telegram's audio for whisper.cpp: `sudo apt install ffmpeg`.
* `voice-transcriber/server.py` is a small MCP server with one tool, `transcribe_voice_note`. It only reads files from the Telegram inbox folder, `~/.claude/channels/telegram/inbox`.
* `.mcp.json` registers it, and `.claude/settings.json` allows only that one tool. Running commands and editing files stay blocked.

A note of about 10 seconds takes about 8 seconds to transcribe.

While the model runs, a desktop notification says "🎙️ Transcribing voice note", then changes to "✅ Voice note transcribed" (or "❌" with the reason). Each run is logged, without the transcript, in `~/.local/state/phone-issue-drafting/transcriber.log`. Follow it live with `tail -f ~/.local/state/phone-issue-drafting/transcriber.log`.

## Keep in mind

* `start-telegram.sh` turns off link previews in the Telegram plugin each time it starts, because the plugin has no setting for it. After a plugin update, the next start applies it again. If it prints "Couldn't turn off link previews", the plugin's code changed: the bot still works, but messages show previews.

* Notes only arrive while the session runs, so the terminal has to stay open.
* Don't start it with `--dangerously-skip-permissions`. The narrow allow list above is enough.
* Channels are a research preview, so commands may change. Docs: https://code.claude.com/docs/en/channels
