import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'client.dart';
import 'constants.dart';
import 'data_classes.dart';
import 'drm.dart';
import 'exceptions.dart';
import 'message_parser.dart';
import 'ssml_composer.dart';
import 'util.dart';

/// Factory signature for creating a [WebSocketChannel] (useful for custom transport or testing).
typedef WebSocketChannelFactory = Future<WebSocketChannel> Function(
  Uri uri,
  Map<String, String> headers,
);

/// Internal state for TTS streaming across multiple SSML requests.
class _CommunicateState {
  String partialText = '';
  double offsetCompensation = 0.0;
  double lastDurationOffset = 0.0;
  bool streamWasCalled = false;
  int chunkAudioBytes = 0;
  int cumulativeAudioBytes = 0;
}

void _checkResponse(
  List<String> received, {
  required bool turnEnded,
  required bool audioWasReceived,
  required int? closeCode,
}) {
  if (!turnEnded) {
    final details = 'close code $closeCode, received: '
        '${received.isNotEmpty ? received.join(', ') : 'nothing'}';
    if (audioWasReceived) {
      throw IncompleteAudio(
        'The service closed the connection before it finished '
        'sending the audio, so the audio is truncated ($details). '
        'See ${Constants.troubleshootingUrl}',
        closeCode: closeCode,
        received: received,
      );
    }
    throw ConnectionClosedBeforeAudio(
      'The service closed the connection before sending any audio '
      '($details). This is usually a temporary problem with the '
      'voice on the service side, or rate limiting or blocking of '
      'your IP address; try again later, or use a different voice '
      'or network. See ${Constants.troubleshootingUrl}',
      closeCode: closeCode,
      received: received,
    );
  }
  if (!audioWasReceived) {
    throw NoAudioReceived(
      'The service finished the request without sending any audio. '
      'The voice may not be able to speak this text (for example, '
      'characters it can\'t pronounce) or may be unavailable. '
      'See ${Constants.troubleshootingUrl}',
      received: received,
    );
  }
}

class Communicate {
  final String text;
  final String voice;
  final String rate;
  final String volume;
  final String pitch;
  final String boundary;
  final String proxy;
  final int connectTimeout;
  final int receiveTimeout;
  final int maxRetries;
  final double retryDelay;
  final TTSConfig ttsConfig;
  final WebSocketChannelFactory? _channelFactory;
  final Future<void> Function(Duration) _delay;
  final _CommunicateState _state = _CommunicateState();
  final Completer<void> _closeCompleter = Completer<void>();
  bool _isClosed = false;
  WebSocketChannel? _activeChannel;

  Communicate({
    required this.text,
    String? voice,
    String rate = '+0%',
    String volume = '+0%',
    String pitch = '+0Hz',
    String boundary = 'SentenceBoundary',
    this.proxy = '',
    this.connectTimeout = 10,
    this.receiveTimeout = 60,
    this.maxRetries = 2,
    this.retryDelay = 1.0,
    WebSocketChannelFactory? channelFactory,
    Future<void> Function(Duration)? delay,
  })  : voice = voice ?? Constants.defaultVoice,
        rate = rate,
        volume = volume,
        pitch = pitch,
        boundary = boundary,
        _channelFactory = channelFactory,
        _delay = delay ?? Future<void>.delayed,
        ttsConfig = TTSConfig(
          voice: voice ?? Constants.defaultVoice,
          rate: rate,
          volume: volume,
          pitch: pitch,
          boundary: boundary,
        ) {
    if (connectTimeout <= 0) {
      throw ArgumentError('connectTimeout must be a positive int');
    }
    if (receiveTimeout <= 0) {
      throw ArgumentError('receiveTimeout must be a positive int');
    }
    if (maxRetries < 0) {
      throw ArgumentError('maxRetries must be a non-negative int');
    }
    if (!retryDelay.isFinite || retryDelay < 0) {
      throw ArgumentError('retryDelay must be a non-negative finite number');
    }
  }

  /// Whether this [Communicate] session has been closed or cancelled.
  bool get isClosed => _isClosed;

  /// Programmatically close and abort any active network streaming operations.
  Future<void> close() async {
    if (_isClosed) return;
    _isClosed = true;
    if (!_closeCompleter.isCompleted) {
      _closeCompleter.complete();
    }
    final channel = _activeChannel;
    _activeChannel = null;
    if (channel != null) {
      await channel.sink.close();
    }
  }

  /// Alias for [close].
  Future<void> cancel() => close();

  /// Stream audio chunks and metadata from the TTS service.
  ///
  /// Can only be called once per [Communicate] instance.
  ///
  /// Yields [TTSChunk] objects with type "audio", "WordBoundary", or
  /// "SentenceBoundary".
  Stream<TTSChunk> stream() async* {
    if (_state.streamWasCalled) {
      throw StateError('stream can only be called once.');
    }
    _state.streamWasCalled = true;

    final escapedText =
        xmlEscape(EdgeTTSUtil.removeIncompatibleCharacters(text));
    final texts = EdgeTTSUtil.splitTextByByteLength(escapedText, 4096);

    for (final partialText in texts) {
      if (_isClosed) break;
      _state.partialText = partialText;

      bool drmRetried = false;
      int retries = 0;
      while (!_isClosed) {
        _state.chunkAudioBytes = 0;
        bool yielded = false;
        try {
          await for (final message in _stream()) {
            if (_isClosed) break;
            yielded = true;
            yield message;
          }
          break;
        } on WebSocketError catch (e) {
          if (_isClosed) break;
          if (e.statusCode != 403 || drmRetried) rethrow;
          drmRetried = true;
          final headers = e.headers;
          if (headers != null &&
              headers.keys.any((k) => k.toLowerCase() == 'date')) {
            DRM.handleClientResponseError(403, headers);
          } else {
            await _syncClock();
          }
        } on ConnectionClosedBeforeAudio {
          if (_isClosed) break;
          if (yielded || retries >= maxRetries) rethrow;
          final delaySeconds = retryDelay * (1 << retries);
          await Future.any<void>([
            _delay(Duration(microseconds: (delaySeconds * 1000000).round())),
            _closeCompleter.future,
          ]);
          if (_isClosed) break;
          retries++;
        } catch (e) {
          if (_isClosed) break;
          if (!drmRetried && e.toString().contains('403')) {
            drmRetried = true;
            await _syncClock();
            continue;
          }
          rethrow;
        }
      }
    }

    if (!_isClosed && _state.partialText.isEmpty) {
      throw NoAudioReceived(
        'The text is empty or contains only whitespace, so there is nothing '
        'to speak. See ${Constants.troubleshootingUrl}',
      );
    }
  }

  Future<void> _syncClock() async {
    final client = EdgeHttpClient.createClient(proxy: proxy);
    try {
      await EdgeHttpClient.syncClock(
        client,
        timeout: Duration(seconds: connectTimeout),
      );
    } finally {
      client.close();
    }
  }

  void _compensateOffset() {
    _state.cumulativeAudioBytes += _state.chunkAudioBytes;
    _state.offsetCompensation = (_state.cumulativeAudioBytes *
            8 *
            Constants.ticksPerSecond ~/
            Constants.mp3BitrateBps)
        .toDouble();
    _state.chunkAudioBytes = 0;
  }

  Future<WebSocketChannel> _connectWebSocket(
    Uri uri,
    Map<String, String> headers,
  ) {
    final factory = _channelFactory;
    if (factory != null) {
      return factory(uri, headers);
    }
    return EdgeHttpClient.connectWebSocket(
      uri,
      headers,
      proxy: proxy,
      connectTimeout: Duration(seconds: connectTimeout),
      cancelTrigger: _closeCompleter.future,
    );
  }

  Stream<TTSChunk> _stream() async* {
    if (_isClosed) return;

    final connId = EdgeTTSUtil.connectId();
    final secMsGec = DRM.generateSecMsGec();

    final uri = Uri(
      scheme: 'wss',
      host: 'speech.platform.bing.com',
      port: 443,
      path: '/consumer/speech/synthesize/readaloud/edge/v1',
      queryParameters: {
        'TrustedClientToken': Constants.trustedClientToken,
        'ConnectionId': connId,
        'Sec-MS-GEC': secMsGec,
        'Sec-MS-GEC-Version': Constants.secMsGecVersion,
      },
    );
    final headers = DRM.headersWithMuid(Constants.wssHeaders);
    headers.remove('Sec-WebSocket-Version');

    final channel = await _connectWebSocket(uri, headers);
    if (_isClosed) {
      await channel.sink.close();
      return;
    }
    _activeChannel = channel;

    bool audioWasReceived = false;
    bool turnEnded = false;
    final receivedPaths = <String>[];

    try {
      channel.sink.add(SSMLComposer.buildCommandConfig(ttsConfig));
      channel.sink.add(
          SSMLComposer.buildSsmlRequest(connId, ttsConfig, _state.partialText));

      final messageStream = channel.stream.timeout(
        Duration(seconds: receiveTimeout),
        onTimeout: (sink) {
          sink.addError(TimeoutException(
              'Receive timeout after $receiveTimeout seconds waiting for TTS data'));
          sink.close();
        },
      );

      await for (final message in messageStream) {
        if (_isClosed) break;
        if (message is String) {
          final result = MessageParser.parseTextMessage(
              message, _state.offsetCompensation);
          if (result.path.isNotEmpty) {
            receivedPaths.add(result.path);
          }
          if (result.chunk != null) {
            yield result.chunk!;
            _state.lastDurationOffset = result.chunk!.metadata!.offset +
                result.chunk!.metadata!.duration;
          } else if (result.isTurnEnd) {
            _compensateOffset();
            turnEnded = true;
            break;
          }
        } else if (message is List<int>) {
          final audioData = MessageParser.parseBinaryMessage(message);
          if (audioData != null) {
            audioWasReceived = true;
            _state.chunkAudioBytes += audioData.length;
            yield TTSChunk(type: 'audio', audioData: audioData);
          }
        }
      }

      if (!_isClosed) {
        _checkResponse(
          receivedPaths,
          turnEnded: turnEnded,
          audioWasReceived: audioWasReceived,
          closeCode: channel.closeCode,
        );
      }
    } finally {
      _activeChannel = null;
      await channel.sink.close();
    }
  }

  /// Save audio to a file, optionally saving metadata to another file.
  ///
  /// This calls [stream] internally, so it can only be called once.
  Future<void> save(String audioPath, {String? metadataPath}) async {
    IOSink? audioFile;
    IOSink? metadataFile;

    try {
      audioFile = File(audioPath).openWrite();
      if (metadataPath != null) {
        metadataFile = File(metadataPath).openWrite();
      }

      await for (final chunk in stream()) {
        if (chunk.type == 'audio') {
          audioFile.add(chunk.audioData!);
        } else if (metadataFile != null &&
            (chunk.type == 'WordBoundary' ||
                chunk.type == 'SentenceBoundary')) {
          metadataFile.writeln(jsonEncode(chunk.metadata!.toJson()));
        }
      }
    } finally {
      await audioFile?.close();
      await metadataFile?.close();
    }
  }
}
