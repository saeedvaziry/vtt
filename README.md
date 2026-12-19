<p align="center">
  <img src="assets/logo.png" width="112" height="112" alt="VTT logo">
</p>

<h1 align="center">VTT</h1>

<p align="center">Hold Option (<code>⌥</code>), speak, release. Text drops at your cursor.</p>

Lightweight native macOS 26+ voice-to-text app with local Metal-accelerated transcription, a floating Liquid Glass equalizer HUD, and Hex's model catalog and sound packs.

## Requirements

- macOS 26 or later (Apple Silicon)
- Xcode / Swift 6.2+
- Microphone and Accessibility permissions

## Build & Run

```bash
./scripts/build-app.sh release
open dist/VTT.app
```

To rebuild `Vendor/CTranscribe.xcframework` from `anomalyco/transcribe.cpp`:

```bash
./scripts/build-transcribe.sh
```

## Defaults

| Setting | Default |
|---|---|
| Hotkey | Option (`⌥`), hold to talk, double-tap to lock, `Esc` to cancel |
| Model | Parakeet Unified English (streaming, ~731 MB) |
| Sound pack | Classic keys (8 packs bundled) |
| VAD | Silero VAD v6.2 (~1.2 MB, downloaded with first model) |

All 21 GGUF models from [anomalyco/hex](https://github.com/anomalyco/hex) are available in Settings → Models and stored in `~/Library/Application Support/VTT/Models`.

## Tests

```bash
swift test
```

## Notices

See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
