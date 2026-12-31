import 'dart:convert';
import 'package:http/http.dart' as http;
import 'client.dart';
import 'constants.dart';
import 'data_classes.dart';

Future<List<Voice>> _listVoicesRequest(
    http.Client httpClient, Duration? timeout) async {
  final response = await EdgeHttpClient.getWithRetry(
    httpClient,
    Constants.voiceList,
    baseHeaders: Constants.voiceHeaders,
    timeout: timeout,
    appendSecMsGec: true,
  );

  if (response.statusCode != 200) {
    throw http.ClientException("Failed to list voices: ${response.statusCode}",
        Uri.parse(Constants.voiceList));
  }

  final List<dynamic> data = jsonDecode(response.body);
  return data
      .map((json) => Voice.fromJson(json as Map<String, dynamic>))
      .toList();
}

/// List all available voices and their attributes.
Future<List<Voice>> listVoices({
  http.Client? client,
  String? proxy,
  Duration? timeout,
}) async {
  final httpClient = client ?? EdgeHttpClient.createClient(proxy: proxy);

  try {
    return await _listVoicesRequest(httpClient, timeout);
  } finally {
    if (client == null) {
      httpClient.close();
    }
  }
}

/// A class to find voices based on their attributes.
///
/// Usage:
/// ```dart
/// final manager = await VoicesManager.create();
/// final voices = manager.find(gender: 'Female', locale: 'en-US');
/// ```
class VoicesManager {
  List<VoicesManagerVoice> voices = [];
  bool _calledCreate = false;

  VoicesManager._();
  VoicesManager.uninitialized();

  /// Creates a VoicesManager and populates it with all available voices.
  static Future<VoicesManager> create({
    List<Voice>? customVoices,
    String? proxy,
    Duration? timeout,
  }) async {
    final manager = VoicesManager._();
    final voiceList =
        customVoices ?? await listVoices(proxy: proxy, timeout: timeout);

    manager.voices = voiceList.map((voice) {
      return VoicesManagerVoice.fromVoice(voice);
    }).toList();

    manager._calledCreate = true;
    return manager;
  }

  /// Find voices matching the given attributes.
  ///
  /// Supported filter keys: `name`, `shortName`, `gender`, `locale`, `language`.
  List<VoicesManagerVoice> find({
    String? name,
    String? shortName,
    String? gender,
    String? locale,
    String? language,
  }) {
    if (!_calledCreate) {
      throw StateError(
          "VoicesManager.find() called before VoicesManager.create()");
    }

    return voices.where((voice) {
      if (name != null && voice.name != name) return false;
      if (shortName != null && voice.shortName != shortName) return false;
      if (gender != null && voice.gender != gender) return false;
      if (locale != null && voice.locale != locale) return false;
      if (language != null && voice.language != language) return false;
      return true;
    }).toList();
  }
}

/// Extended Voice with a `language` field derived from locale.
class VoicesManagerVoice extends Voice {
  final String language;

  VoicesManagerVoice({
    required super.name,
    required super.shortName,
    required super.gender,
    required super.locale,
    required super.suggestedCodec,
    required super.friendlyName,
    required super.status,
    required super.voiceTag,
    required this.language,
  });

  factory VoicesManagerVoice.fromVoice(Voice voice) {
    return VoicesManagerVoice(
      name: voice.name,
      shortName: voice.shortName,
      gender: voice.gender,
      locale: voice.locale,
      suggestedCodec: voice.suggestedCodec,
      friendlyName: voice.friendlyName,
      status: voice.status,
      voiceTag: voice.voiceTag,
      language: voice.locale.split('-')[0],
    );
  }
}
