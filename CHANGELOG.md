## 7.4.3

Aligned package version and protocol semantics with Python `edge-tts` 7.4.3.

- **Protocol & DRM:**
  - Upgraded `Sec-MS-GEC` authentication to v2 (`2-143.0.3650.75`) using the custom SHA-256 + CS64 implementation in `lib/src/sec_ms_gec.dart`.
  - Attached and refreshed `Sec-MS-GEC` / `Sec-MS-GEC-Version` query parameters on `listVoices()` requests.
  - Adjusted clock skew directly from HTTP 403 `Date` response headers on both WebSocket handshakes and `listVoices()`, with single-flight coalescing on fallback `EdgeHttpClient.syncClock()`.
- **Streaming Resilience & Error Semantics:**
  - Added `ConnectionClosedBeforeAudio` (subclass of `NoAudioReceived`) and `IncompleteAudio` exceptions carrying `closeCode` and `received` path diagnostics, plus structured `statusCode` / `headers` on `WebSocketError`.
  - Added automatic exponential-backoff retries (`maxRetries`, `retryDelay`) when the server closes before sending audio, audio truncation detection when `turn.end` is missing, and `NoAudioReceived` on empty/whitespace-only text.
  - Enforced strict CRLF/header validation in `MessageParser` (raising `UnexpectedResponse` on malformed frames).
  - Consolidated default WebSocket 101 upgrade into `EdgeHttpClient.connectWebSocket()` with full handshake timeout/abort, immediate cancellation during handshake and retry backoff, and safe `save()` file sink cleanup.
- **Text Processing, Voices & Subtitles:**
  - Added CJK punctuation splitting (with closing quotes/brackets), O(N) sliding-window UTF-8 byte chunking, and lone UTF-16 surrogate / `0xFFFE` / `0xFFFF` sanitization while preserving valid emoji surrogate pairs.
  - Added script-subtag voice normalization (e.g. `iu-Latn-CA-TaqqiqNeural`), immutable `final TTSConfig.voice`, `name`/`shortName` filtering on `VoicesManager.find()`, and CRLF/blank-line cleanup in `makeLegalContent()`.
- **Dependencies & Tooling:**
  - Raised minimum Dart SDK constraint to `^3.5.0`, upgraded `http`, `uuid`, `coverage`, `lints`, and `test`, and removed unused `crypto` and `intl` direct dependencies.
  - Added `dart_test.yaml` (`network` tag), `example/demo.dart`, and offline regression tests covering retries, truncation, timeouts, and cancellation.

## 0.4.0

- **Feat:** Added stream cancellation and lifecycle control via `Communicate.close()`, `Communicate.cancel()`, and `Communicate.isClosed`.
- **Refactor:** Optimized `HttpClient` lifecycle resource cleanup during WebSocket upgrade setup to prevent socket leaks.
- **Feat:** Added `receiveTimeout` stream enforcement on `Communicate` and optional `timeout` parameters to `listVoices()`, `VoicesManager.create()`, and `EdgeHttpClient.getWithRetry()`.
- **Test:** Added `@Tags(['network'])` to isolate live API integration tests in offline CI test runs.

## 0.3.1

- **Fix:** Synchronize audio offset compensation and text splitting logic with `edge-tts` 7.2.8.
  - Update audio offset calculation to use CBR audio bytes instead of cumulative metadata durations and padding, preventing timing drift in long texts.
  - Fix text splitting boundary calculations to safely handle edge cases where split boundary resolves to 0 or less, preventing potential crashes.
