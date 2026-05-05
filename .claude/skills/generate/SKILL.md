---
name: generate
description: Runs the local Ad Generator app (Next.js + fal.ai) to produce an image from a short prompt plus 1–2 input images. Use whenever the user types `/generate` — the expected invocation is `/generate <model> <quality> <prompt + image paths>`. The skill starts the dev server and persistent Playwright driver if they're not running, expands the user's short prompt into a high-detail prompt, POSTs it through the control channel, saves the returned image to the user's Downloads folder under a descriptive `.png` name, and displays the image inline in the chat.
---

# /generate — run the local Ad Generator

Invoked on `/generate`. Parse the invocation, make sure the local stack is up, run a generation through the persistent driver, and deliver the result.

## 1. Parse the command

The invocation is literally: `/generate <model> <quality> <rest>`.

- **model** (first token): accept `nano-banana` | `nano` | `banana` → `nano-banana`. Accept `gpt-image-1` | `gpt` | `gpt1` | `gpt-image` → `gpt-image-1`. Accept `gpt-image-2` | `gpt2` | `gpt-image2` → `gpt-image-2`. Reject anything else and ask the user to re-issue with a valid model.
- **quality** (second token): one of `auto` | `low` | `medium` | `high`. Ignored on `nano-banana`. Honored by both GPT Image 1 and GPT Image 2.
- **rest**: the prompt text and the image paths. Extract image paths by scanning `<rest>` for tokens that look like filesystem paths to an image file (absolute Windows paths like `e:/Users/.../foo.png`, `c:\Users\...\bar.jpg`, or Unix-style `/abs/path/baz.webp`). The **first** path found is the MAIN image; the **second** (if any) is the REFERENCE image. Everything else in `<rest>` is the raw prompt.

Rules:
- If no image path can be found in `<rest>`, ask the user to paste absolute paths to the image(s) — do NOT guess or fabricate paths, and do NOT try to extract pixel data from inline chat attachments.
- If only one path is found, run as a **single-image edit** (ref is omitted).
- If model or quality is missing or unrecognized, ask for a corrected invocation and stop.

## 2. Expand the prompt

The user's prompt will usually be terse. Rewrite it into a detailed, high-specification prompt before sending it to the model. Preserve creative intent exactly; add only clarifying detail:

- Restate every element and where it sits in the composition.
- Be explicit about colors, materials, textures, lighting, and perspective.
- Describe the background and what should NOT appear (watermarks, sketch texture, extra props, text artifacts, etc.).
- State the desired final form (e.g. "finished brand mark, production-ready", "studio-grade product photograph", "clean vector-quality edges").

Print the expanded prompt verbatim in the chat before sending so the user can see what went to the model.

## 3. Ensure the local stack is running

Project root: `E:/Projects/Ads Generation/ads-generation`.

Two processes need to be up:

- **Next.js dev server** on `http://localhost:3000`. Probe: `curl -sf http://localhost:3000 -o /dev/null`. If it fails, start in background from the project root: `npm run dev` (run_in_background=true).
- **Persistent Playwright driver** on `http://127.0.0.1:3100`. Probe: `curl -sf http://127.0.0.1:3100/status -o /dev/null`. If it fails, start in background from the project root: `npm run drive` (run_in_background=true). Wait until `/status` returns `{"ok":true,...}` before continuing — use Monitor or a short `until curl ...; do sleep 1; done` loop.

If the dev server reports a `FAL_KEY is not set` error, surface that message to the user and stop — don't try to read, echo, or paste the key. The key lives only in `.env.local` (gitignored) and is never referenced anywhere else.

If the driver returns `Target page ... closed` on any `/set` call, the Chromium window was manually closed. Stop the existing driver background task, start `npm run drive` again, wait for `/status`, then retry the current command.

## 4. Post the generation command

Build and send the control-channel request. `size` is always `square` for this skill — on GPT Image 2 that is the 512×512 min-pixel preset (cheapest + fastest); on GPT Image 1 it's 1024×1024 (cheapest tier); on Nano Banana it's 1:1.

```bash
curl -s -X POST http://127.0.0.1:3100/set \
  -H "Content-Type: application/json" \
  -d '{
    "main":    "<MAIN_PATH>",
    "ref":     "<REF_PATH_IF_ANY>",
    "model":   "<MODEL>",
    "size":    "square",
    "quality": "<QUALITY>",
    "prompt":  "<EXPANDED_PROMPT>",
    "generate": true
  }'
```

Omit the `ref` key entirely when there is no reference image — don't pass `null` or an empty string.

The response has shape:

```json
{ "ok": true, "applied": [...], "waitMs": 14230, "status": 200, "resultUrl": "https://..." }
```

If `status >= 400` or `error` is set, surface the error text to the user and stop. GPT Image 1 High can take 45–90s; don't assume failure just because it's slow — wait for the HTTP response.

## 5. Save the result to Downloads

Downloads folder on this machine: `e:/Users/arkad/Downloads`.

Pick a descriptive kebab-case filename based on the user's request. Examples:
- `shukai-logo-dashed-s-spyglass.png`
- `coffee-ad-warm-morning-scene.png`
- `mug-wrap-blue-logo.png`
- `portrait-studio-headshot-neutral-bg.png`

Keep it short (≤ 60 chars), lowercase, ASCII only, hyphen-separated, always ending in `.png`. If a file with that name already exists, append `-2`, `-3`, etc.

Download:

```bash
curl -L "<resultUrl>" -o "e:/Users/arkad/Downloads/<descriptive-name>.png"
```

## 6. Show the result to the user

After saving, call the Read tool on the saved path — that displays the image inline in the chat.

Also print a short report: model used, quality, cost estimate, total round-trip time (`waitMs` from the response), and the absolute saved path.

Approximate per-image costs (square, fal.ai, as of 2026-04-23, input-token fees excluded):

| Model        | Low    | Medium | High    |
| ------------ | ------ | ------ | ------- |
| Nano Banana  | $0.039 (flat — no quality tier) | — | — |
| GPT Image 1  | $0.011 | $0.042 | $0.167 |
| GPT Image 2  | $0.010 | $0.040 | $0.150 |

GPT Image 2 at `square` is 512×512 (min-pixel path) — pair with `low` for the absolute cheapest test run.

## 7. Cleanup

Leave the dev server and driver running for subsequent `/generate` calls — don't stop them. If the user asks to stop, POST `http://127.0.0.1:3100/stop` (this closes Chromium and exits the driver) and call TaskStop on the dev-server background task.

## One-shot checklist

1. Parse `<model> <quality> <rest>`; extract image path(s) from `<rest>`; split off the prompt.
2. Expand the prompt into a detailed spec; print it to the chat.
3. Bring up the dev server and the driver if needed; wait for both.
4. POST the JSON command to `http://127.0.0.1:3100/set` with `generate: true`.
5. Extract `resultUrl`, download it to `e:/Users/arkad/Downloads/<descriptive-name>.png`.
6. Read the saved file so the image renders in-chat; print a short status line.
