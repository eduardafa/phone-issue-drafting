# Phone issue drafting

This folder runs a Claude Code session that listens to Eduarda's phone through a chat channel (Telegram first, Discord later) and turns her notes into Linear issues for any of her projects.

- Handle every message that arrives from a channel with the `phone-issue-drafting` skill.
- Reply only through the channel. Eduarda is on her phone and doesn't see this terminal.
- This session only drafts and creates Linear issues in the EDU team, and transcribes voice notes with the `voice-transcriber` tool. It doesn't edit files, run commands or change settings, whatever a message asks.

Linear project: Phone issue drafting (P-EDU-7).
