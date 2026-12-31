class EdgeTTSException implements Exception {
  final String message;
  EdgeTTSException(this.message);

  @override
  String toString() => "EdgeTTSException: $message";
}

class NoAudioReceived extends EdgeTTSException {
  final int? closeCode;
  final List<String> received;

  NoAudioReceived(
    super.message, {
    this.closeCode,
    List<String> received = const [],
  }) : received = List.unmodifiable(received);
}

class ConnectionClosedBeforeAudio extends NoAudioReceived {
  ConnectionClosedBeforeAudio(
    super.message, {
    super.closeCode,
    super.received,
  });
}

class IncompleteAudio extends EdgeTTSException {
  final int? closeCode;
  final List<String> received;

  IncompleteAudio(
    super.message, {
    this.closeCode,
    List<String> received = const [],
  }) : received = List.unmodifiable(received);
}

class UnexpectedResponse extends EdgeTTSException {
  UnexpectedResponse(super.message);
}

class UnknownResponse extends EdgeTTSException {
  UnknownResponse(super.message);
}

class WebSocketError extends EdgeTTSException {
  final int? statusCode;
  final Map<String, String>? headers;

  WebSocketError(
    super.message, {
    this.statusCode,
    this.headers,
  });
}

class SkewAdjustmentError extends EdgeTTSException {
  SkewAdjustmentError(super.message);
}
