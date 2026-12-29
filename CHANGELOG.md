# Changelog

All notable NativeTongue changes. The app version is set in the Xcode project.

## 3.6.2

### Fixed

- The speech model no longer unloads after 10 minutes when it is set to stay loaded: the stored unload time now applies from launch and after a settings import, not only after General or Recording was opened.
- The text model no longer unloads in Low Energy while it is set to stay loaded without saying so: *Unload the text model sooner in Low Energy* (Performance → Memory) is now a visible switch; it shortens the memory setting to at most 2 minutes and never lengthens it.
- In a small window, the Files editor no longer runs past the window edge: its buttons turn into symbols or move to a second line, also in the post-processing result.
- The profile and style editors fit the window, so *Save* stays reachable in the smallest window.
- Vocabulary shows *Loading…* while terms and word packs are read, instead of briefly showing none.
- The menu bar panel fills the whole popover; no light rim above and below it.
- Command reference, file language and a few labels show in German where they were still English.

### Changed

- **Settings reorganised**: every setting has one home page; the few that also appear elsewhere (Overview, Models, Post-Processing, menu bar panel) are the same setting with the same name. Sidebar: Overview · Dictation (Recording, Dictation Box, Streaming, Profiles) · Processing (Models, Post-Processing) · Text (Commands, Vocabulary, Formatting) · Library · App.
- **Memory** in one group (Performance → Memory): unload and prepare the speech model and the text model, and *Free memory now*. The same rows appear on Models and Post-Processing. Text model rows show only when post-processing runs on a model in the app.
- **Overview**: the loaded speech model and, in the same card, the text model in use (app model with unload, Apple Intelligence, or a server with its address and the last request). The activity card shows the last dictation (audio length, time, real-time factor, post-processing words and time) or the last streaming session (words, duration).
- **Models and Post-Processing**: one card layout for all models (one status, a short description, one line of facts, details on demand); a model menu of its own for the models in use; Low Energy model with the other mode assignments; installed models with their size and *Remove*. Drafter and Prompt Lookup are symbols on the card and switches in its ⋯ menu.
- **AI Post-Processing is now Post-Processing**, and the model is called the text model; *AI* no longer names the feature.
- **Formatting** (was Word Rules): number, code and cursor-spacing rules for dictation and Streaming side by side; the two cursor-spacing switches are one.
- **Recording**: one *Hands-free* choice instead of three switches, *Double-tap speed*, chime volume next to the chimes.
- **Controls in a group line up** at the same width at every text and window size.
- **Sidebar** follows the drag without steps: labels fade, then only icons show, and released at the edge it closes.
- **Performance → Advanced** keeps only what differs per mode (fast decode, file overlap, MLX cache) and the text model's prefill step, KV cache and, for servers, batching. Workers follow the mode; the GPU target and AI unload per mode, the Whisper GPU switch and the prompt-cache switch are gone (earlier values are carried over).

### Added

- **Storage** (General): size of models, history recordings and caches; *Clear caches* (never models, settings, vocabulary or history); *Delete history…* by time range, recordings only or text and recordings, with the number of entries it affects. Models and Post-Processing list installed models with their total.
- **History**: keep recordings or text only, export a recording, search; the settings are above the list.
- **Files**: subtitle line length and line count for SRT and VTT.
- **Icons** (Appearance → Icons): three more app icons (Wave, Speech bubble, Speech to text) and three more menu bar symbols (Wave, Bubble, Monogram), each in all four states; chosen independently. The app icon changes in the Dock, the app switcher and About; Finder and Launchpad keep the standard icon.

## 3.6.1

### Fixed

- Gemma and MedGemma models with their drafter switched on no longer fail every request: the drafter runs on the vision-language build, whose processor file was not part of the download. Installs now include it; for models installed before, the drafter shows as off until it is switched on again, which fetches the file; without it the model runs without its drafter instead of failing.

### Removed

- The "Get word packs" link on the Vocabulary page: the app opens no web pages. The word packs are a separate download on the releases page.

## 3.6.0

### Added

- **Performance tab** (App → Performance): *Low Energy*, *Balanced* (default) and *Max* plus *Auto*, the same switch as on Overview. macOS Low Power Mode switches to Low Energy (can be ignored for the moment) and heat steps one mode down. *This Mac* shows the chip, memory class and the recommended speech workers; *Advanced* sets workers (up to 16), fast decode, file overlap, MLX cache, an optional GPU power target and the AI unload delay per mode.
- **Power limit** (experimental): Low Energy limits GPU power (10 W by default, adjustable or off) only while NativeTongue transcribes or writes, then removes it. It is hidden where macOS does not allow it.
- **Live system** on the Performance tab: memory, CPU, GPU and power as a timeline or gauges, sampled only while a window is visible.
- **AI source**: *App*, *Server* or *Apple Intelligence* (AI Post-Processing → Source); each source shows only its own settings.
- **Servers on this Mac**: oMLX, LM Studio, Ollama or another OpenAI-compatible server as profiles, each with its model, a remembered model list and a connection test. Only addresses on this Mac are accepted; if a server fails, an installed app model or the original text is used.
- **Apple Intelligence** (experimental): Apple's on-device model from Foundation Models, never a server model. Its availability is checked whenever it is chosen; while it is not available, dictations are inserted without AI post-processing. The app adapts to it on its own: parts of at most 450 words (fewer with a small context), the language of the text named in the instructions, short instructions for the clean-up styles; styles that need the whole text say when a text is too long for it.
- **Sampling parameters per model**: app default, developer values, custom values (temperature, top P/K, min P, presence, frequency and repetition penalties with their window) or, for servers, the server's own values; thinking, answer length, template parameters and extra request fields.
- **Acceleration per AI model**: a small drafter model proposes words that the model checks in one step, now for all Gemma and MedGemma models (QAT assistants) and Qwen 3.5 4B (MTP). Prompt Lookup is a second acceleration on every card. Both are off by default.
- **New AI models**: Gemma 4 26B-A4B, MedGemma 2 26B-A4B, MiniCPM5 15B-A2.5B and the quantization-aware Gemma 4 E2B and E4B builds; Gemma 4 12B is now offered in 4 bit.
- **Second attempt**: when an AI result fails the check or repeats itself, the AI tries once more and keeps the better result (on for Literal mode, the Dictation Box and files; off for normal dictation).
- **Single AI changes in the Dictation Box** can go back to the original by a click or a selection in the comparison.
- **Model cards show key facts as symbols**: speed, accuracy or wording quality, medical focus and live streaming, with help texts.
- **German interface**.
- **Thinking** per model under Sampling parameters (off by default); reasoning is never inserted.
- **AI time limits** per kind (normal dictation, Literal and Dictation Box, files), per section; after the limit the original is used.
- **Stop key** (Recording → Dictation key): Esc or ⌘.; *AI only* (default) stops the AI first and inserts the recognised text, a second press right after stops the dictation. The AI button stops a running job in the Dictation Box and in Files.
- **Overview** counts down until the speech model unloads and shows a loaded AI model with its own countdown.
- **Setup assistant**: installs one start model of your choice (Parakeet Ultra, Cohere Transcribe 2, Whisper Large v3 Turbo or Apple speech recognition) and can be skipped.
- **Resizable sidebar**: drag its edge to resize, narrow it to icons only or close it; a grip at the window edge brings it back; ⌃⌘S closes and opens it.
- **In-app release notes in German.**
- **Long texts per style**: each style has a form for long texts (*Whole*, *Sections*, *Points*, *Headings*, set in the style editor). Long texts split at paragraphs and speech pauses (gaps between file segments, word timings of dictations; the AI never sees the timings). Key facts collect their points from every part in text order; meeting minutes merge equal headings, in the language most sections used, under one summary. Each section is checked on its own and only a failed section is written again; nothing is dropped silently. Per model, *Split long texts*, *Split from* and *Section size* sit under Sampling parameters; a server profile can write several sections at once (*Batching*).

### Changed

- Faster Whisper MLX word timestamps and a faster Cohere Transcribe 2 encoder with identical results.
- Every mode now reaches the engines: job priority, MLX buffer cache, power limit (also while streaming with Voxtral) and the AI unload delay follow the mode; speaker separation of files runs next to the transcription in Max.
- The recording indicator uses a small panel and no longer watches mouse movement.
- Reasoning blocks of all common model families are removed from AI results.
- AI models no longer loop on long texts: a presence penalty on generated words by default and a loop guard that stops repeating output.
- The AI check also catches repetitions, refusals, answers about the text, answers in another language and lengths far outside the style. Each check mode checks its own items and asks for a share of them: *Strict* (clean-up) falls back early, *Key facts* allows a summary to leave out a side remark or a number. Negations count in sentences the result took over; numbers written as words, times, dates and model names written in pieces are recognised. Literal mode and the Dictation Box check more loosely.
- MiniCPM5 runs on the fast quantized kernels.
- History and *Copy last transcript* keep the text before the AI step or the inserted text, set per kind of dictation (History → Advanced → Saved text; Normal and Literal keep the text before AI by default, the Dictation Box the inserted text). Streaming sessions are saved too, from start to stop.
- A click on the menu bar icon brings an open settings window to the front instead of opening the menu panel.
- The menu bar panel shows the ⌘C shortcut next to the Copy button.
- Low Energy suggests a Neural Engine speech model or macOS Low Power Mode for the biggest saving.
- Row titles in narrow columns no longer push their controls out of view.

### Fixed

- The AI check's language test ran for no style, because "Never translate" in every built-in style counted as a translating instruction. A translation returned in its own language is flagged now too.
- English texts no longer come back in German: every built-in style shows a German example, so clearly English text gets a note naming English as the answer language.
- No more false alarms for thousands separators (40000 / 40.000 / 40,000), times written on the 12-hour clock by a translation, sentences a list repeats as often as the dictation, and negations in a dictation without punctuation that the result split into sentences.
- Meeting minutes from a short text no longer break off: every answer may use at least 160 tokens.
- A repeated input marker before an AI answer is removed.

### Removed

- The unused chunk setting from 3.5.

## 3.5.0

### Added (3.5.0 final)

- **Audio-Tape dictation box** (Appearance → Dictation Box → *Tape*): a fourth, independent style with a waveform deck, playhead, click-to-seek, range selection and re-recording (Insert / Overwrite / From here, clean splice of any length), synchronized text around the playhead, playback at 1×–2× with mute, and *Re-transcribe with…* for any installed model. Audio lives in memory only and is discarded on insert, discard or quit.
- **Dictation box upgrades**: calmer header without dead space, pin / normal window, remembered target app with Origin / Active switching, Copy button, optional text labels on buttons, configurable shortcuts (`⌘↩`, `Esc`, `⌘⇧C`, `⌘⇧A`, `⌘T`, `⌘P`) and a customizable toolbar.
- **Literal quality of life**: one-click revert of converted spoken punctuation, a Snippets menu, smart spacing and mid-sentence capitalization at the cursor, optional Streaming into the box and opt-in spoken box actions.
- **Appearance preview** shows a live miniature of the app, recording pill and mode HUD.
- Releases now ship as `.zip` and `.dmg` with SHA-256 checksums.

### Added

- **Native Swift MLX port for Whisper Large v3 Turbo** (`WhisperMLX`): runs on Apple Silicon GPU with lower memory footprint than Core ML, exact Literal punctuation suppression, cross-attention word timestamps, and pipelined decoding in Max speed mode (8-bit standard, FP16 experimental).
- **Cohere Transcribe 2 & Nano word timestamps and Literal mode**: ported the `word_boundary_head` and `word_timestamp_head` forced-alignment heads into `CohereTranscribe2ASR` for whole-clip decoding without VAD fragmentation, plus `<|nopnc|>` + punctuation logit masking in Literal mode.
- **Performance profile & Activity dashboard on Overview**: switch between *Balanced*, *Auto* (power adapter vs. battery via event-driven IOKit notifications, zero polling) and *Max speed*, with granular *Advanced · Acceleration* controls, 14-day local usage charts, loaded ASR/LLM status with live auto-unload countdown and one-click unload, and expandable live process memory/CPU metrics.
- **Vocabulary boosting (FluidAudio 0.18.5)**: optional offline CTC vocabulary booster for Parakeet (`Models → Advanced`) and zero-overhead shallow-fusion vocabulary biasing for Nemotron 3.5 Streaming.
- **Overhauled Files tab & offline VBx speaker separation**: upgraded diarization to FluidAudio's offline PyAnnote + WeSpeaker + VBx pipeline with post-hoc speaker separation (no re-transcription), colour-coded speaker badges with inline renaming, per-file model/language/profile and Auto-AI options, `AVPlayer` audio & video playback (`1×`–`2×`), in-transcript search (`⌘F`), Segments/Text view toggle, export templates (TXT, Markdown, Markdown with timestamps, SRT, VTT, AI result export), and local persistence with *Clear completed*.
- **Menu bar upgrades, two-stage shortcuts, minimal HUD & Quick-Learn**: native AppKit `StatusItemController` with right-click context menu and audio/video drag-and-drop onto the menu bar icon; in-panel shortcuts (`⌘1`–`⌘3`, `⌘C`, `⌘D`, `⌘O`, `⌘Y`, `⌘E`) plus optional global shortcuts with conflict detection; understated click-through macOS glass HUD pill on shortcut feedback; and *Add to Vocabulary* Quick-Learn in History and the menu bar panel.
- **AI Post-Processing upgrades**: 11 built-in styles rewritten in compact rule blocks with few-shot examples for small local models (adding *Meeting minutes*, *Formal text*, and *Translate DE ↔ EN* with number-preserving guard); system-prompt KV-cache reuse (96 MB cap); adaptive **Prompt Lookup speculative decoding** in *Max speed* mode for faster editing without extra weights or memory (while *Balanced* keeps low-power 1-token decoding and a tight 64 MB buffer cache); new MLX models including **LFM3 1.7B**, **MedGemma 2 E4B**, and **Qwen3.5 4B NVFP4**; and filterable category browsers for both speech and language models.

### Changed

- **Refined Flow UI**: uniform control alignment across all settings pages, compact circular accent colour popover with 11 moderate accents, consistent collapsible *Advanced* sections, public benchmarks with source attributions on model cards, and redesigned *Models* active-model pickers.
- **Runtime upgrades & efficiency**: upgraded to WhisperKit 1.1.1 (Argmax OSS SDK), FluidAudio 0.18.5, MLX Swift 0.33.0, `mlx-swift-lm` (LFM3 support), and `swift-transformers` 1.4.0. Eliminated 60-second idle polling loops (zero idle wakeups), tightened MLX/Core ML memory footprints and unload cleanup, and pre-allocated Cohere 2 KV caches.

### Fixed

- Menu bar panel now closes reliably before opening Settings, History, Files or the Dictation Box.
- Files tab header alignment now matches Overview, Models and History cleanly without clipping at standard window widths, and Literal mode in Files now uses the configured Literal model.
- Dark mode backdrop colours no longer bleed light backing patches.
- Paste and Copy Last Transcript shortcuts now work even when History saving is turned off.

## 3.3.0

### Added

- **Cohere Transcribe 2** (2B) and **Cohere Transcribe 2 Nano** (450M), 8-bit MLX: Cohere's open speech models across 14 languages. Normal mode uses Cohere's clean transcript (without fillers or repeats), Literal mode the verbatim output. Swift port of mlx-audio's `cohere_asr_v2` (`CohereTranscribe2ASR`).
- **Cohere Transcribe 2 Nano on the Neural Engine** (experimental, macOS 27): Neural Engine execution via Core AI (`CohereTranscribe2CoreAI`, weak-linked like the other Core AI models).
- Public benchmark figures with sources on model cards.

### Removed

- Cohere Transcribe (03-2026) and its runtime; a saved selection moves to Cohere Transcribe 2.

## 3.2.2

### Changed

- **Dictation box opens with the first finished dictation** (like Dragon), by default. Settings → Dictation Box → "When does the box open?" switches back to opening when recording starts. A cancelled or empty dictation opens nothing.
- With "when recording starts", an empty box closes again after 3 s (1–10 s) unless a new dictation starts. A box that held text – even if you cleared it to dictate again – stays open.

### Added

- **Dictation box styles** (Appearance → Dictation Box): Standard, Compact and Minimal with the same functions; what a style does not show is in the "…" menu. Own size (80–150 %), opacity while another app is active (30–100 %), own background and text colours for Minimal, and an optional own look (light/dark, accent, glass, colour field) independent of the app – for example a plain white or black box next to a colourful app.

### Fixed

- Resizing the dictation box no longer cuts off controls at the edges: the toolbar moves less frequent items into "…" and the window cannot get smaller than its content.

## 3.2.1

### Fixed

- **Streaming with Parakeet Ultra (Core AI) types while you speak.** Before, text was typed only after a pause (median 8.9 s, up to 18 s after a word was spoken); now every finished word is typed at once (median 2.9 s, at most 4.6 s). The rest is the model's fixed 2-s look-ahead.

### Added

- **Voxtral latency setting** (Streaming → Latency ↔ accuracy): 0.24 / 0.48 / 0.96 / 2.4 s look-ahead; 0.48 s stays the default.

## 3.2.0

### Added

- **Literal fine-tuning** (module `LiteralTuning`, Literal mode only), one profile per engine family:
  - Whisper writes no punctuation of its own: every mark, hyphen, bracket or quote in the text comes from a spoken command.
  - Structural commands ("Neuer Absatz", "Neue Zeile") need only the pause before them, or none right after a spoken mark.
  - "Spiegelstrich" works anywhere, and commands split by a pause are joined again.
  - Stricter article rule ("Kleber mit Punkt" → "mit.", "Ein/Aus", "um Punkt 8").
  - Strong self-corrections ("…, nein ich meine …") work across a model period.
  - Clean-up of hallucinated "you"/"Thank you" and CJK characters.
  - Dates "3. März", money "1.250 €", decimals "2,5 mg".
  - Qwen3-ASR decodes longer segments; every other engine gets the engine-independent rules.
- **Gap fill for Whisper**: passages Whisper skips after a pause (for example a word list at the end) are decoded again. Normal and Literal mode; switch under Models → Advanced, on by default.
- **Core AI models (experimental, macOS 27 only)**:
  - **Parakeet Ultra (Core AI)** with real live streaming and about a third of the memory. Available in Normal, Literal (limited) and Streaming mode.
  - **Qwen3-ASR 1.7B (Core AI)**: as accurate as the MLX version with about 0.8 GB instead of 7 GB, about half as fast. Not well suited to Literal.
  - Both run on Apple's Core AI runtime (vendored `CoreAISpeech`, BSD-3-Clause). On macOS 26 they show "Needs macOS 27"; the app itself still runs on macOS 26.
- **Whisper Large v3 Turbo German** (6-bit, Core ML) and the text models MiniCPM5 1B/2B, G9v3 3B and Granite 4.2 3B (untested model cards).
- **Text models for maximum quality**: Gemma 4 12B (8-bit, about 13 GB) and Qwen3.5 4B (8-bit, about 5 GB), pinned MLX checkpoints with untested model cards.
- Model cards of the Core AI models show the measured accuracy, memory and speed.

### Changed

- Removed the legacy Whisper Turbo artifact and the 4-bit compressed Turbo from the catalog; saved selections move to Whisper Large v3 Turbo.
- Removing a Core AI model also clears its Core AI specialization cache.

### Fixed

- Qwen3-ASR (MLX) hands its memory back when it unloads.

## 3.0.0

### Added

- **Flow design**: a colour field behind every window, a floating glass sidebar with a gliding selection, one set of components for every page, the menu bar panel, the dictation box and the recording pill. New app and menu bar icon.
- **Appearance page**: light, dark or system; accent colour; glass strength; colour field; motion; text size that follows the macOS setting or is fixed (XS–XXL). Text, icons and rows scale together, and the window keeps a minimum size that grows with the text.
- **AI styles**: Clean up, Clean sentences, Rewrite as task, Key facts, E-mail, Short message, Note, Prompt and custom styles, shared by the automatic step, the box ✨, file transcription and Command Mode. A personal "What matters to me" note is added to every prompt; prompts are editable under Advanced.
- **Profiles**: General, Mail, Coding, AI prompt, Medical and custom profiles. Each sets vocabulary domain, word packs, mode, punctuation, code formatting, AI step, AI style and context, and is picked by the app you dictate into.
- **Command Mode**: select text, hold the Command Mode key and speak an instruction; the selection is read via Accessibility (or a restored ⌘C) and replaced with the result.
- **Context from the text field** (off by default): app name only, or short hints analysed on the Mac from the text before the cursor (continuation, terms and names, form of address, language, app type, list style). The text itself is never stored, logged or passed to the AI.
- Correction commands, self-corrections, sturdier Literal mode, spoken punctuation in Normal mode, numbers for times, money, ordinals, phone and house numbers, text snippets, phonetic term hints and learning from box corrections.
- Recording key: hold to talk or tap to toggle.

### Fixed

- Streaming lifecycle: session ids, stopping during model load, ordered sessions and held text.
- Number formatter overflow on repeated hundreds.
- One model job at a time; leftover temporary data is cleaned up; lower idle energy use.
- History entries no longer keep the insertion space.

## 2.5.0

### Added

- **Streaming mode** (off by default): words are typed into the frontmost app while you speak. Native streaming with Nemotron 3.5 Multilingual and Voxtral Mini 4B Realtime, Apple SpeechAnalyzer, and block-per-pause streaming for other models.
- **AI post-processing** (off by default): a local MLX language model cleans up the text or rewrites it as a task, automatically or via ✨ in the dictation box. A safety check keeps the original when numbers, doses, terms or negations would change.
- Redesigned model cards with per-mode recommendations.

### Changed

- A second press of the dictation key during processing is ignored; Esc cancels.
- Decoder repetition loops are collapsed before commands are applied.
- Typing fallback uses Unicode key events.

## 2.0.0

### Added

- Normal and Literal dictation modes with German and English spoken commands.
- Pause-based segmentation and deterministic command classification.
- Dictation Box with rich text, Markdown and plain-text output, suggestions, re-dictation and spelling mode.
- Personal vocabulary, aliases and importable domain packs.
- File transcription with optional speaker separation and TXT, Markdown, SRT and VTT export.
- Menu bar panel, recording HUD, model management, settings transfer and optional history.

### Changed

- Audio and transcripts stay on the Mac. Models are installed only after an explicit user action and are never fetched during inference.
- One speech model is resident at a time; idle unloading frees memory.

## 1.0.0

First version as an independent app ("Local ASR"): own app identity, curated offline model catalog (Whisper, Parakeet, Qwen3-ASR and others) with explicit installation, normal and literal dictation, audio file import, transcript history off by default and no update or telemetry paths.
