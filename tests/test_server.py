import importlib.util
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

SERVER = Path(__file__).resolve().parents[1] / "voice-transcriber" / "server.py"
TRANSCRIPT = "Sobre o meu site pessoal"

FAKE_FFMPEG = """#!/bin/sh
for last; do :; done
printf 'samples' > "$last"
"""

FAKE_TRANSCRIBER = f"""#!/bin/sh
if [ -n "$FAKE_TRANSCRIBER_FAILS" ]; then
  echo "model exploded" >&2
  exit 1
fi
printf 'pt 97 gpu\\n {TRANSCRIPT}\\n'
"""


def write_executable(path, content):
    path.write_text(content)
    path.chmod(0o755)


class ServerTestCase(unittest.TestCase):
    def setUp(self):
        self.root = Path(tempfile.mkdtemp())
        self.inbox = self.root / "inbox"
        self.inbox.mkdir()
        fake_bin = self.root / "bin"
        fake_bin.mkdir()
        write_executable(fake_bin / "ffmpeg", FAKE_FFMPEG)
        write_executable(fake_bin / "transcribe-pt-en", FAKE_TRANSCRIBER)
        models = self.root / "models"
        models.mkdir()
        (models / "small.bin").write_text("model")
        (models / "large.bin").write_text("model")
        self.env = {
            "HOME": str(self.root),
            "PATH": f"{fake_bin}:{os.environ['PATH']}",
            "TELEGRAM_INBOX_DIR": str(self.inbox),
            "WHISPER_MODEL": str(models / "small.bin"),
            "WHISPER_GPU_MODEL": str(models / "large.bin"),
            "VOICE_TRANSCRIBER": str(fake_bin / "transcribe-pt-en"),
        }
        patched_env = mock.patch.dict(os.environ, self.env)
        patched_env.start()
        self.addCleanup(patched_env.stop)
        self.server = self.load_server()
        silent_notifications = mock.patch.object(self.server, "notify", return_value=0)
        self.notify = silent_notifications.start()
        self.addCleanup(silent_notifications.stop)

    def load_server(self):
        spec = importlib.util.spec_from_file_location("server_under_test", SERVER)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        return module

    def voice_note(self, name="note.oga", size=None):
        path = self.inbox / name
        path.write_bytes(b"OggS")
        if size is not None:
            with path.open("r+b") as audio:
                audio.truncate(size)
        return path

    def call_tool(self, path):
        return self.server.handle({
            "method": "tools/call",
            "params": {"name": "transcribe_voice_note", "arguments": {"path": str(path)}},
        })


class ProtocolTests(ServerTestCase):
    def test_initialize_echoes_the_protocol_version(self):
        result = self.server.handle({"method": "initialize", "params": {"protocolVersion": "2025-06-18"}})
        self.assertEqual(result["protocolVersion"], "2025-06-18")
        self.assertIn("tools", result["capabilities"])

    def test_lists_only_the_transcribe_tool(self):
        tools = self.server.handle({"method": "tools/list"})["tools"]
        self.assertEqual([tool["name"] for tool in tools], ["transcribe_voice_note"])

    def test_unknown_tool_is_an_error(self):
        result = self.server.handle({"method": "tools/call", "params": {"name": "run_shell", "arguments": {}}})
        self.assertTrue(result["isError"])

    def test_stdio_answers_requests_and_ignores_notifications(self):
        requests = "\n".join(json.dumps(message) for message in [
            {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {}},
            {"jsonrpc": "2.0", "method": "notifications/initialized"},
            {"jsonrpc": "2.0", "id": 2, "method": "bogus"},
        ]) + "\nnot json\n"
        output = subprocess.run([sys.executable, "-I", str(SERVER)], input=requests, capture_output=True,
                                text=True, timeout=10, env={**os.environ, **self.env}, check=True).stdout
        replies = [json.loads(line) for line in output.splitlines()]
        self.assertEqual([reply["id"] for reply in replies], [1, 2])
        self.assertEqual(replies[1]["error"]["code"], -32601)


class InboxTests(ServerTestCase):
    def test_refuses_a_file_outside_the_inbox(self):
        outside = self.root / "secret.txt"
        outside.write_text("secret")
        result = self.call_tool(outside)
        self.assertTrue(result["isError"])
        self.assertIn("Only files in", result["content"][0]["text"])
        self.assertTrue(outside.exists())

    def test_refuses_a_link_in_the_inbox_that_points_outside(self):
        outside = self.root / "secret.txt"
        outside.write_text("secret")
        (self.inbox / "note.oga").symlink_to(outside)
        result = self.call_tool(self.inbox / "note.oga")
        self.assertTrue(result["isError"])
        self.assertTrue(outside.exists())

    def test_refuses_a_path_that_climbs_out_of_the_inbox(self):
        outside = self.root / "secret.txt"
        outside.write_text("secret")
        result = self.call_tool(self.inbox / ".." / "secret.txt")
        self.assertTrue(result["isError"])

    def test_refuses_audio_over_20_mb(self):
        result = self.call_tool(self.voice_note(size=21 * 1024 * 1024))
        self.assertTrue(result["isError"])
        self.assertIn("20 MB", result["content"][0]["text"])


class TranscriptionTests(ServerTestCase):
    def test_returns_the_language_and_the_transcript(self):
        result = self.call_tool(self.voice_note())
        self.assertFalse(result["isError"])
        self.assertEqual(result["content"][0]["text"],
                         f"Language: Portuguese (97% against English)\n\n{TRANSCRIPT}")

    def test_deletes_the_audio_after_a_success(self):
        note = self.voice_note()
        self.call_tool(note)
        self.assertFalse(note.exists())

    def test_keeps_the_audio_when_transcription_fails(self):
        note = self.voice_note()
        with mock.patch.dict(os.environ, {"FAKE_TRANSCRIBER_FAILS": "1"}):
            result = self.call_tool(note)
        self.assertTrue(result["isError"])
        self.assertIn("model exploded", result["content"][0]["text"])
        self.assertTrue(note.exists())

    def test_logs_the_run_without_the_transcript(self):
        self.call_tool(self.voice_note())
        log = (self.root / ".local/state/phone-issue-drafting/transcriber.log").read_text()
        self.assertIn("transcribed Portuguese (97%)", log)
        self.assertIn("on the GPU, audio deleted", log)
        self.assertNotIn(TRANSCRIPT, log)

    def test_updates_the_same_notification_when_done(self):
        self.notify.return_value = 41
        self.call_tool(self.voice_note())
        last_call = self.notify.call_args_list[-1]
        self.assertEqual(last_call.args[0], "✅ Voice note transcribed")
        self.assertIn("on the GPU", last_call.args[1])
        self.assertEqual(last_call.kwargs["replaces_id"], 41)


class NotificationCommandTests(unittest.TestCase):
    def test_passes_the_arguments_after_double_dash(self):
        spec = importlib.util.spec_from_file_location("server_for_notify", SERVER)
        server = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(server)
        finished = subprocess.CompletedProcess([], 0, stdout="(uint32 7,)\n", stderr="")
        with mock.patch.object(server.subprocess, "run", return_value=finished) as run:
            notification_id = server.notify("✅ Voice note transcribed", "Portuguese", replaces_id=7)
        command = run.call_args.args[0]
        self.assertEqual(notification_id, 7)
        self.assertIn("--", command)
        self.assertLess(command.index("--"), command.index("-1"))


if __name__ == "__main__":
    unittest.main()
