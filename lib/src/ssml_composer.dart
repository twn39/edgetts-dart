import 'data_classes.dart';
import 'util.dart';

/// Utility class for composing WebSocket command and SSML request payloads.
class SSMLComposer {
  /// Build the `speech.config` JSON request payload.
  static String buildCommandConfig(TTSConfig config) {
    final wordBoundary = config.boundary == 'WordBoundary';
    final wd = wordBoundary ? 'true' : 'false';
    final sq = wordBoundary ? 'false' : 'true';

    return 'X-Timestamp:${EdgeTTSUtil.dateToString()}\r\n'
        'Content-Type:application/json; charset=utf-8\r\n'
        'Path:speech.config\r\n\r\n'
        '{"context":{"synthesis":{"audio":{"metadataoptions":{'
        '"sentenceBoundaryEnabled":"$sq","wordBoundaryEnabled":"$wd"'
        '},"outputFormat":"audio-24khz-48kbitrate-mono-mp3"}}}}\r\n';
  }

  /// Build the inner SSML XML markup for [config] and [escapedText].
  static String mkssml(TTSConfig config, String escapedText) {
    return "<speak version='1.0' xmlns='http://www.w3.org/2001/10/synthesis' xml:lang='en-US'>"
        "<voice name='${config.voice}'>"
        "<prosody pitch='${config.pitch}' rate='${config.rate}' volume='${config.volume}'>"
        "$escapedText"
        "</prosody>"
        "</voice>"
        "</speak>";
  }

  /// Build the `ssml` XML request payload.
  static String buildSsmlRequest(
      String connectId, TTSConfig config, String partialText) {
    final ssml = mkssml(config, partialText);
    return 'X-RequestId:$connectId\r\n'
        'Content-Type:application/ssml+xml\r\n'
        'X-Timestamp:${EdgeTTSUtil.dateToString()}Z\r\n'
        'Path:ssml\r\n\r\n'
        '$ssml';
  }
}
