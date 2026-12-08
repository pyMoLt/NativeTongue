<p align="center">
  <img src=".github/assets/icon.png" width="128" height="128" alt="NativeTongue icon">
</p>

<h1 align="center">NativeTongue</h1>

<p align="center">
  <strong>Private, fast dictation for macOS. Your voice never leaves your Mac.</strong><br>
  On-device speech recognition · spoken commands · local AI post-processing · audio &amp; video transcription with speaker separation
</p>

<p align="center">
  <a href="https://github.com/pyMoLt/NativeTongue/releases/latest"><img src="https://img.shields.io/github/v/release/pyMoLt/NativeTongue?label=download&color=2b7de9" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B-555" alt="macOS 26+">
  <img src="https://img.shields.io/badge/Apple%20Silicon-only-555" alt="Apple Silicon">
  <img src="https://img.shields.io/badge/Swift-6-f05138" alt="Swift 6">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-555" alt="MIT license"></a>
</p>

<p align="center">
  <img src=".github/assets/overview.jpg" width="860" alt="NativeTongue Overview">
</p>

Hold a key, speak, let go: NativeTongue types what you said directly into whatever app you are using. Speech recognition, spoken punctuation and formatting commands, number formatting, personal vocabulary, offline speaker separation, and optional AI clean-up all run **100 % locally on Apple Silicon** — with no account, no cloud API, no telemetry, no background polling, and no automatic update checks.

NativeTongue grew out of [Hex](https://github.com/kitlangton/Hex) by Kit Langton — [thank you!](#a-big-thank-you-to-hex-)

---

## Highlights

- **Three dictation modes:** **Normal** for clean prose, **Literal** for exact spoken punctuation and formatting without unwanted model punctuation, and **Streaming** for live word-by-word typing.
- **State-of-the-art local speech engines:** Cohere Transcribe 2 &amp; Nano (MLX, with forced-alignment word timestamps), Parakeet Ultra (Core ML / Neural Engine), Whisper Large v3 Turbo (both native Swift MLX and WhisperKit Core ML), Qwen3-ASR, Nemotron 3.5 Streaming, Voxtral Realtime, and Apple SpeechAnalyzer.
- **Optional local AI post-processing (off by default):** 11 built-in styles tuned for compact local MLX models (Qwen3.5, LFM3, MedGemma 2, Gemma 4), fixed system-prompt KV-cache reuse, safety guards against number/unit/negation drift, and **Command Mode** on selected text.
- **Balanced vs. Max speed:** Pick *Balanced* (minimal RAM and battery), *Auto* (switches automatically between power adapter and battery via event-driven IOKit notifications — zero polling), or *Max speed* (parallel ASR workers, pipelined MLX decoding, and zero-extra-RAM Prompt Lookup speculative decoding for faster AI clean-up).
- **Files &amp; offline speaker separation:** Transcribe audio and video recordings (or drop files straight onto the menu bar icon), play back at `1×`–`2×`, search with `⌘F`, separate speakers offline with FluidAudio VBx (compatible with every speech model, even after transcription), and export as TXT, Markdown, SRT, VTT, or AI summary.
- **Designed for macOS:** Calm Flow interface with light/dark/system themes, 11 moderate accent colours, glass controls, right-click menu bar menu, two-stage keyboard shortcuts with a minimal click-through glass HUD, and **0 idle wakeups** when inactive.

---

## Gallery

<p align="center">
  <img src=".github/assets/models.jpg" width="420" alt="Speech models">
  <img src=".github/assets/ai.jpg" width="420" alt="AI post-processing">
</p>
<p align="center">
  <img src=".github/assets/files.jpg" width="420" alt="File transcription with speaker separation">
  <img src=".github/assets/profiles.jpg" width="420" alt="Profiles">
</p>
<p align="center">
  <img src=".github/assets/appearance.jpg" width="420" alt="Appearance settings with live preview">
  <img src=".github/assets/menubar.jpg" width="220" alt="Menu bar panel">
</p>
<p align="center">
  <img src=".github/assets/tape.jpg" width="560" alt="Tape dictation box with waveform, playhead and synchronized text">
</p>

---

## Features in Detail

### Dictation, Commands &amp; Shortcuts
- **Flexible triggers:** Hold the key to talk, double-tap to lock, or tap to toggle; `Esc` cancels at any time.
- **Spoken commands (German &amp; English):** New paragraph, delete that, scratch that, formatting, self-corrections (*"no, I mean …"*), numbers, units, times, dates, currencies, ordinals, and reusable text snippets.
- **Dictation Box:** Review, edit, format, and optionally run AI styles side-by-side before pasting into the target app; supports Standard, Compact, and Minimal looks plus the **Tape** style: an audio waveform to jump back, listen, re-record any passage or range, and re-transcribe with another model (audio stays in memory and is deleted after insert, discard or quit).
- **Two-stage shortcuts &amp; HUD:** Fast shortcuts inside the menu bar panel (`⌘1`–`⌘3` modes, `⌘C` copy, `⌘D` Dictation Box, `⌘O` Files, `⌘Y` History, `⌘E` unload model) plus opt-in global shortcuts with conflict detection and a subtle click-through glass HUD pill.

### Personal Vocabulary &amp; App Profiles
- **Vocabulary &amp; Quick-Learn:** Personal dictionary with aliases, phonetic hints, domain word packs, and one-click **Add to Vocabulary** directly from History, the menu bar panel, or Dictation Box edits.
- **Native vocabulary boosting:** Optional offline CTC vocabulary booster for Parakeet (`Models → Advanced`) and zero-overhead shallow-fusion biasing for Nemotron 3.5 Streaming.
- **Profiles per app:** Built-in *General*, *Mail*, *Coding*, *AI prompt*, and *Medical* profiles (plus custom profiles) automatically switch dictation mode, vocabulary, AI style, and text-field context by frontmost app.

### Local AI Post-Processing *(optional, off by default)*
- **11 built-in styles:** *Clean up*, *Clean sentences*, *Rewrite as task*, *Key facts*, *E-mail*, *Short message*, *Note*, *Prompt*, *Meeting minutes*, *Formal text*, and *Translate DE ↔ EN* — structured in compact rule blocks with examples for small local models, plus custom styles and **Command Mode** on selected text.
- **Fast &amp; safe on-device:** Reuses the fixed style prompt in the KV cache (capped at 96 MB), accelerates in-place editing with adaptive Prompt Lookup speculative decoding in *Max speed* (zero extra weights or memory), and falls back to the original transcript whenever safety checks detect dropped numbers, units, names, or negations.

### Files &amp; Offline Speaker Separation
- **Audio &amp; video:** Supports `.m4a`, `.wav`, `.mp3`, `.mp4`, `.mov`, and more — via the Files tab, Dock icon, or drag-and-drop directly onto the **menu bar icon**.
- **Full control per batch:** Pick speech model, mode, language, vocabulary profile, and optional Auto-AI; switch between timed Segments and continuous Text; search with `⌘F`; play back audio or video at `1×`–`2×`.
- **Offline VBx diarization:** Model-independent speaker separation (~22 MB download) during import or afterwards without re-transcribing, with colour-coded speaker badges and inline renaming.
- **Exports &amp; persistence:** Export as `.txt`, `.md`, Markdown with timestamps, `.srt`, `.vtt`, or AI summaries; completed transcripts stay saved locally until cleared.

### Performance &amp; Activity Dashboard
- **Overview → Performance:** Choose *Balanced*, *Auto* (power adapter vs. battery), or *Max speed*, with fine-grained controls under *Advanced · Acceleration* (including an independent *AI performance* override).
- **Overview → Activity:** Local 14-day word and duration charts, currently loaded speech and language models with live auto-unload countdown and one-click unload, plus expandable live process memory and CPU usage.

---

## Supported Models

The **Models** and **AI Post-Processing** pages highlight curated recommendations upfront and keep the full catalog organized in filterable categories (size, memory, speed, runtime). Models download **only** when you click **Install**, and at most one speech model stays loaded in memory.

### Speech Recognition &amp; Diarization

| Family | Runtime | Best suited for |
|---|---|---|
| **Cohere Transcribe 2 &amp; Transcribe 2 Nano** | MLX | High accuracy across 14 languages, technical terminology, word timestamps, Literal punctuation suppression |
| **Parakeet (TDT v2, v3, Ultra)** | FluidAudio · Core ML | Very fast everyday dictation, low power on the Neural Engine, optional CTC vocabulary boosting |
| **Whisper Large v3 Turbo** | MLX &amp; WhisperKit · Core ML | Literal mode and broad language coverage; native Swift MLX 8-bit option for lower memory and fast GPU decoding |
| **Qwen3-ASR (0.6B, 1.7B)** | MLX | English and Asian languages |
| **Nemotron 3.5 Streaming, Voxtral Mini 4B Realtime** | Core ML · MLX | Live streaming dictation (with Nemotron vocabulary biasing) |
| **Parakeet Ultra, Qwen3-ASR 1.7B, Cohere 2 Nano** *(experimental, macOS 27)* | Apple Core AI | Neural Engine streaming and ultra-low power |
| **Offline VBx Diarizer** | FluidAudio · Core ML | Model-independent speaker separation for Files (~22 MB) |
| **Apple SpeechAnalyzer** | Apple Speech | Zero extra model download |

### Local AI Post-Processing (`mlx-swift-lm`)
Supports local MLX instruction models including **Qwen3.5** (2B 8-bit, 4B 4-bit &amp; NVFP4), **Liquid LFM3 1.7B**, **Google MedGemma 2 E4B** (medical terminology), and **Gemma 4**.

---

## Install

**Requirements:** Apple Silicon Mac running **macOS 26** or newer. Speech models require roughly 70 MB to 3 GB of disk space depending on your choice.

1. Download `NativeTongue-<version>-macos-arm64.dmg` (or the `.zip`) from [Releases](https://github.com/pyMoLt/NativeTongue/releases/latest) and drag **NativeTongue.app** to `/Applications`. A `.sha256` file is attached for verification.
2. Prebuilt releases are **ad-hoc signed** (not notarized with an Apple Developer ID), so macOS Gatekeeper blocks the first launch by default. To open it once, either:
   - Remove the quarantine attribute in Terminal:
     ```bash
     xattr -dr com.apple.quarantine /Applications/NativeTongue.app
     ```
   - Or launch it once, then open **System Settings → Privacy &amp; Security** and click **Open Anyway**.
3. Grant **Microphone** and **Accessibility** (and Input Monitoring if prompted), install a speech model under **Models**, and hold the dictation key (`⌥` by default).

---

## Privacy by Design

| Data | Where it stays |
|---|---|
| Audio, transcripts, vocabulary, AI prompts, file transcripts &amp; exports | **Local only** — never leaves your Mac |
| Activity stats | Word counts and durations only — never transcript text |
| Transcript history | Off by default; stored locally when enabled |
| Network access | Strictly limited to explicit user-triggered model downloads (Hugging Face, FluidAudio hub) or Apple speech assets |

NativeTongue never logs transcript text, audio, clipboard contents, file paths, or text-field context.

---

## Build from Source

Requires a full **Xcode** installation (the standalone Command Line Tools do not include the macOS SDK and Metal shader toolchain). Internal Xcode project and target names retain legacy identifiers; the built product is **NativeTongue**.

```bash
# Build Debug app & tests
xcodebuild -scheme Hex -configuration Debug \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath /private/tmp/NativeTongue-DD \
  -skipMacroValidation -skipPackagePluginValidation \
  CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= CODE_SIGN_STYLE=Manual build-for-testing

# Run HexCore unit tests
swift test --package-path HexCore --scratch-path /private/tmp/NativeTongue-HexCore

# Build Release app + zip + dmg + sha256 into dist/ (add --install to copy to /Applications)
scripts/build-dist.sh
```

| Folder | Contents |
|---|---|
| `Hex/` | SwiftUI/AppKit app, TCA features, `StatusItemController`, `ModeHUD`, engine clients |
| `HexCore/` | Dictation pipeline, spoken commands, number formatting, lexicon, AI styles, profiles, shortcuts, stats, unit tests |
| `HexTests/` | App integration, snapshot, and opt-in engine/benchmark tests |
| `Packages/LocalASRSpeech/` | Swift MLX runtimes (`CohereTranscribe2ASR`, `WhisperMLX`, `Qwen3ASR`, `LocalLLM`, `VoxtralRealtime`) and weak-linked Core AI hosts (macOS 27) |

---

## Release History

| Version | Highlights |
|---|---|
| **3.5** | Refined Flow UI, Performance profile (*Balanced / Auto / Max*) &amp; Activity dashboard, Cohere 2 word timestamps &amp; Literal tuning, native Swift `WhisperMLX` port, FluidAudio 0.18.5 (VBx diarization &amp; vocabulary boosting), WhisperKit 1.1.1, MLX 0.33, overhauled Files tab, LLM prompt KV-cache &amp; Max-speed Prompt Lookup speculative decoding, LFM3 / MedGemma 2 &amp; filterable model catalogs, menu bar drag-and-drop, two-stage shortcuts, glass HUD, and Quick-Learn |
| **3.3** | Cohere Transcribe 2 and Transcribe 2 Nano (MLX + experimental macOS 27 Core AI Nano) |
| **3.2** | Literal fine-tuning, Whisper gap fill, experimental Core AI models (macOS 27), Dictation Box styles |
| **3.0** | Flow design, appearance &amp; text size, AI styles, app profiles, Command Mode, text-field context |
| **2.5** | Live Streaming mode, local AI post-processing |
| **2.0** | Rebuilt dictation core: Normal/Literal, spoken commands, Dictation Box, vocabulary, file transcription |
| **1.0** | First standalone release with an offline model catalog |

See [CHANGELOG.md](CHANGELOG.md) for full release notes.

---

## A big thank you to Hex 💜

NativeTongue would not exist without **[Hex](https://github.com/kitlangton/Hex)** by **[Kit Langton](https://github.com/kitlangton)**.

Hex showed how simple and pleasant on-device dictation on the Mac can be: hold a key, speak, let go. Its clean Swift and Composable Architecture foundation, hotkey handling, and initial WhisperKit and Parakeet integration were the starting point for this project. Everything in NativeTongue grew on top of that work.

Thank you, Kit, for building Hex and sharing it as open source under the MIT license. If you enjoy NativeTongue, please give **[Hex a star](https://github.com/kitlangton/Hex)** too.

---

## Credits &amp; License

NativeTongue is released under the [MIT License](LICENSE). It started as a fork of [Hex](https://github.com/kitlangton/Hex) by Kit Langton (MIT) and has since been substantially rebuilt. It uses [WhisperKit](https://github.com/argmaxinc/WhisperKit) (Argmax OSS SDK), [FluidAudio](https://github.com/FluidInference/FluidAudio) (Parakeet, Nemotron &amp; offline VBx diarization), [MLX Swift](https://github.com/ml-explore/mlx-swift) &amp; [mlx-swift-lm](https://github.com/ml-explore/mlx-swift-lm), Apple's [coreai-models](https://github.com/apple/coreai-models) (CoreAISpeech), [coreai-kit](https://github.com/mattt/coreai-kit), native Swift MLX ports of Cohere Transcribe 2 (inspired by [mlx-audio](https://github.com/Blaizzy/mlx-audio)) and Whisper Large v3 Turbo, the Core AI bundles of Cohere Transcribe 2 Nano by [coder543](https://huggingface.co/coder543/cohere-transcribe-2.0-nano-glade), and [The Composable Architecture](https://github.com/pointfreeco/swift-composable-architecture). See [THIRD_PARTY.md](Packages/LocalASRSpeech/THIRD_PARTY.md) for vendored component notices. Model weights carry their own licenses, displayed in the app before installing.

Maintainers can follow the [GitHub release guide](.github/RELEASING.md) for checks, signing, notarization and publishing.
