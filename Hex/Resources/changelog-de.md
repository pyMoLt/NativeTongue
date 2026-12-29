# NativeTongue 3.6.2

## Neu in 3.6.2

- **Ordnung in den Einstellungen** — jede Einstellung hat einen festen Platz; die Seitenleiste gliedert in Diktat, Werkstatt, Text, Bibliothek und App. Regler stehen in gleicher Breite untereinander.
- **Speicher an einer Stelle** — Leistung → Speicher entlädt oder behält Sprach- und Textmodell, bereitet sie vor und gibt Speicher auf einen Klick frei. Dieselben Zeilen stehen bei Modelle und Nachbearbeitung.
- **Dein Sprachmodell bleibt geladen** — ist es auf „Geladen lassen“ gestellt, wird es nicht mehr nach 10 Minuten entladen.
- **Übersicht** — das geladene Sprachmodell und das genutzte Textmodell (in der App, Apple Intelligence oder dein Server), dazu das letzte Diktat oder Streaming mit seinen Zahlen.
- **Klarere Modellkarten** — ein Status, eine kurze Beschreibung und die wichtigsten Fakten; Beschleunigungen als Symbole, alles andere unter Details.
- **Nachbearbeitung** — der neue Name für die KI-Nachbearbeitung, mit den genutzten Modellen ganz oben.
- **Formatierung** — Regeln für Zahlen, Code und Abstände für Diktat und Streaming nebeneinander.
- **Speicherplatz und Verlauf** — sehen, was Modelle, Aufnahmen und Caches belegen, Caches löschen, Verlauf nach Zeitraum löschen, Aufnahmen oder nur Text behalten, Aufnahmen exportieren und den Verlauf durchsuchen.
- **Freihändig und Doppeltipp-Tempo** — eine Auswahl fürs freihändige Diktieren und ein einstellbares Doppeltipp-Tempo.
- **Seitenleiste** — auf jede Breite ziehen; die Beschriftung blendet aus, dann bleiben Symbole, am Rand klappt sie zu.
- **Deine Symbole** — drei weitere App-Symbole und drei weitere Menüleisten-Symbole unter Darstellung → Symbole.

# NativeTongue 3.6.1

## Behoben in 3.6.1

- **Gemma-Drafter funktionieren** — mit eingeschalteter Beschleunigung fallen Gemma- und MedGemma-Modelle nicht mehr bei jedem Diktat auf deinen Originaltext zurück. Für früher installierte Modelle den Drafter einmal neu einschalten, dann lädt die App die kleine fehlende Datei nach.
- **Keine Weblinks in der App** — die Wortpakete gibt es als eigenen Download auf der Release-Seite.

# NativeTongue 3.6.0

## Neu in 3.6

- **Seite Leistung** — Energiesparen, Ausgewogen und Maximal (dazu Auto), mit Überblick über diesen Mac, empfohlenen Workern und Feineinstellungen je Modus. Stromsparmodus und Wärme schalten automatisch einen Modus zurück.
- **Leistungsgrenze (experimentell)** — Energiesparen hält die GPU bei 10 W, solange NativeTongue arbeitet, und gibt sie danach frei. Einstellbar oder aus.
- **Live-System** — Speicher, CPU, GPU und Leistung auf der Seite Leistung, nur solange ein Fenster offen ist.
- **Wählen, wo die KI läuft** — Modelle in der App, ein Server auf diesem Mac (oMLX, LM Studio, Ollama und mehr, als Profile) oder Apple Intelligence auf dem Gerät. Nichts verlässt deinen Mac.
- **Lange Texte in jedem Stil** — jeder Stil arbeitet am ganzen Text, in Abschnitten, sammelt Stichpunkte oder sortiert unter Überschriften. Lange Texte werden an Absätzen und Sprechpausen geteilt, jeder Abschnitt wird einzeln geprüft, und ein Server kann mehrere Abschnitte gleichzeitig schreiben.
- **Stoppen, wann du willst** — feste KI-Zeitlimits für normale Diktate, Literal und Box sowie Dateien. Die Stopptaste (Esc oder ⌘.) stoppt zuerst die KI und fügt das Gesagte ein, ein zweiter Druck stoppt das Diktat. Der KI-Knopf stoppt eine laufende Bearbeitung in der Box und bei Dateien.
- **Sicherere KI-Ergebnisse** — die Prüfung passt zum Stil: streng beim Bereinigen, lockerer bei Zusammenfassungen. Sie erkennt Antworten in einer anderen Sprache, Wiederholungen und Verweigerungen und versucht es bei Bedarf noch einmal. Englische Texte bleiben englisch, und einzelne KI-Änderungen in der Diktierbox lassen sich per Klick zurücknehmen.
- **Sampling-Parameter je Modell** — ruhige Standardwerte gegen Wiederholungen bei langen Texten, Herstellerwerte oder eigene, dazu Denken und Antwortlänge.
- **Schnellere KI-Modelle** — optionale Beschleunigung je Modell (kleines Hilfsmodell oder Prompt Lookup, standardmäßig aus), dazu Gemma 4 26B, MedGemma 2 26B, MiniCPM5 15B und quantisierungsbewusste Gemma-Fassungen.
- **Übersicht** — ein Countdown bis zum Entladen des Sprachmodells und das geladene KI-Modell mit eigenem Countdown.
- **Schneller Start** — der Einrichtungsassistent installiert ein Modell deiner Wahl: Parakeet Ultra, Cohere Transcribe 2, Whisper Large v3 Turbo oder die Apple-Spracherkennung.
- **Anpassbare Seitenleiste** — am Rand ziehen, auf Symbole verkleinern oder zuklappen (⌃⌘S).
- **Schnellere Spracherkennung** — flottere Wortzeiten bei Whisper MLX und schnelleres Cohere Transcribe 2; jeder Modus stimmt jetzt alle Engines ab.
- **Modellkarten auf einen Blick** — Tempo, Genauigkeit und Eignung als kleine Symbole.
- **NativeTongue spricht Deutsch** — die ganze Oberfläche gibt es auf Deutsch.

# NativeTongue 3.5.0

## Neu in 3.5

- **Diktierbox „Tape“** — ein vierter Stil mit Wellenform: zurückspringen, anhören, eine Stelle neu aufnehmen oder an beliebiger Stelle weitersprechen und mit einem anderen Modell neu erkennen. Das Audio wird nie gespeichert und beim Einfügen, Verwerfen oder Beenden gelöscht.
- **Ruhigere, flexiblere Diktierbox** — anheften oder als normales Fenster, gemerkte Ziel-App, Kopieren-Knopf, optionale Beschriftungen, eigene Kürzel, gesprochene Satzzeichen mit einem Klick zurücknehmen, Textbausteine und besserer Abstand am Cursor.
- **Überarbeitete Oberfläche** — einheitlich ausgerichtete Bedienelemente, ein kompakter Farbpunkt mit 11 ruhigen Akzentfarben, einklappbare Bereiche „Erweitert“ und filterbare Modelllisten mit Empfehlungen zuerst.
- **Leistung und Aktivität in der Übersicht** — Ausgewogen, Auto (Netzteil oder Akku) oder Maximal, erweiterte Beschleunigung, 14 Tage lokale Statistik, geladene Modelle mit Entlade-Countdown und Live-Speicher/CPU ohne Hintergrundaktivität.
- **Schnellere Spracherkennung** — neues natives **Whisper Large v3 Turbo (MLX)** neben Core ML, Wortzeiten und Literal-Satzzeichen für **Cohere Transcribe 2**, Vokabular-Verstärkung für **Parakeet** und **Nemotron 3.5**, dazu WhisperKit 1.1.1, FluidAudio 0.18.5 und MLX 0.33.
- **Neue Seite Dateien und Sprechertrennung** — Modell, Sprache, Vokabelprofil und Auto-KI je Stapel, Sprecher offline trennen (beim Import oder danach ohne neue Erkennung) und umbenennen, Audio und Video mit 1×–2× abspielen, Suche mit `⌘F`, Export als Markdown/SRT/VTT oder KI-Ergebnis; fertige Transkripte bleiben erhalten.
- **Klügere lokale KI** — 11 Stile für kompakte lokale Modelle (neu: *Protokoll*, *Formeller Text*, *Übersetzen DE ↔ EN*), wiederverwendeter Prompt-Zwischenspeicher, schnelles Bearbeiten in *Maximal*, dazu **LFM3 1.7B**, **MedGemma 2 E4B** und **Qwen3.5 4B NVFP4**.
- **Menüleiste und Kürzel** — Kontextmenü per Rechtsklick, Audio und Video direkt auf das Menüleisten-Symbol ziehen, Kürzel im Panel (`⌘1`–`⌘3`, `⌘C`, `⌘D`, `⌘O`, `⌘Y`, `⌘E`), optionale globale Kürzel mit schlankem Hinweis und Schnelllernen von Korrekturen im Verlauf und im Menüleisten-Panel.

# Ältere Versionen

Die Notizen zu 3.3 und früher gibt es nur auf Englisch:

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
