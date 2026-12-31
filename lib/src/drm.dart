import 'dart:math';
import 'constants.dart';
import 'exceptions.dart';
import 'sec_ms_gec.dart';

class DRM {
  static double clockSkewSeconds = 0.0;
  static const int winEpoch = 11644473600;
  static const double sToNs = 1e9;

  static void adjClockSkewSeconds(double skewSeconds) {
    clockSkewSeconds += skewSeconds;
  }

  static double getUnixTimestamp() {
    return (DateTime.now().toUtc().millisecondsSinceEpoch / 1000) +
        clockSkewSeconds;
  }

  static double? parseRfc2616Date(String date) {
    try {
      final parts = date.split(' ');
      if (parts.length < 5) return null;

      int dayIdx = 1;
      int monthIdx = 2;
      int yearIdx = 3;
      int timeIdx = 4;

      if (!parts[0].endsWith(',')) {
        if (parts[0].length == 3 && int.tryParse(parts[0]) == null) {
          dayIdx = 1;
        } else if (int.tryParse(parts[0]) != null) {
          dayIdx = 0;
          monthIdx = 1;
          yearIdx = 2;
          timeIdx = 3;
        }
      }

      final day = int.parse(parts[dayIdx]);
      final monthStr = parts[monthIdx];
      final year = int.parse(parts[yearIdx]);
      final timeParts = parts[timeIdx].split(':');
      final hour = int.parse(timeParts[0]);
      final minute = int.parse(timeParts[1]);
      final second = int.parse(timeParts[2]);

      const months = [
        "Jan",
        "Feb",
        "Mar",
        "Apr",
        "May",
        "Jun",
        "Jul",
        "Aug",
        "Sep",
        "Oct",
        "Nov",
        "Dec",
      ];
      final month = months.indexOf(monthStr) + 1;
      if (month == 0) return null;

      final dt = DateTime.utc(year, month, day, hour, minute, second);
      return dt.millisecondsSinceEpoch / 1000;
    } catch (e) {
      return null;
    }
  }

  static void handleClientResponseError(
      int status, Map<String, String> headers) {
    String? serverDate;
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == 'date') {
        serverDate = entry.value;
        break;
      }
    }
    if (serverDate == null) {
      throw SkewAdjustmentError("No server date in headers.");
    }

    final serverDateParsed = parseRfc2616Date(serverDate);
    if (serverDateParsed == null) {
      throw SkewAdjustmentError("Failed to parse server date: $serverDate");
    }

    final clientDate = getUnixTimestamp();
    adjClockSkewSeconds(serverDateParsed - clientDate);
  }

  /// Generates a v2 Sec-MS-GEC token (`<16 hex>-<64 hex>`).
  static String generateSecMsGecV2({double? unixTimestamp}) {
    double ticks = unixTimestamp ?? getUnixTimestamp();
    ticks += winEpoch;
    ticks -= ticks % 300;
    // Double arithmetic matches Python's float calculation required by the service.
    ticks *= sToNs / 100;

    final strToHash =
        "${ticks.toStringAsFixed(0)}${Constants.trustedClientToken}";
    return computeSecMsGecV2Token(strToHash);
  }

  static String generateSecMsGec() => generateSecMsGecV2();

  static String generateMuid() {
    final random = Random.secure();
    final values = List<int>.generate(16, (i) => random.nextInt(256));
    return values
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join()
        .toUpperCase();
  }

  static Map<String, String> headersWithMuid(Map<String, String> headers) {
    final combinedHeaders = Map<String, String>.from(headers);
    if (!combinedHeaders.containsKey("Cookie")) {
      combinedHeaders["Cookie"] = "muid=${generateMuid()};";
    }
    return combinedHeaders;
  }
}
