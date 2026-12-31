<div align="center">

# edge_tts_dart

A pure Dart client for Microsoft Edge's online text-to-speech service, ported from [edge-tts](https://github.com/rany2/edge-tts).

[![Tests](https://github.com/twn39/edgetts-dart/actions/workflows/test.yml/badge.svg)](https://github.com/twn39/edgetts-dart/actions/workflows/test.yml)
[![codecov](https://codecov.io/gh/twn39/edgetts-dart/graph/badge.svg?token=N8E25TJS9F)](https://codecov.io/gh/twn39/edgetts-dart)
[![Dart SDK](https://img.shields.io/badge/Dart-3.5%2B-0175C2?style=flat)](https://dart.dev)
[![Platform](https://img.shields.io/badge/Platform-Android%20%7C%20iOS%20%7C%20Linux%20%7C%20macOS%20%7C%20Windows-555555?style=flat)](https://flutter.dev)
[![License: LGPL-3.0](https://img.shields.io/badge/License-LGPL--3.0-4C1?style=flat)](LICENSE)

</div>

---

Synthesize natural neural speech and synchronized SRT subtitles from Dart and Flutter applications without an Azure subscription or API key. Protocol, DRM (`Sec-MS-GEC` v2), text splitting, and streaming semantics are aligned with Python `edge-tts` 7.4.3.

## Highlights

- **No API Key Required** — Connects directly to Microsoft Edge's read-aloud WebSocket service (`Sec-MS-GEC` v2 + automatic HTTP 403 clock-skew recovery).
- **300+ Neural Voices** — Full access to Microsoft Edge's voice catalog, including multilingual voices and locale/gender/name filtering via `VoicesManager`.
- **Real-Time Streaming & Subtitles** — Streams 24 kHz 48 kbps MP3 audio alongside `WordBoundary` and `SentenceBoundary` timing metadata with built-in SRT generation (`SubMaker`).
- **Production Resilience** — Configurable proxy support, connect/handshake/receive timeouts, exponential-backoff retries on early disconnects, audio truncation detection (`IncompleteAudio`), and programmatic cancellation (`close()` / `cancel()`).
- **Smart Text Chunking** — Splits long inputs by UTF-8 byte length along newlines, spaces, and CJK punctuation without breaking multi-byte characters or XML entities.

## Requirements

- Dart SDK `>=3.5.0 <4.0.0`
- Native `dart:io` platforms: Android, iOS, Linux, macOS, Windows

## Installation

Add `edge_tts_dart` to your `pubspec.yaml`:

```yaml
dependencies:
  edge_tts_dart:
    git:
      url: https://github.com/twn39/edgetts-dart.git
```

Then fetch dependencies:

```bash
dart pub get
```

## Quick Start

### Save Audio to File

```dart
import 'package:edge_tts_dart/edge_tts_dart.dart';

Future<void> main() async {
  final communicate = Communicate(
    text: 'Hello! Welcome to edge_tts_dart.',
    voice: 'en-US-EmmaMultilingualNeural',
    rate: '+0%',
    volume: '+0%',
    pitch: '+0Hz',
  );

  await communicate.save('output.mp3', metadataPath: 'output.jsonl');
}
```

### Stream Audio and Generate SRT Subtitles

```dart
import 'dart:io';
import 'package:edge_tts_dart/edge_tts_dart.dart';

Future<void> main() async {
  final communicate = Communicate(
    text: '你好，这是一段带字幕时间戳的语音合成示例。',
    voice: 'zh-CN-XiaoxiaoNeural',
    boundary: 'SentenceBoundary', // or 'WordBoundary'
  );

  final subMaker = SubMaker();
  final sink = File('output.mp3').openWrite();

  try {
    await for (final chunk in communicate.stream()) {
      if (chunk.type == 'audio' && chunk.audioData != null) {
        sink.add(chunk.audioData!);
      } else if (chunk.type == 'WordBoundary' ||
          chunk.type == 'SentenceBoundary') {
        subMaker.feed(chunk);
      }
    }
  } finally {
    await sink.close();
  }

  await File('output.srt').writeAsString(subMaker.getSrt());
}
```

### Discover and Filter Voices

```dart
import 'package:edge_tts_dart/edge_tts_dart.dart';

Future<void> main() async {
  final manager = await VoicesManager.create();

  final usFemale = manager.find(gender: 'Female', locale: 'en-US');
  for (final voice in usFemale) {
    print('${voice.shortName} (${voice.locale})');
  }

  final zhVoices = manager.find(language: 'zh');
  print('Available Chinese voices: ${zhVoices.length}');
}
```

### Proxy, Timeout, Retry, and Cancellation

```dart
import 'package:edge_tts_dart/edge_tts_dart.dart';

Future<void> main() async {
  final communicate = Communicate(
    text: 'Synthesizing over a proxy with custom timeouts and retries.',
    voice: 'en-US-AndrewMultilingualNeural',
    proxy: 'http://127.0.0.1:7890',
    connectTimeout: 10,
    receiveTimeout: 60,
    maxRetries: 2,
    retryDelay: 1.0,
  );

  // Call communicate.cancel() (or close()) from anywhere to abort
  // an in-flight handshake, retry backoff, or active audio stream.
  await communicate.save('output.mp3');
}
```

Additional runnable scripts are available in [example/](example/).

## API Reference

### `Communicate`

| Parameter | Type | Default | Description |
|---|---|---|---|
| `text` | `String` | required | Input text to synthesize |
| `voice` | `String?` | `en-US-EmmaMultilingualNeural` | Short voice name (e.g. `zh-CN-XiaoxiaoNeural`) or full Microsoft voice name |
| `rate` | `String` | `'+0%'` | Speech rate offset (`^[+-]\d+%$`) |
| `volume` | `String` | `'+0%'` | Volume offset (`^[+-]\d+%$`) |
| `pitch` | `String` | `'+0Hz'` | Pitch offset (`^[+-]\d+Hz$`) |
| `boundary` | `String` | `'SentenceBoundary'` | Metadata granularity: `'SentenceBoundary'` or `'WordBoundary'` |
| `proxy` | `String` | `''` | Optional HTTP/SOCKS proxy (e.g. `http://127.0.0.1:7890` or `SOCKS5 127.0.0.1:1080`) |
| `connectTimeout` | `int` | `10` | Connection and WebSocket handshake timeout in seconds |
| `receiveTimeout` | `int` | `60` | Idle receive timeout per WebSocket message in seconds |
| `maxRetries` | `int` | `2` | Maximum exponential-backoff retries on `ConnectionClosedBeforeAudio` |
| `retryDelay` | `double` | `1.0` | Base retry delay in seconds (doubles on each retry) |

**Methods & Properties**

- `Stream<TTSChunk> stream()` — Streams audio and boundary chunks (single-use per instance).
- `Future<void> save(String audioPath, {String? metadataPath})` — Writes MP3 audio and optional JSONL metadata.
- `Future<void> close()` / `Future<void> cancel()` — Aborts any active handshake, backoff delay, or stream.
- `bool get isClosed` — Whether the session has been closed.

### `listVoices` & `VoicesManager`

| Symbol | Signature | Description |
|---|---|---|
| `listVoices` | `Future<List<Voice>> listVoices({http.Client? client, String? proxy, Duration? timeout})` | Fetch all available voices |
| `VoicesManager.create` | `Future<VoicesManager> create({List<Voice>? customVoices, String? proxy, Duration? timeout})` | Initialize a searchable voice catalog |
| `VoicesManager.find` | `List<VoicesManagerVoice> find({String? name, String? shortName, String? gender, String? locale, String? language})` | Filter voices by one or more attributes |

### `SubMaker`

| Method | Description |
|---|---|
| `void feed(TTSChunk chunk)` | Append a `WordBoundary` or `SentenceBoundary` event |
| `String getSrt()` | Compose a sorted, reindexed SRT subtitle document |

### Exceptions

All library exceptions extend `EdgeTTSException`:

| Exception | Cause |
|---|---|
| `NoAudioReceived` | Request finished without audio, or input text was empty/whitespace |
| `ConnectionClosedBeforeAudio` | Subclass of `NoAudioReceived`; server closed before sending audio (retried automatically up to `maxRetries`) |
| `IncompleteAudio` | Server closed after sending partial audio without `turn.end` (truncated stream) |
| `WebSocketError` | Non-101 handshake response (exposes `statusCode` and `headers`) or socket error |
| `UnexpectedResponse` | Malformed binary/text protocol frame or unexpected content type |
| `UnknownResponse` | Unrecognized WebSocket message path or metadata type |
| `SkewAdjustmentError` | Missing or unparseable HTTP `Date` header during clock-skew correction |

## Testing & Development

```bash
# Run offline unit tests
dart test -x network

# Run full test suite (includes live Edge TTS API integration tests)
dart test

# Static analysis & formatting check
dart analyze
dart format --output=none --set-exit-if-changed .

# Generate LCOV coverage report (requires lcov for HTML output)
./test_with_coverage.sh
```

## More from [bitsbyteslab](https://bitsbyteslab.com)

<table>
  <tr>
    <td align="center" width="50%">
      <a href="https://apps.apple.com/app/id6802915035">
        <picture>
          <source media="(prefers-color-scheme: dark)" srcset="https://bitsbyteslab.com/badges/espresso-card-dark.svg" />
          <source media="(prefers-color-scheme: light)" srcset="https://bitsbyteslab.com/badges/espresso-card-light.svg" />
          <img alt="Download Espresso for iOS on the App Store — by bitsbyteslab" src="https://bitsbyteslab.com/badges/espresso-card-dark.svg" width="448" />
        </picture>
      </a>
    </td>
    <td align="center" width="50%">
      <a href="https://apps.apple.com/app/id6849510458">
        <picture>
          <source media="(prefers-color-scheme: dark)" srcset="https://bitsbyteslab.com/badges/photocleaner-card-dark.svg" />
          <source media="(prefers-color-scheme: light)" srcset="https://bitsbyteslab.com/badges/photocleaner-card-light.svg" />
          <img alt="Download PhotoCleaner for iOS on the App Store — by bitsbyteslab" src="https://bitsbyteslab.com/badges/photocleaner-card-dark.svg" width="448" />
        </picture>
      </a>
    </td>
  </tr>
</table>

## Acknowledgements

This library is a Dart port of [rany2/edge-tts](https://github.com/rany2/edge-tts).

## License

Licensed under the [LGPL-3.0](LICENSE) License.
