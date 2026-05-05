---
name: youtube
description: Downloads a YouTube video's transcript using the youtube-transcript-api Python library and saves it under the project's youtube/ folder so Claude can read the contents. Use this whenever the user types /youtube <url>, OR asks Claude to watch, review, summarize, analyze, transcribe, or "check out" a YouTube video and includes a link (youtube.com/watch, youtu.be, youtube.com/shorts, embed, live) — even if the user never says the word "transcript". This is how Claude "watches" YouTube videos in this project.
---

# YouTube transcript downloader

Downloads a YouTube video's captions via the `youtube-transcript-api` Python library and saves them under `youtube/` in the project root. After saving, read the file — that's how you actually consume the video's content and answer the user.

## When to run

Trigger on either of these:

- The user types `/youtube <url>`.
- The user asks you to watch / review / summarize / analyze / transcribe / "take a look at" a YouTube video and includes a link. Any of these URL shapes count:
  - `https://www.youtube.com/watch?v=<id>`
  - `https://youtu.be/<id>`
  - `https://www.youtube.com/shorts/<id>`
  - `https://www.youtube.com/embed/<id>` / `/live/<id>`

You don't need the user to explicitly say "transcript" — downloading captions **is** how you watch. If they sent only a bare link with no instruction, ask what they want done with the video before running, unless earlier context makes the intent obvious.

## How to run

From the project root:

```bash
python .claude/skills/youtube/scripts/download_transcript.py "<url>"
```

The script:
- Accepts any common YouTube URL shape or a bare 11-char video ID.
- Writes `youtube/<video_id>.txt` with a header line and one line per caption snippet, each prefixed with its start time in seconds.
- Prints the saved path to stdout. Read that file afterwards so you can actually use the content.

Optional second arg overrides the output directory; leave it off so the default `youtube/` folder (relative to wherever you run the script — normally the project root) is used.

## Dependencies

Requires `youtube-transcript-api` (already installed in this environment). If a run fails with `ModuleNotFoundError: youtube_transcript_api`, install it with:

```bash
python -m pip install youtube-transcript-api
```

## When things fail

Surface the error clearly — don't retry in a loop.

- **`TranscriptsDisabled` / `NoTranscriptFound`**: the video has no captions at all. Tell the user. Transcribing the audio with Whisper or an ASR service is a separate, heavier path — only go there if they explicitly ask.
- **`IpBlocked` / network errors from YouTube**: YouTube blocks many cloud/datacenter IPs. Retrying won't help; the fix is a residential proxy.
- **Private / age-restricted / member-only**: the transcript isn't retrievable. Tell the user.

The user needs to know when a transcript is unavailable so they can decide what to do next; silently failing over to a different approach is worse than an honest error.
