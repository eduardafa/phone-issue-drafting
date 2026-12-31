# Setup

From a fresh laptop to a working bot. Linux (tested on Pop!_OS with COSMIC). About 30 minutes in total, most of it waiting for builds and downloads.

| Step | Rough time |
|---|---|
| 1–2. Clone, install Bun | 2 min |
| 3–5. ffmpeg, whisper.cpp (CPU and GPU builds), models, transcriber | 15 min, mostly building and downloading |
| 6–8. Bot, plugin, token | 5 min |
| 9–10. Start, pair, test | 5 min |

## Before you start

* **Claude Code**, signed in with a Claude subscription (Pro, Max or Ultra). Channels runs on the subscription, so there's no API bill.
* **Linear's MCP server** added to Claude Code for your user, and signed in:

  ```
  claude mcp add --transport http --scope user linear https://mcp.linear.app/mcp
  ```

  Then run `/mcp` inside Claude Code and sign in to Linear.
* **Telegram** on your phone.
* Build tools: `git`, `cmake`, `make`, `g++`, and Python 3.9 or newer.

## 1. Clone the repo

```
git clone git@github.com:eduardafa/phone-issue-drafting.git ~/Documents/github/personal-projects/phone-issue-drafting
cd ~/Documents/github/personal-projects/phone-issue-drafting
```

`.mcp.json` expects the repo at that path. If you clone it elsewhere, change the path in `.mcp.json`.

## 2. Install Bun

The Telegram plugin runs on Bun. No `sudo` needed:

```
curl -fsSL https://bun.sh/install | bash
```

Open a new terminal and check with `bun --version`.

## 3. Install ffmpeg

It converts Telegram's voice notes (Ogg/Opus) for the speech model. It needs your password, so run it in your own terminal:

```
sudo apt install ffmpeg
```

## 4. Build whisper.cpp and download the speech models

```
git clone --depth 1 --branch v1.9.6 https://github.com/ggml-org/whisper.cpp.git ~/.local/share/whisper.cpp
cd ~/.local/share/whisper.cpp
cmake -B build -DCMAKE_BUILD_TYPE=Release -DWHISPER_BUILD_TESTS=OFF
cmake --build build -j 6 --config Release --target whisper-cli
sh ./models/download-ggml-model.sh small
sha1sum models/ggml-small.bin
```

The checksum must be `55356645c2b361a969dfd0ef2c5a50d530afd8d5`, as listed in whisper.cpp's `models/README.md`. The model is 466 MiB and multilingual. This CPU build and `small` are the fallback when the GPU isn't available.

Optional check, about 8 seconds:

```
./build/bin/whisper-cli -m models/ggml-small.bin -f samples/jfk.wav -nt
```

### With an NVIDIA GPU (recommended)

On a GeForce GTX 1650, `small` runs about 6 times faster and `large-v3-turbo` about 12 times faster than on the CPU, which makes the larger, more accurate model practical. It uses Vulkan, which the NVIDIA driver already supports, so CUDA isn't needed. Install the build tools for it (needs your password):

```
sudo apt install libvulkan-dev glslc spirv-headers
```

Then build a second copy next to the CPU one, and download the larger model:

```
cd ~/.local/share/whisper.cpp
cmake -B build-vulkan -DCMAKE_BUILD_TYPE=Release -DWHISPER_BUILD_TESTS=OFF -DGGML_VULKAN=ON
cmake --build build-vulkan -j 6 --config Release --target whisper-cli
sh ./models/download-ggml-model.sh large-v3-turbo
sha1sum models/ggml-large-v3-turbo.bin
```

The checksum must be `4af2b29d7ec73d781377bfd1758ca957a807e941`. The model is 1.5 GiB.

To check that the NVIDIA GPU is found (Vulkan lists the Intel graphics first; the transcriber picks the NVIDIA one by name):

```
./build-vulkan/bin/whisper-cli -m models/ggml-small.bin -f samples/jfk.wav -nt 2>&1 | grep "ggml_vulkan: [0-9]"
```

## 5. Build the transcriber

Back in the repo:

```
cd ~/Documents/github/personal-projects/phone-issue-drafting
./voice-transcriber/build.sh
```

It builds `voice-transcriber/build/transcribe-pt-en`, which detects Portuguese or English and transcribes in that language. It builds against the GPU copy when there is one, then does one warm-up run: the NVIDIA driver compiles its shaders on the first run of a new build (about 13 s) and caches them, so a real voice note never waits for that.

Run it again after updating whisper.cpp.

## 6. Create the Telegram bot

1. In Telegram, search for **BotFather** (the one with the blue checkmark) and tap **Start**.
2. Send `/newbot`.
3. Name: `Issue Drafts`. Username: anything unique ending in `bot`.
4. Copy the token it sends. It's a password: only paste it in step 8.

## 7. Install the Telegram plugin

In the repo folder, start Claude Code and install the plugin:

```
claude
/plugin install telegram@claude-plugins-official
```

Pick **local** scope, so only this folder loads it, and wait for `Plugin is now active.`

## 8. Save the token

Still in that session:

```
/telegram:configure <token>
```

It's saved to `~/.claude/channels/telegram/.env`, outside the repo. Then `/exit`.

## 9. Start the bot and pair your account

```
./start-telegram.sh
```

The script adds Bun to the PATH, turns off link previews in the plugin, and starts Claude Code with the Telegram channel.

1. Type `/mcp` and check that **telegram**, **linear** and **voice-transcriber** are connected. If telegram isn't, run `/mcp reconnect plugin:telegram:telegram`.
2. Send any message to your bot. It replies with a 6-character code.
3. In Claude Code:

   ```
   /telegram:access pair <code>
   /telegram:access policy allowlist
   ```

   The allowlist means only your account reaches the bot.

Keep this terminal open. It is the bot.

## 10. Test it

1. **Text note:** send `drums: on my phone the notation strip gets cut off on the right`. A draft should arrive shortly. Reply `drop`, and check that nothing was created in Linear.
2. **Voice note:** in the bot chat, with the message box empty, tap the camera icon at the bottom right once to switch to the 🎤, then hold it and speak. The bot reacts with 👀, a desktop notification shows "🎙️ Transcribing voice note", and the draft shows the transcript as *Original note (voice)*. A 40-second note takes a few seconds on the GPU, or about 15 seconds on the CPU.
3. **Create:** send a note you actually want tracked, and reply `create`. The bot answers with a link to the new issue, assigned to you.

If the terminal asks for permission at any step, the allow list in `.claude/settings.json` is missing a tool. Approve it once, then add the tool's name to the list, so the bot doesn't stall when you're away.

## Check everything

```
./doctor.sh
```

It checks every part in about 3 seconds: the tools, whisper.cpp and its builds, the models and their checksums, the transcriber, the Telegram plugin, the token, the allowlist, Linear, the permissions, and whether the bot is running. Each problem comes with a fix to try. It never prints the token or your Telegram ID. Run it after an update, or whenever the bot misbehaves.

## How it's locked down

`.claude/settings.json` allows only what the bot needs: the Telegram plugin, reading Linear, creating issues and comments, and the voice transcriber. It always denies running commands, editing files and fetching web pages, whatever a message says. Never start it with `--dangerously-skip-permissions`.

## Voice notes

* Audio never leaves the laptop.
* The transcriber only reads files from `~/.claude/channels/telegram/inbox`, up to 20 MB.
* Each run is logged, without the transcript, in `~/.local/state/phone-issue-drafting/transcriber.log`. To watch it live: `tail -f ~/.local/state/phone-issue-drafting/transcriber.log`.
* With the NVIDIA GPU, notes use `large-v3-turbo`: about 4 s for a 23 s note. Without it, they use `small` on the CPU: about 10 s. The notification and the log say which one ran.
* To use other models, set `WHISPER_GPU_MODEL` and `WHISPER_MODEL` (the CPU one) to their paths in `.mcp.json`, under `"env"`.

## Troubleshooting

| What you see | Why, and what to do |
|---|---|
| Anything not working | Run `./doctor.sh` first: it usually names the missing part. |
| The bot doesn't reply | The terminal isn't running, or it's waiting for a permission prompt. Check the terminal. |
| A 👎 or 👍 reaction does nothing | The plugin doesn't receive reactions. Send the emoji or a word as a message. |
| Only a camera icon, no 🎤 | Tap the camera once to switch modes. |
| "Couldn't turn off link previews" at start | A plugin update changed its code. The bot works, but messages show previews. |
| "The transcriber isn't built" | Run `./voice-transcriber/build.sh`. |
| "ffmpeg is not installed" | `sudo apt install ffmpeg`. |
| The notification says "on the CPU" | The NVIDIA GPU wasn't found, for example in integrated graphics mode. Notes still work, just slower. |

## Keep in mind

* Notes only arrive while the bot's terminal is open.
* Channels is a research preview, so commands may change. Docs: https://code.claude.com/docs/en/channels
