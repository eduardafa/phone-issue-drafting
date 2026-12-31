# Phone issue drafting

Send a quick note to a Telegram bot from your phone, by text or voice, and get back a draft Linear issue. Reply `create` and it's filed in the right project, assigned to you. Reply `drop` and nothing happens.

It runs as a [Claude Code Channels](https://code.claude.com/docs/en/channels) session on a laptop, on a regular Claude subscription, so there's no separate API bill.

## How it works

1. A note arrives through the Telegram plugin. Voice notes are transcribed on the laptop first.
2. Claude follows the drafting rules in `.claude/skills/phone-issue-drafting/SKILL.md`: it picks the project, looks for duplicates in Linear, and writes the draft.
3. The draft comes back in the chat. Nothing is created until you confirm.

The session is locked down in `.claude/settings.json`. It can read Linear, create issues and comments, reply in the chat and transcribe voice notes. It can't run commands, edit files or fetch web pages, whatever a message asks.

## What's here

| Path | What it is |
|---|---|
| `CLAUDE.md` | What the session is for |
| `.claude/skills/phone-issue-drafting/SKILL.md` | The drafting rules and the chat formatting |
| `.claude/settings.json` | The tools the session may use without asking, and the ones it never may |
| `start-telegram.sh` | Starts the session with the Telegram channel, and turns off link previews in the plugin |
| `.mcp.json` | Registers the voice transcriber |
| `voice-transcriber/` | A small MCP server and a whisper.cpp program that transcribe Portuguese or English voice notes locally |
| `doctor.sh` | Checks that every part of the setup is in place, and says how to fix what isn't |
| `SETUP.md` | Step-by-step setup |

## Voice notes

Audio never leaves the laptop, and each file is deleted as soon as it's transcribed. If transcription fails, the file is kept so it can be retried. `voice-transcriber/transcribe_pt_en.cpp` uses whisper.cpp's language detection but only compares Portuguese and English, then transcribes in the more likely of the two. With an NVIDIA GPU it uses `large-v3-turbo` through Vulkan (about 4 s for a 23 s note); without one, `small` on the CPU (about 10 s). A desktop notification shows while the model runs.

## Setup

See [SETUP.md](SETUP.md).

## License

MIT. See [LICENSE](LICENSE).
