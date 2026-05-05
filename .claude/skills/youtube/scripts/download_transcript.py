#!/usr/bin/env python3
"""Download a YouTube transcript and save it under youtube/ in the project root.

Usage:
    python download_transcript.py <url-or-video-id> [output_dir]

Output:
    Writes <output_dir>/<video_id>.txt and prints the saved path to stdout.
"""
import re
import sys
from pathlib import Path
from urllib.parse import urlparse, parse_qs

from youtube_transcript_api import YouTubeTranscriptApi


def extract_video_id(s: str) -> str:
    if re.fullmatch(r"[A-Za-z0-9_-]{11}", s):
        return s
    parsed = urlparse(s if "://" in s else f"https://{s}")
    host = parsed.netloc.lower()
    if host.startswith("www."):
        host = host[4:]
    if host == "youtu.be":
        vid = parsed.path.lstrip("/").split("/")[0]
        if vid:
            return vid
    if "youtube.com" in host or "youtube-nocookie.com" in host:
        qs = parse_qs(parsed.query)
        if "v" in qs and qs["v"]:
            return qs["v"][0]
        parts = [p for p in parsed.path.split("/") if p]
        if len(parts) >= 2 and parts[0] in {"shorts", "embed", "live", "v"}:
            return parts[1]
    raise ValueError(f"Could not extract a YouTube video ID from: {s!r}")


def main() -> int:
    if len(sys.argv) < 2:
        print("usage: download_transcript.py <url-or-id> [output_dir]", file=sys.stderr)
        return 2

    src = sys.argv[1]
    out_dir = Path(sys.argv[2]) if len(sys.argv) > 2 else Path("youtube")
    out_dir.mkdir(parents=True, exist_ok=True)

    video_id = extract_video_id(src)
    api = YouTubeTranscriptApi()
    transcript = api.fetch(video_id, languages=["en", "en-US", "en-GB"])

    out_path = out_dir / f"{video_id}.txt"
    with out_path.open("w", encoding="utf-8") as f:
        f.write(f"# https://www.youtube.com/watch?v={video_id}\n")
        f.write(f"# language: {transcript.language_code}\n\n")
        for snippet in transcript:
            f.write(f"[{snippet.start:>8.2f}s] {snippet.text}\n")

    print(str(out_path))
    return 0


if __name__ == "__main__":
    sys.exit(main())
