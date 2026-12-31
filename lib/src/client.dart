import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'constants.dart';
import 'drm.dart';
import 'exceptions.dart';

/// Centralized HTTP & WebSocket transport manager with proxy support and DRM clock skew correction.
class EdgeHttpClient {
  static Future<void>? _inFlightSync;

  /// Format proxy input string into PAC format for [HttpClient.findProxy].
  static String formatProxy(String proxy) {
    var cleaned = proxy.trim();
    if (cleaned.startsWith('http://')) {
      cleaned = cleaned.substring(7);
    } else if (cleaned.startsWith('https://')) {
      cleaned = cleaned.substring(8);
    }
    if (cleaned.startsWith('PROXY ') ||
        cleaned.startsWith('SOCKS') ||
        cleaned.startsWith('DIRECT')) {
      return cleaned;
    }
    return 'PROXY $cleaned';
  }

  static HttpClient _createIoHttpClient({
    String? proxy,
    Duration? connectionTimeout,
  }) {
    final ioClient = HttpClient();
    if (connectionTimeout != null) {
      ioClient.connectionTimeout = connectionTimeout;
    }
    if (proxy != null && proxy.trim().isNotEmpty) {
      final formattedProxy = formatProxy(proxy);
      ioClient.findProxy = (uri) => formattedProxy;
    }
    return ioClient;
  }

  /// Create an [http.Client] configured with native proxy settings.
  static http.Client createClient({String? proxy}) {
    return IOClient(_createIoHttpClient(proxy: proxy));
  }

  /// Connect to a WebSocket endpoint via manual HTTP 101 upgrade so non-101
  /// responses (such as 403) retain their HTTP status code and headers.
  static Future<WebSocketChannel> connectWebSocket(
    Uri uri,
    Map<String, String> headers, {
    String? proxy,
    Duration connectTimeout = const Duration(seconds: 10),
    Future<void>? cancelTrigger,
  }) async {
    final client = _createIoHttpClient(
      proxy: proxy,
      connectionTimeout: connectTimeout,
    );
    var upgraded = false;
    var cancelled = false;
    HttpClientRequest? activeRequest;

    cancelTrigger?.whenComplete(() {
      cancelled = true;
      if (!upgraded) {
        activeRequest?.abort();
        client.close(force: true);
      }
    });

    try {
      final httpUri = uri.replace(
        scheme: uri.scheme == 'ws' ? 'http' : 'https',
      );
      final request =
          await client.getUrl(httpUri).timeout(connectTimeout, onTimeout: () {
        client.close(force: true);
        throw TimeoutException(
          'Connection timeout after ${connectTimeout.inSeconds}s opening WebSocket',
          connectTimeout,
        );
      });
      activeRequest = request;

      if (cancelled) {
        request.abort();
        throw WebSocketError('WebSocket connection cancelled');
      }

      headers.forEach((name, value) {
        request.headers.set(name, value);
      });
      request.headers.set('Connection', 'Upgrade');
      request.headers.set('Upgrade', 'websocket');
      request.headers.set('Sec-WebSocket-Version', '13');

      final rng = Random.secure();
      final keyBytes = List<int>.generate(16, (_) => rng.nextInt(256));
      request.headers.set('Sec-WebSocket-Key', base64.encode(keyBytes));

      final response = await request.close().timeout(
        connectTimeout,
        onTimeout: () {
          final error = TimeoutException(
            'Handshake timeout after ${connectTimeout.inSeconds}s waiting for 101 response',
            connectTimeout,
          );
          request.abort(error);
          throw error;
        },
      );

      if (response.statusCode != 101) {
        final responseHeaders = <String, String>{};
        response.headers.forEach((name, values) {
          if (values.isNotEmpty) {
            responseHeaders[name] = values.join(', ');
          }
        });
        final body = await response
            .transform(utf8.decoder)
            .join()
            .timeout(connectTimeout, onTimeout: () => '');
        throw WebSocketError(
          'Handshake failed with status ${response.statusCode}: $body',
          statusCode: response.statusCode,
          headers: responseHeaders,
        );
      }

      final detachedSocket = await response.detachSocket();
      if (cancelled) {
        detachedSocket.destroy();
        throw WebSocketError('WebSocket connection cancelled');
      }

      upgraded = true;
      final socket =
          WebSocket.fromUpgradedSocket(detachedSocket, serverSide: false);
      return IOWebSocketChannel(socket);
    } finally {
      client.close(force: !upgraded);
    }
  }

  static Uri _buildRequestUri(String url, bool appendSecMsGec) {
    final baseUri = Uri.parse(url);
    if (!appendSecMsGec) return baseUri;
    return baseUri.replace(
      queryParameters: {
        ...baseUri.queryParameters,
        'Sec-MS-GEC': DRM.generateSecMsGec(),
        'Sec-MS-GEC-Version': Constants.secMsGecVersion,
      },
    );
  }

  /// Perform a GET request with DRM headers and automatic 403 clock-skew synchronization retry.
  static Future<http.Response> getWithRetry(
    http.Client client,
    String url, {
    Map<String, String>? baseHeaders,
    Duration? timeout,
    bool appendSecMsGec = false,
  }) async {
    Future<http.Response> doGet() {
      final uri = _buildRequestUri(url, appendSecMsGec);
      final reqHeaders =
          DRM.headersWithMuid(baseHeaders ?? Constants.voiceHeaders);
      final req = client.get(uri, headers: reqHeaders);
      return timeout != null ? req.timeout(timeout) : req;
    }

    try {
      final response = await doGet();
      if (response.statusCode == 403) {
        DRM.handleClientResponseError(response.statusCode, response.headers);
        return await doGet();
      }
      return response;
    } on http.ClientException catch (e) {
      if (!e.message.contains('403')) rethrow;
      await syncClock(client, timeout: timeout);
      return await doGet();
    }
  }

  /// Sync client-server clock skew by fetching HTTP Date headers.
  ///
  /// Concurrent calls coalesce onto a single in-flight request.
  static Future<void> syncClock(
    http.Client client, {
    Map<String, String>? headers,
    Duration? timeout,
  }) {
    final existing = _inFlightSync;
    if (existing != null) return existing;

    final future = _doSyncClock(client, headers: headers, timeout: timeout);
    _inFlightSync = future;
    return future.whenComplete(() {
      if (identical(_inFlightSync, future)) {
        _inFlightSync = null;
      }
    });
  }

  static Future<void> _doSyncClock(
    http.Client client, {
    Map<String, String>? headers,
    Duration? timeout,
  }) async {
    try {
      final reqHeaders = headers ?? DRM.headersWithMuid(Constants.wssHeaders);
      final req = client.get(
        _buildRequestUri(Constants.voiceList, true),
        headers: reqHeaders,
      );
      final syncResponse = await (timeout != null ? req.timeout(timeout) : req);
      DRM.handleClientResponseError(
        syncResponse.statusCode,
        syncResponse.headers,
      );
    } catch (_) {
      // Ignore sync failures during fallback clock adjustment
    }
  }
}
