import 'dart:async';
import 'dart:convert';
import 'package:test/test.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:edge_tts_dart/src/communicate.dart';
import 'package:edge_tts_dart/src/drm.dart';
import 'package:edge_tts_dart/src/exceptions.dart';
import 'package:edge_tts_dart/src/util.dart';
import 'package:edge_tts_dart/src/data_classes.dart';

class _FakeWebSocketSink implements WebSocketSink {
  final List<dynamic> sent = [];
  final Completer<void> _doneCompleter = Completer<void>();

  @override
  void add(dynamic data) {
    sent.add(data);
  }

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future addStream(Stream stream) async {
    await for (final event in stream) {
      sent.add(event);
    }
  }

  @override
  Future close([int? closeCode, String? closeReason]) async {
    if (!_doneCompleter.isCompleted) {
      _doneCompleter.complete();
    }
  }

  @override
  Future get done => _doneCompleter.future;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeWebSocketChannel implements WebSocketChannel {
  final List<dynamic> _messages;
  final int? _closeCode;
  final _FakeWebSocketSink _sink = _FakeWebSocketSink();

  _FakeWebSocketChannel(this._messages, {int? closeCode = 1006})
      : _closeCode = closeCode;

  @override
  Stream get stream => Stream<dynamic>.fromIterable(_messages);

  @override
  WebSocketSink get sink => _sink;

  @override
  int? get closeCode => _closeCode;

  @override
  String? get closeReason => null;

  @override
  String? get protocol => null;

  @override
  Future<void> get ready => Future<void>.value();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

String _textMsg(String path) => 'X-RequestId:abc\r\nPath:$path\r\n\r\n{}';

List<int> _audioMsg([List<int> data = const [1, 2, 3, 4]]) {
  final headers = utf8
      .encode('X-RequestId:abc\r\nContent-Type:audio/mpeg\r\nPath:audio\r\n');
  return [
    (headers.length >> 8) & 0xFF,
    headers.length & 0xFF,
    ...headers,
    ...data
  ];
}

void main() {
  setUp(() {
    DRM.clockSkewSeconds = 0.0;
  });

  group('XML escape/unescape', () {
    test('xmlEscape escapes special characters', () {
      expect(xmlEscape('Hello & World'), equals('Hello &amp; World'));
      expect(xmlEscape('<tag>'), equals('&lt;tag&gt;'));
      expect(xmlEscape('a & b < c > d'), equals('a &amp; b &lt; c &gt; d'));
    });

    test('xmlEscape handles no special characters', () {
      expect(xmlEscape('Hello World'), equals('Hello World'));
    });

    test('xmlUnescape reverses xmlEscape', () {
      final original = 'Hello & World < > test';
      expect(xmlUnescape(xmlEscape(original)), equals(original));
    });

    test('xmlUnescape handles entities', () {
      expect(xmlUnescape('&lt;tag&gt;'), equals('<tag>'));
      expect(xmlUnescape('a &amp; b'), equals('a & b'));
    });
  });

  group('Communicate boundary wiring', () {
    test('TTSConfig boundary defaults to SentenceBoundary', () {
      final config = TTSConfig(
        voice: 'en-US-AriaNeural',
        rate: '+0%',
        volume: '+0%',
        pitch: '+0Hz',
      );
      expect(config.boundary, equals('SentenceBoundary'));
    });

    test('TTSConfig boundary can be set to WordBoundary', () {
      final config = TTSConfig(
        voice: 'en-US-AriaNeural',
        rate: '+0%',
        volume: '+0%',
        pitch: '+0Hz',
        boundary: 'WordBoundary',
      );
      expect(config.boundary, equals('WordBoundary'));
    });
  });

  group('Communicate argument validation', () {
    test('rejects non-positive timeouts and invalid retry settings', () {
      expect(() => Communicate(text: 'hi', connectTimeout: 0),
          throwsArgumentError);
      expect(() => Communicate(text: 'hi', receiveTimeout: -1),
          throwsArgumentError);
      expect(
          () => Communicate(text: 'hi', maxRetries: -1), throwsArgumentError);
      expect(
          () => Communicate(text: 'hi', retryDelay: -0.1), throwsArgumentError);
      expect(() => Communicate(text: 'hi', retryDelay: double.nan),
          throwsArgumentError);
      expect(() => Communicate(text: 'hi', retryDelay: double.infinity),
          throwsArgumentError);
    });
  });

  group('adjustSplitPointForXmlEntity loop', () {
    test('handles multiple unterminated entities', () {
      // Text like "text &amp; more &lt" where the last entity is unterminated
      final text = 'text &amp; more &lt';
      final bytes = utf8.encode(text);

      // Split at end of text should move to before the unterminated '&lt'
      final chunks =
          EdgeTTSUtil.splitTextByByteLength(text, bytes.length).toList();
      // Should not crash and produce valid output
      expect(chunks.join(''), equals(text));
    });

    test('does not break terminated entities', () {
      final text = 'a &amp; b &lt; c';
      final bytes = utf8.encode(text);

      final chunks =
          EdgeTTSUtil.splitTextByByteLength(text, bytes.length).toList();
      expect(chunks.length, equals(1));
      expect(chunks[0], equals(text));
    });
  });

  group('Communicate stream state', () {
    test('calling stream twice throws StateError when listened to', () async {
      final communicate = Communicate(
        text: 'Hello',
        channelFactory: (uri, headers) async => _FakeWebSocketChannel([
          _textMsg('response'),
          _textMsg('turn.start'),
          _audioMsg(),
          _textMsg('turn.end'),
        ]),
      );
      await communicate.stream().drain<void>();
      expect(communicate.stream().drain<void>(), throwsStateError);
    });
  });

  group('Communicate streaming & retry semantics', () {
    final complete = [
      _textMsg('response'),
      _textMsg('turn.start'),
      _audioMsg([10, 20, 30]),
      _textMsg('turn.end'),
    ];
    final closedEarly = [_textMsg('response'), _textMsg('turn.start')];
    final truncated = [
      _textMsg('response'),
      _textMsg('turn.start'),
      _audioMsg([10, 20]),
    ];
    final noAudio = [
      _textMsg('response'),
      _textMsg('turn.start'),
      _textMsg('turn.end'),
    ];

    test('complete response yields audio bytes cleanly', () async {
      var connections = 0;
      final comm = Communicate(
        text: 'hi',
        channelFactory: (uri, headers) async {
          connections++;
          return _FakeWebSocketChannel(complete);
        },
      );

      final chunks = await comm.stream().toList();
      expect(connections, equals(1));
      expect(chunks, hasLength(1));
      expect(chunks.first.audioData, equals([10, 20, 30]));
    });

    test('early close is retried with exponential backoff', () async {
      final responses = [closedEarly, closedEarly, complete];
      var index = 0;
      final sleeps = <Duration>[];

      final comm = Communicate(
        text: 'hi',
        retryDelay: 0.5,
        delay: (d) async => sleeps.add(d),
        channelFactory: (uri, headers) async =>
            _FakeWebSocketChannel(responses[index++]),
      );

      final chunks = await comm.stream().toList();
      expect(index, equals(3));
      expect(chunks.first.audioData, equals([10, 20, 30]));
      expect(
        sleeps,
        equals([
          const Duration(milliseconds: 500),
          const Duration(seconds: 1),
        ]),
      );
    });

    test('early close throws ConnectionClosedBeforeAudio after maxRetries',
        () async {
      final responses = [closedEarly, closedEarly];
      var index = 0;

      final comm = Communicate(
        text: 'hi',
        maxRetries: 1,
        retryDelay: 0.0,
        delay: (_) async {},
        channelFactory: (uri, headers) async =>
            _FakeWebSocketChannel(responses[index++], closeCode: 1006),
      );

      await expectLater(
        comm.stream().toList(),
        throwsA(
          isA<ConnectionClosedBeforeAudio>()
              .having((e) => e, 'is NoAudioReceived', isA<NoAudioReceived>())
              .having((e) => e.closeCode, 'closeCode', equals(1006))
              .having(
                (e) => e.received,
                'received',
                equals(['response', 'turn.start']),
              ),
        ),
      );
      expect(index, equals(2));
    });

    test('maxRetries 0 disables retries on early close', () async {
      var connections = 0;
      final comm = Communicate(
        text: 'hi',
        maxRetries: 0,
        channelFactory: (uri, headers) async {
          connections++;
          return _FakeWebSocketChannel(closedEarly);
        },
      );

      await expectLater(
        comm.stream().toList(),
        throwsA(isA<ConnectionClosedBeforeAudio>()),
      );
      expect(connections, equals(1));
    });

    test('truncated audio throws IncompleteAudio without retrying', () async {
      var connections = 0;
      final comm = Communicate(
        text: 'hi',
        channelFactory: (uri, headers) async {
          connections++;
          return _FakeWebSocketChannel(truncated, closeCode: 1006);
        },
      );

      await expectLater(
        comm.stream().toList(),
        throwsA(
          isA<IncompleteAudio>()
              .having((e) => e.closeCode, 'closeCode', equals(1006)),
        ),
      );
      expect(connections, equals(1));
    });

    test('turn.end without audio throws NoAudioReceived without retrying',
        () async {
      var connections = 0;
      final comm = Communicate(
        text: 'hi',
        channelFactory: (uri, headers) async {
          connections++;
          return _FakeWebSocketChannel(noAudio, closeCode: null);
        },
      );

      await expectLater(
        comm.stream().toList(),
        throwsA(
          isA<NoAudioReceived>()
              .having((e) => e, 'not early close',
                  isNot(isA<ConnectionClosedBeforeAudio>()))
              .having(
                (e) => e.received,
                'received',
                equals(['response', 'turn.start', 'turn.end']),
              ),
        ),
      );
      expect(connections, equals(1));
    });

    test('blank or control-only text throws NoAudioReceived without connecting',
        () async {
      for (final blank in ['', ' \r\n\t', '\x0b']) {
        var connections = 0;
        final comm = Communicate(
          text: blank,
          channelFactory: (uri, headers) async {
            connections++;
            return _FakeWebSocketChannel(complete);
          },
        );

        await expectLater(
          comm.stream().toList(),
          throwsA(isA<NoAudioReceived>()),
        );
        expect(connections, equals(0));
      }
    });

    test(
        '403 handshake adjusts clock skew from response Date header and retries',
        () async {
      final uris = <Uri>[];
      final comm = Communicate(
        text: 'hi',
        channelFactory: (uri, headers) async {
          uris.add(uri);
          if (uris.length == 1) {
            throw WebSocketError(
              'Handshake failed with status 403',
              statusCode: 403,
              headers: {'Date': 'Tue, 14 Nov 2023 22:13:20 GMT'},
            );
          }
          return _FakeWebSocketChannel(complete);
        },
      );

      final chunks = await comm.stream().toList();
      expect(chunks, hasLength(1));
      expect(uris, hasLength(2));
      expect(DRM.clockSkewSeconds, isNot(equals(0.0)));
      expect(
        uris[0].queryParameters['Sec-MS-GEC'],
        isNot(equals(uris[1].queryParameters['Sec-MS-GEC'])),
      );
    });
  });
}
