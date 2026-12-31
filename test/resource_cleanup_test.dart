import 'dart:async';
import 'dart:io';
import 'package:test/test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:edge_tts_dart/edge_tts_dart.dart';
import 'package:edge_tts_dart/src/client.dart';
import 'package:edge_tts_dart/src/drm.dart';

class _EmptySink implements WebSocketSink {
  @override
  void add(dynamic data) {}
  @override
  void addError(Object error, [StackTrace? stackTrace]) {}
  @override
  Future addStream(Stream stream) async {}
  @override
  Future close([int? closeCode, String? closeReason]) async {}
  @override
  Future get done => Future<void>.value();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _EarlyCloseChannel implements WebSocketChannel {
  final _sink = _EmptySink();
  @override
  Stream get stream => Stream<dynamic>.fromIterable([
        'X-RequestId:abc\r\nPath:response\r\n\r\n{}',
      ]);
  @override
  WebSocketSink get sink => _sink;
  @override
  int? get closeCode => 1006;
  @override
  String? get closeReason => null;
  @override
  String? get protocol => null;
  @override
  Future<void> get ready => Future<void>.value();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  tearDown(() {
    DRM.clockSkewSeconds = 0.0;
  });

  group('Resource Cleanup & Timeout Tests', () {
    test('listVoices respects timeout duration and throws TimeoutException',
        () async {
      final slowClient = MockClient((request) async {
        await Future.delayed(const Duration(milliseconds: 500));
        return http.Response('[]', 200);
      });

      expect(
        () => listVoices(
          client: slowClient,
          timeout: const Duration(milliseconds: 100),
        ),
        throwsA(isA<TimeoutException>()),
      );
    });

    test('Communicate supports close() and cancel() lifecycle control',
        () async {
      final comm = Communicate(
        text: 'Test cancellation lifecycle',
        connectTimeout: 1,
        receiveTimeout: 1,
      );

      expect(comm.isClosed, isFalse);
      expect(comm.receiveTimeout, equals(1));
      expect(comm.connectTimeout, equals(1));

      await comm.close();
      expect(comm.isClosed, isTrue);

      // Verify idempotency
      await comm.cancel();
      expect(comm.isClosed, isTrue);
    });

    test('EdgeHttpClient.syncClock coalesces concurrent calls', () async {
      var requestCount = 0;
      final client = MockClient((request) async {
        requestCount++;
        await Future<void>.delayed(const Duration(milliseconds: 80));
        return http.Response(
          'OK',
          200,
          headers: {'date': 'Tue, 14 Nov 2023 22:13:20 GMT'},
        );
      });

      await Future.wait([
        EdgeHttpClient.syncClock(client),
        EdgeHttpClient.syncClock(client),
        EdgeHttpClient.syncClock(client),
      ]);

      expect(requestCount, equals(1));
    });

    test('EdgeHttpClient.connectWebSocket aborts stalled handshake on timeout',
        () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final accepted = <Socket>[];
      final sub = server.listen(accepted.add);

      try {
        final uri = Uri.parse('ws://127.0.0.1:${server.port}/stalled');
        await expectLater(
          EdgeHttpClient.connectWebSocket(
            uri,
            const {},
            connectTimeout: const Duration(milliseconds: 150),
          ),
          throwsA(isA<TimeoutException>()),
        );
      } finally {
        for (final s in accepted) {
          s.destroy();
        }
        await sub.cancel();
        await server.close();
      }
    });

    test('EdgeHttpClient.connectWebSocket aborts stalled handshake on cancel',
        () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final accepted = <Socket>[];
      final sub = server.listen(accepted.add);
      final cancelCompleter = Completer<void>();

      try {
        final uri = Uri.parse('ws://127.0.0.1:${server.port}/cancel');
        final sw = Stopwatch()..start();
        Timer(const Duration(milliseconds: 80), cancelCompleter.complete);

        await expectLater(
          EdgeHttpClient.connectWebSocket(
            uri,
            const {},
            connectTimeout: const Duration(seconds: 10),
            cancelTrigger: cancelCompleter.future,
          ),
          throwsA(anything),
        );
        sw.stop();
        expect(sw.elapsedMilliseconds, lessThan(2000));
      } finally {
        for (final s in accepted) {
          s.destroy();
        }
        await sub.cancel();
        await server.close();
      }
    });

    test('Communicate.close() immediately interrupts retry backoff delay',
        () async {
      final backoffStarted = Completer<void>();
      final comm = Communicate(
        text: 'hi',
        maxRetries: 2,
        retryDelay: 30.0,
        delay: (d) {
          if (!backoffStarted.isCompleted) backoffStarted.complete();
          return Future<void>.delayed(d);
        },
        channelFactory: (uri, headers) async => _EarlyCloseChannel(),
      );

      final sw = Stopwatch()..start();
      final streamFuture = comm.stream().toList();
      await backoffStarted.future;
      await comm.close();
      final chunks = await streamFuture;
      sw.stop();

      expect(chunks, isEmpty);
      expect(sw.elapsedMilliseconds, lessThan(1000));
    });
  });
}
