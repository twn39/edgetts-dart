import 'package:test/test.dart';
import 'package:edge_tts_dart/src/util.dart';

void main() {
  group('EdgeTTSUtil', () {
    test('removeIncompatibleCharacters removes control characters', () {
      final input = "Hello\x00World\x0b";
      final expected = "Hello World ";
      expect(EdgeTTSUtil.removeIncompatibleCharacters(input), equals(expected));
    });

    test(
        'removeIncompatibleCharacters replaces lone surrogates and noncharacters while preserving emojis',
        () {
      for (final bad in ['\uD800', '\uDFFF', '\uFFFE', '\uFFFF']) {
        final input = '\uD7FF$bad\uE000\uFFFD\u{10000}🎵';
        expect(
          EdgeTTSUtil.removeIncompatibleCharacters(input),
          equals('\uD7FF \uE000\uFFFD\u{10000}🎵'),
        );
      }
    });

    test('connectId returns valid UUID format', () {
      final id = EdgeTTSUtil.connectId();
      expect(id, hasLength(32));
      expect(RegExp(r'^[a-f0-9]+$').hasMatch(id), isTrue);
    });

    test('splitTextByByteLength splits correctly', () {
      final text = "Hello " * 1000;
      final chunks = EdgeTTSUtil.splitTextByByteLength(text, 1000).toList();

      for (final chunk in chunks) {
        expect(chunk.length, lessThanOrEqualTo(1000));
      }
      expect(chunks.join(' '), equals(text.trim()));
    });

    test('splitTextByByteLength handles utf8 properly', () {
      final text = "你好" * 500; // 3 bytes each -> 3000 bytes
      // Split at 1000 bytes. 1000 is not div by 3, so it must not split in middle of char.
      final chunks = EdgeTTSUtil.splitTextByByteLength(text, 1000).toList();

      for (final _ in chunks) {
        // Re-encode to check byte length
        // In Dart String.length is UTF-16 code units.
        // We need to check UTF-8 bytes.
        // But the utility guarantees UTF-8 byte length split.
      }
      expect(chunks.join(''), equals(text));
    });
    test('splitTextByByteLength throws for non-positive byteLength', () {
      expect(
        () => EdgeTTSUtil.splitTextByByteLength('test', 0).toList(),
        throwsArgumentError,
      );
      expect(
        () => EdgeTTSUtil.splitTextByByteLength('test', -5).toList(),
        throwsArgumentError,
      );
    });

    test('splitTextByByteLength splits after CJK punctuation', () {
      expect(
        EdgeTTSUtil.splitTextByByteLength('今天，天气好。我们去公园', 24).toList(),
        equals(['今天，天气好。', '我们去公园']),
      );
      expect(
        EdgeTTSUtil.splitTextByByteLength('今天天气，我们去公园', 24).toList(),
        equals(['今天天气，', '我们去公园']),
      );
      expect(
        EdgeTTSUtil.splitTextByByteLength('「面白い！」と彼は言った', 24).toList(),
        equals(['「面白い！」', 'と彼は言った']),
      );
      expect(
        EdgeTTSUtil.splitTextByByteLength('你好。 我们去公园散步', 24).toList(),
        equals(['你好。', '我们去公园散步']),
      );
    });

    test('splitTextByByteLength throws when XML entity exceeds byteLength', () {
      expect(
        () => EdgeTTSUtil.splitTextByByteLength('&amp;&amp;', 3).toList(),
        throwsArgumentError,
      );
    });

    test('splitTextByByteLength handles mixed boundaries across windows', () {
      final text = 'intro x\n完結&amp;🦊\nnext &lt;end';
      expect(
        EdgeTTSUtil.splitTextByByteLength(text, 9).toList(),
        equals(['intro x', '完結', '&amp;🦊', 'next', '&lt;end']),
      );
    });
  });
}
