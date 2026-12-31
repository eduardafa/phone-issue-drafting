import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from datetime import datetime
from pathlib import Path
from typing import NamedTuple

HOME = Path.home()
INBOX_DIR = Path(os.environ.get("TELEGRAM_INBOX_DIR", HOME / ".claude/channels/telegram/inbox")).resolve()
WHISPER_DIR = Path(os.environ.get("WHISPER_DIR", HOME / ".local/share/whisper.cpp"))
TRANSCRIBER = Path(os.environ.get("VOICE_TRANSCRIBER", Path(__file__).resolve().parent / "build/transcribe-pt-en"))
WHISPER_MODEL = Path(os.environ.get("WHISPER_MODEL", WHISPER_DIR / "models/ggml-small.bin"))
WHISPER_GPU_MODEL = Path(os.environ.get("WHISPER_GPU_MODEL", WHISPER_DIR / "models/ggml-large-v3-turbo.bin"))
MAX_AUDIO_BYTES = 20 * 1024 * 1024
THREADS = str(max(1, min(6, (os.cpu_count() or 2) - 1)))
LOG_FILE = HOME / ".local/state/phone-issue-drafting/transcriber.log"

TOOL = {
    "name": "transcribe_voice_note",
    "description": (
        "Turn a Telegram voice note into text, on this laptop. Pass the path that the Telegram "
        "download_attachment tool returned. Only files in the Telegram inbox folder are accepted. "
        "Returns the transcript, and deletes the audio file once it's transcribed."
    ),
    "inputSchema": {
        "type": "object",
        "properties": {"path": {"type": "string", "description": "Path returned by download_attachment."}},
        "required": ["path"],
    },
}


class TranscriptionError(Exception):
    pass


class Transcript(NamedTuple):
    language: str
    other_language: str
    confidence: str
    processor: str
    text: str


def notify(summary, body, replaces_id=0, expire_ms=-1):
    try:
        result = subprocess.run(
            ["gdbus", "call", "--session", "--dest", "org.freedesktop.Notifications",
             "--object-path", "/org/freedesktop/Notifications",
             "--method", "org.freedesktop.Notifications.Notify", "--",
             "Issue Drafts", str(replaces_id), "audio-input-microphone", summary, body, "[]", "{}", str(expire_ms)],
            capture_output=True, text=True, timeout=5,
        )
        match = re.search(r"uint32 (\d+)", result.stdout)
        return int(match.group(1)) if match else 0
    except (OSError, subprocess.SubprocessError):
        return 0


def log(entry):
    try:
        LOG_FILE.parent.mkdir(parents=True, exist_ok=True)
        with LOG_FILE.open("a") as log_file:
            log_file.write(f"{datetime.now():%Y-%m-%d %H:%M:%S} {' '.join(entry.split())}\n")
    except OSError:
        pass


def audio_path_inside_inbox(raw_path):
    path = Path(raw_path).resolve()
    if not path.is_relative_to(INBOX_DIR):
        raise TranscriptionError(f"Only files in {INBOX_DIR} can be transcribed.")
    if not path.is_file():
        raise TranscriptionError(f"No file at {path}.")
    if path.stat().st_size > MAX_AUDIO_BYTES:
        raise TranscriptionError("The voice note is larger than 20 MB.")
    return path


def run(command, timeout):
    try:
        return subprocess.run(command, capture_output=True, text=True, timeout=timeout, check=True)
    except subprocess.TimeoutExpired:
        raise TranscriptionError(f"{Path(command[0]).name} took longer than {timeout} seconds.")
    except subprocess.CalledProcessError as error:
        raise TranscriptionError(f"{Path(command[0]).name} failed: {error.stderr.strip()[-500:]}")


def transcribe(raw_path):
    audio = audio_path_inside_inbox(raw_path)
    ffmpeg = shutil.which("ffmpeg")
    if not ffmpeg:
        raise TranscriptionError("ffmpeg is not installed. Run: sudo apt install ffmpeg")
    if not WHISPER_MODEL.is_file():
        raise TranscriptionError(f"The speech model is missing: {WHISPER_MODEL}.")
    if not TRANSCRIBER.is_file():
        raise TranscriptionError("The transcriber isn't built. Run voice-transcriber/build.sh.")
    with tempfile.TemporaryDirectory() as work_dir:
        samples = Path(work_dir) / "note.f32"
        run([ffmpeg, "-nostdin", "-loglevel", "error", "-i", str(audio), "-ar", "16000", "-ac", "1",
             "-f", "f32le", str(samples)], timeout=60)
        gpu_model = WHISPER_GPU_MODEL if WHISPER_GPU_MODEL.is_file() else WHISPER_MODEL
        result = run([str(TRANSCRIBER), str(gpu_model), str(WHISPER_MODEL), str(samples), THREADS], timeout=180)
    language, _, transcript = result.stdout.partition("\n")
    transcript = " ".join(transcript.split())
    if not transcript:
        raise TranscriptionError("No speech was found in the voice note.")
    code, confidence, processor = language.split()
    language_name, other_name = ("Portuguese", "English") if code == "pt" else ("English", "Portuguese")
    audio.unlink(missing_ok=True)
    return Transcript(language_name, other_name, confidence, processor.upper(), transcript)


def transcribe_with_status(raw_path):
    started = time.monotonic()
    notification = notify("🎙️ Transcribing voice note", "The speech model is running on this laptop.", expire_ms=0)
    try:
        transcript = transcribe(raw_path)
    except TranscriptionError as error:
        seconds = time.monotonic() - started
        notify("❌ Voice note not transcribed", str(error), replaces_id=notification)
        log(f"failed after {seconds:.1f} s: {error}")
        raise
    seconds = time.monotonic() - started
    notify("✅ Voice note transcribed", f"{transcript.language}, in {seconds:.0f} s on the {transcript.processor}", replaces_id=notification)
    log(f"transcribed {transcript.language} ({transcript.confidence}%) in {seconds:.1f} s on the {transcript.processor}, audio deleted")
    return (f"Language: {transcript.language} ({transcript.confidence}% against {transcript.other_language})"
            f"\n\n{transcript.text}")


def tool_result(text, is_error=False):
    return {"content": [{"type": "text", "text": text}], "isError": is_error}


def handle(message):
    method = message.get("method")
    params = message.get("params") or {}
    if method == "initialize":
        return {
            "protocolVersion": params.get("protocolVersion", "2025-06-18"),
            "capabilities": {"tools": {}},
            "serverInfo": {"name": "voice-transcriber", "version": "1.0.0"},
        }
    if method == "ping":
        return {}
    if method == "tools/list":
        return {"tools": [TOOL]}
    if method == "tools/call":
        if params.get("name") != TOOL["name"]:
            return tool_result(f"Unknown tool: {params.get('name')}", is_error=True)
        try:
            return tool_result(transcribe_with_status((params.get("arguments") or {}).get("path", "")))
        except TranscriptionError as error:
            return tool_result(str(error), is_error=True)
    raise LookupError(method)


def main():
    for line in sys.stdin:
        if not line.strip():
            continue
        try:
            message = json.loads(line)
        except json.JSONDecodeError:
            continue
        if "id" not in message:
            continue
        try:
            reply = {"jsonrpc": "2.0", "id": message["id"], "result": handle(message)}
        except LookupError as error:
            reply = {"jsonrpc": "2.0", "id": message["id"],
                     "error": {"code": -32601, "message": f"Method not found: {error}"}}
        sys.stdout.write(json.dumps(reply) + "\n")
        sys.stdout.flush()


if __name__ == "__main__":
    main()
