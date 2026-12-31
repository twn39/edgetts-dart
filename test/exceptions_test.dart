import 'package:test/test.dart';
import 'package:edge_tts_dart/src/exceptions.dart';

void main() {
  group('Exceptions', () {
    test('EdgeTTSException toString', () {
      final e = EdgeTTSException('test error');
      expect(e.toString(), equals('EdgeTTSException: test error'));
      expect(e.message, equals('test error'));
    });

    test('NoAudioReceived', () {
      final e = NoAudioReceived(
        'no audio',
        closeCode: 1000,
        received: ['response', 'turn.start', 'turn.end'],
      );
      expect(e, isA<EdgeTTSException>());
      expect(e.toString(), contains('no audio'));
      expect(e.closeCode, equals(1000));
      expect(e.received, equals(['response', 'turn.start', 'turn.end']));
    });

    test('ConnectionClosedBeforeAudio extends NoAudioReceived', () {
      final e = ConnectionClosedBeforeAudio(
        'closed early',
        closeCode: 1006,
        received: ['response', 'turn.start'],
      );
      expect(e, isA<NoAudioReceived>());
      expect(e, isA<EdgeTTSException>());
      expect(e.closeCode, equals(1006));
      expect(e.received, equals(['response', 'turn.start']));
    });

    test('IncompleteAudio', () {
      final e = IncompleteAudio(
        'truncated',
        closeCode: 1006,
        received: ['response', 'turn.start'],
      );
      expect(e, isA<EdgeTTSException>());
      expect(e, isNot(isA<NoAudioReceived>()));
      expect(e.closeCode, equals(1006));
      expect(e.received, equals(['response', 'turn.start']));
    });

    test('UnexpectedResponse', () {
      final e = UnexpectedResponse('unexpected');
      expect(e, isA<EdgeTTSException>());
      expect(e.toString(), contains('unexpected'));
    });

    test('UnknownResponse', () {
      final e = UnknownResponse('unknown');
      expect(e, isA<EdgeTTSException>());
      expect(e.toString(), contains('unknown'));
    });

    test('WebSocketError', () {
      final e = WebSocketError(
        'ws error',
        statusCode: 403,
        headers: {'Date': 'Wed, 21 Oct 2015 07:28:00 GMT'},
      );
      expect(e, isA<EdgeTTSException>());
      expect(e.toString(), contains('ws error'));
      expect(e.statusCode, equals(403));
      expect(e.headers?['Date'], equals('Wed, 21 Oct 2015 07:28:00 GMT'));
    });

    test('SkewAdjustmentError', () {
      final e = SkewAdjustmentError('skew error');
      expect(e, isA<EdgeTTSException>());
      expect(e.toString(), contains('skew error'));
    });
  });
}
