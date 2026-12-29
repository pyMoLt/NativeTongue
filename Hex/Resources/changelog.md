# NativeTongue 3.6.2

## New in 3.6.2

- **Settings in order** — every setting has one home; the sidebar groups Dictation, Processing, Text, Library and App. Controls line up at the same width.
- **Memory in one place** — Performance → Memory unloads or keeps the speech model and the text model, prepares them and frees memory at once. The same rows are on Models and Post-Processing.
- **Your speech model stays loaded** — when it is set to stay loaded, it no longer unloads after 10 minutes.
- **Overview** — the loaded speech model and the text model in use (in the app, Apple Intelligence or your server), and the last dictation or streaming session with its numbers.
- **Clearer model cards** — one status, a short description and the key facts; speed-ups as symbols, everything else under Details.
- **Post-Processing** — the new name for AI Post-Processing, with the models in use on top.
- **Formatting** — numbers, code and spacing rules for dictation and Streaming side by side.
- **Storage and history** — see what models, recordings and caches take, clear caches, delete history by time range, keep recordings or text only, export recordings and search the history.
- **Hands-free and double-tap speed** — one choice for hands-free recording and an adjustable double-tap speed.
- **Sidebar** — drag it to any width; labels fade, then icons only, and at the edge it closes.
- **Your icons** — choose one of three more app icons and three more menu bar symbols under Appearance → Icons.

# NativeTongue 3.6.1

## Fixed in 3.6.1

- **Gemma drafters work** — with Acceleration switched on, Gemma and MedGemma models no longer fall back to your original text on every dictation. For models installed earlier, switch the drafter on once more; the app then downloads the small missing file.
- **No web links in the app** — the word packs are a separate download on the releases page.

# NativeTongue 3.6.0

## New in 3.6

- **Performance tab** — Low Energy, Balanced and Max (plus Auto) with a clear view of this Mac, recommended workers and per-mode fine-tuning. macOS Low Power Mode and heat switch to a lower mode automatically.
- **Power limit (experimental)** — Low Energy keeps the GPU at 10 W while NativeTongue works, then lets go. Adjustable or off.
- **Live system** — memory, CPU, GPU and power on the Performance tab, only while a window is open.
- **Choose where the AI runs** — models in the app, a server on this Mac (oMLX, LM Studio, Ollama and more, as profiles) or Apple Intelligence on the device. Nothing leaves your Mac.
- **Long texts in every style** — each style works on the whole text, section by section, collects points or sorts under headings. Long texts split at paragraphs and speech pauses, every section is checked on its own, and a server can write several sections at once.
- **Stop when you want** — fixed AI time limits for normal dictation, Literal and the box, and files. The stop key (Esc or ⌘.) first stops the AI and inserts what you said, a second press stops the dictation. The AI button stops a running job in the box and in Files.
- **Safer AI results** — the check fits each style: strict for clean-up, looser for summaries. It catches answers in another language, repetitions and refusals and tries once more where it helps. English texts stay English, and single AI changes in the Dictation Box go back to the original with a click.
- **Sampling parameters per model** — steady defaults that stop repetition on long texts, developer values or your own, plus thinking and answer length.
- **Faster AI models** — optional Acceleration per model (a small helper model or Prompt Lookup, off by default), plus the new Gemma 4 26B, MedGemma 2 26B, MiniCPM5 15B and quantization-aware Gemma builds.
- **Overview** — a live countdown until the speech model unloads, and the loaded AI model with its own countdown.
- **Quick start** — the setup assistant installs one model of your choice: Parakeet Ultra, Cohere Transcribe 2, Whisper Large v3 Turbo or Apple speech recognition.
- **Resizable sidebar** — drag its edge, narrow it to icons or close it (⌃⌘S).
- **Faster speech recognition** — quicker Whisper MLX word timestamps and Cohere Transcribe 2, and every mode now tunes all engines.
- **Model cards at a glance** — speed, accuracy and special fit as small symbols.
- **NativeTongue speaks German** — the whole interface is available in German.

# NativeTongue 3.5.0

## New in 3.5

- **Audio-Tape dictation box** — a fourth box style with a waveform: jump back, listen, re-record a passage or continue anywhere, and re-transcribe with another model. Audio is never stored; it is deleted when you insert, discard or quit.
- **Calmer, more flexible dictation box** — pin or use as a normal window, remembered target app, Copy button, optional button labels, configurable shortcuts, one-click revert of spoken punctuation, snippets and smarter spacing at the cursor.
- **Refined Flow interface** — uniform control alignment across all pages, a compact accent colour dot with 11 calm colours, collapsible Advanced sections, and filterable model browsers that highlight curated recommendations first.
- **Performance & Activity on Overview** — pick *Balanced*, *Auto* (power adapter vs. battery) or *Max speed*, tune advanced *Acceleration* options, and check 14-day local usage stats, loaded models with auto-unload countdown, and live memory/CPU without any background wakeups.
- **Faster speech recognition** — new native **Whisper Large v3 Turbo (MLX)** option alongside Core ML, **Cohere Transcribe 2** word timestamps and Literal punctuation suppression, **Parakeet CTC** and **Nemotron 3.5** vocabulary boosting, plus WhisperKit 1.1.1, FluidAudio 0.18.5 and MLX 0.33.
- **Revamped Files tab & VBx speaker separation** — choose model, language, vocabulary profile and Auto-AI per batch, separate speakers offline (during import or afterwards without re-transcribing) with inline speaker renaming, play audio and video at 1×–2×, search with `⌘F`, export Markdown/SRT/VTT or AI results, and keep finished transcripts across restarts.
- **Smarter local AI post-processing** — 11 styles tuned for compact local models (new: *Meeting minutes*, *Formal text*, *Translate DE ↔ EN*), system-prompt KV-cache reuse, fast speculative editing decode in *Max speed* (with battery- and memory-friendly decoding in *Balanced*), plus **LFM3 1.7B**, **MedGemma 2 E4B** and **Qwen3.5 4B NVFP4**.
- **Menu bar & shortcuts** — right-click context menu, drag-and-drop audio/video directly onto the menu bar icon, in-panel shortcuts (`⌘1`–`⌘3`, `⌘C`, `⌘D`, `⌘O`, `⌘Y`, `⌘E`), optional global shortcuts with a minimal glass HUD, and Quick-Learn vocabulary corrections in History and the menu bar panel.

# NativeTongue 3.3.0

## New in 3.3

- **Cohere Transcribe 2 and Nano** — the newest open speech models from Cohere, 14 languages. Cohere Transcribe 2 is the most accurate model in NativeTongue, especially with technical and medical terms; Nano is small and very fast. Normal mode leaves out fillers like "äh".
- **Nano on the Neural Engine** (experimental, macOS 27) — same accuracy at about a third of the power, so your Mac stays cool.
- The old Cohere Transcribe model was removed.

# NativeTongue 3.2.2

## New in 3.2.2

- **The dictation box opens when your first dictation is ready**, like Dragon. Prefer the old way? Settings → Dictation Box → When does the box open. An empty box never stays open.
- **Three box styles** — Standard, Compact and a calm Minimal style with your own colours, plus size and background transparency. The box can also have its own look, independent of the app – plain white or black, for example (Appearance → Dictation Box).
- Resizing the box no longer cuts off buttons.

# NativeTongue 3.2.1

## New in 3.2.1

- **Parakeet streams live** — in Streaming mode Parakeet Ultra (Core AI) now types each word while you speak instead of waiting for a pause, about 3 s behind your voice.
- **Voxtral latency** — choose how far Voxtral listens ahead (Streaming → Latency ↔ accuracy).

# NativeTongue 3.2.0

## New in 3.2

- **Sturdier Literal mode**:
  - Whisper no longer sets punctuation of its own; every mark comes from your spoken commands.
  - "Neuer Absatz" works with just a short pause before it, "Spiegelstrich" anywhere.
  - "Kleber mit Punkt" ends the sentence, and dates, amounts and doses come out right ("3. März", "1.250 €", "2,5 mg").
- **Nothing gets lost** — if Whisper skips a passage after a pause (for example a list at the end), NativeTongue decodes it again. On by default; switch under Models → Advanced.
- **Core AI models (experimental, macOS 27)**:
  - Parakeet Ultra with real live streaming and very little memory.
  - Qwen3-ASR 1.7B with a tenth of the memory of the MLX version.
- **New models** — Whisper Large v3 Turbo German and six more local text models for AI post-processing, including Gemma 4 12B and Qwen3.5 4B in 8-bit for maximum quality (needs more memory).
- Tidier model list: two duplicate Whisper variants were removed (your selection moves to Whisper Turbo).

# NativeTongue 3.0.0

## New in 3.0

- **New look** — a calm colour field with a floating sidebar, glass surfaces and one consistent style on every page, in the menu bar panel, the dictation box and the recording pill. New app icon.
- **Appearance** — light, dark or system; accent colour; glass strength; colour field and motion; text size that follows macOS or is set by hand. The window keeps a sensible minimum size for every text size.
- **AI styles** — Clean up, Clean sentences, Rewrite as task, Key facts, E-mail, Short message, Note, Prompt and your own styles, for automatic clean-up, the box ✨, files and Command Mode. Tell the AI once what matters to you.
- **Profiles** — Mail, Coding, AI prompt, Medical or your own: mode, vocabulary, AI style and context per app, picked by the app you dictate into.
- **Command Mode** — select text, hold the Command Mode key and say what to do with it.
- **Context** — optional and off by default: the app name, or short hints from the text before the cursor (names, terms, language, list style), analysed on this Mac and never stored.
- **Better dictation** — correction commands, self-corrections ("no, I mean …"), times, money, ordinals and phone numbers, text snippets, spoken punctuation in Normal mode, phonetic term hints and learning from your corrections in the box.
- **Recording key** — hold to talk or tap to toggle.
- Many fixes for streaming, model loading and memory.

# NativeTongue 2.5.0

## New in 2.5

- **Streaming** — a third mode: words appear in your app while you speak. Pause, type a comma or fix a word, then keep talking. Best with Nemotron 3.5 or Voxtral Realtime; Whisper and Parakeet type a block after each pause.
- **AI post-processing** — optional, fully local. Clean up dictations automatically or with ✨ in the dictation box (⇄ shows what changed). A safety check keeps your original when numbers, doses or terms would change.
- **Esc** cancels the current dictation. Pressing the dictation key again while text is still being processed no longer cancels it.
- Clearer model cards with recommendations per mode.

# NativeTongue 2.0.0

NativeTongue is a local macOS dictation application for German and English.

## Dictation

- **Normal** mode for natural text and code; **Literal** mode for explicit spoken punctuation and formatting.
- Pause-based commands for new paragraphs, line breaks, editing and formatting.
- Local number/unit formatting and vocabulary correction.
- Model capability badges distinguish reliable Literal engines from engines with limited or unverified punctuation control.

## Dictation Box

- Review, edit and format text before inserting it.
- Use rich text, Markdown or plain text output.
- Inspect vocabulary suggestions, re-dictate a selection or use spelling mode.
- Confirm or discard explicitly; drafts are stored locally.

## Models and vocabulary

- Local Whisper, Parakeet, Qwen3-ASR, Cohere, Canary, Omi Medical and Apple SpeechAnalyzer options.
- Install model assets only after selecting an explicit Install action.
- Keep personal vocabulary and import optional word packs from local files.

## Files and history

- Queue audio and video for local transcription.
- Optionally separate speakers using installed local Core ML assets.
- Edit segments and export TXT, Markdown, SRT or VTT.
- Transcript history is optional and off by default.

## Privacy

Speech, transcripts and vocabulary are processed locally. NativeTongue has no cloud transcription endpoint, telemetry service or automatic updater. Network connections are used for user-started model and speech-asset installation only.
