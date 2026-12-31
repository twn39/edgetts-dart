import 'dart:convert';
import 'dart:typed_data';

const int _u32Mask = 0xFFFFFFFF;

const List<int> _sha256Initial = [
  0x6A09E667,
  0xBB67AE85,
  0x3C6EF372,
  0xA54FF53A,
  0x510E527F,
  0x9B05688C,
  0x1F83D9AB,
  0x5BE0CD19,
];

const List<int> _sha256State = [
  0xFD9FBEA2,
  0x91243CE7,
  0xBE499094,
  0xCD2E1E0A,
  0x6C006F49,
  0x04BD35AB,
  0xFEB0A7E4,
  0x03EFFBD2,
];

const List<int> _sha256Schedule = [
  0xEB24BF9E,
  0x1558691F,
  0xA0C09EE2,
  0x0CFA32BA,
  0xA622EE8C,
  0xD1DD9491,
  0xC0DD25A0,
  0xF9E70AB6,
  0xF0C31573,
  0x7058CE4E,
  0x7188E606,
  0x00E5AB33,
  0xD258B060,
  0x72766564,
];

const List<int> _sha256RoundConstants = [
  0x428A2F98,
  0x71374491,
  0xB5C0FBCF,
  0xE9B5DBA5,
  0x3956C25B,
  0x59F111F1,
  0x923F82A4,
  0xAB1C5ED5,
  0xD807AA98,
  0x12835B01,
  0x243185BE,
  0x550C7DC3,
  0x72BE5D74,
  0x80DEB1FE,
  0x9BDC06A7,
  0xC19BF174,
  0xE49B69C1,
  0xEFBE4786,
  0x0FC19DC6,
  0x240CA1CC,
  0x2DE92C6F,
  0x4A7484AA,
  0x5CB0A9DC,
  0x76F988DA,
  0x983E5152,
  0xA831C66D,
  0xB00327C8,
  0xBF597FC7,
  0xC6E00BF3,
  0xD5A79147,
  0x06CA6351,
  0x14292967,
  0x27B70A85,
  0x2E1B2138,
  0x4D2C6DFC,
  0x53380D13,
  0x650A7354,
  0x766A0ABB,
  0x81C2C92E,
  0x92722C85,
  0xA2BFE8A1,
  0xA81A664B,
  0xC24B8B70,
  0xC76C51A3,
  0xD192E819,
  0xD6990624,
  0xF40E3585,
  0x106AA070,
  0x19A4C116,
  0x1E376C08,
  0x2748774C,
  0x34B0BCB5,
  0x391C0CB3,
  0x4ED8AA4A,
  0x5B9CCA4F,
  0x682E6FF3,
  0x748F82EE,
  0x78A5636F,
  0x84C87814,
  0x8CC70208,
  0x90BEFFFA,
  0xA4506CEB,
  0xBEF9A3F7,
  0xC67178F2,
];

const int _sha256Adjustment = 0xC9DC06A7;
const int _sha256Sigma0Adjustment = 0x059C0B80;
const int _sha256Sigma1Adjustment = 0x000B92C0;

final List<int> _sha256BlockConstants = List<int>.unmodifiable([
  ..._sha256RoundConstants.sublist(0, 14),
  _sha256Adjustment,
  ..._sha256RoundConstants.sublist(15),
]);

const List<(int, int)> _cs64Coefficients = [
  (0xE82E91B1, 0xB32700D0),
  (0x44DE24C6, 0x88DFF51D),
  (0x3BEB65BC, 0x29514038),
  (0xC89C5933, 0xB328CBDF),
  (0x8D1EC211, 0xD405B4D5),
  (0x314EF5D5, 0x26E55F3C),
  (0xE92491B1, 0x607801C6),
  (0xF0A5B9D5, 0x82B2C1FB),
  (0x06064CF3, 0xFA51A3DA),
  (0xDA79FA60, 0x207CC464),
  (0xBED20560, 0x3C3C74F3),
  (0x89F9C9F8, 0xD2D14B61),
  (0x35FA38C6, 0xBB04A2C1),
  (0xCB49E3C6, 0xC5626167),
];

const int _cs64Factor = 0x82893933;
const int _cs64Adjustment0 = 0xF2F90B1A;
const int _cs64Adjustment1 = 0x0B1A0000;

int _rotr32(int value, int shift) {
  final v = value & _u32Mask;
  return ((v >>> shift) | (v << (32 - shift))) & _u32Mask;
}

int _rol16(int value) {
  final v = value & _u32Mask;
  return ((v << 16) | (v >>> 16)) & _u32Mask;
}

int _sigma0(int value) {
  final v = value & _u32Mask;
  return ((v >>> 7) ^ (v << 25) ^ (v >>> 18) ^ (v << 14) ^ (v >>> 3)) &
      _u32Mask;
}

int _sigma1(int value) {
  final v = value & _u32Mask;
  return ((v >>> 17) ^ (v << 15) ^ (v >>> 19) ^ (v << 13) ^ (v >>> 10)) &
      _u32Mask;
}

List<int> _wordsLe4Even(Uint8List data) {
  final padLen = (-data.length) % 4;
  final paddedLen = data.length + padLen;
  if (paddedLen == 0) return [];
  final padded = Uint8List(paddedLen)..setRange(0, data.length, data);
  final view = ByteData.sublistView(padded);
  final wordCount = paddedLen ~/ 4;
  final words = List<int>.generate(
    wordCount,
    (i) => view.getUint32(i * 4, Endian.little),
  );
  if (words.length.isOdd) {
    words.add(0);
  }
  return words;
}

List<int> _sha256Rounds(List<int> state, List<int> words,
    {int firstRound = 0}) {
  var a = state[0];
  var b = state[1];
  var c = state[2];
  var d = state[3];
  var e = state[4];
  var f = state[5];
  var g = state[6];
  var h = state[7];
  final constants =
      firstRound == 14 ? _sha256BlockConstants : _sha256RoundConstants;

  for (var i = firstRound; i < 64; i++) {
    final s1 = _rotr32(e, 6) ^ _rotr32(e, 11) ^ _rotr32(e, 25);
    final ch = g ^ (e & (f ^ g));
    final t1 = (h + s1 + ch + constants[i] + words[i]) & _u32Mask;
    final s0 = _rotr32(a, 2) ^ _rotr32(a, 13) ^ _rotr32(a, 22);
    final maj = (a & b) | (c & (a | b));
    final t2 = (s0 + maj) & _u32Mask;

    h = g;
    g = f;
    f = e;
    e = (d + t1) & _u32Mask;
    d = c;
    c = b;
    b = a;
    a = (t1 + t2) & _u32Mask;
  }
  return [a, b, c, d, e, f, g, h];
}

void _expandSha256Schedule(List<int> words, {int firstWord = 16}) {
  for (var i = firstWord; i < 64; i++) {
    words.add(
      (_sigma1(words[i - 2]) +
              words[i - 7] +
              _sigma0(words[i - 15]) +
              words[i - 16]) &
          _u32Mask,
    );
  }
}

String? _cachedInitKey;
List<int>? _cachedInitState;

List<int> _sha256Init(Uint8List data) {
  final key = String.fromCharCodes(data);
  if (_cachedInitKey == key && _cachedInitState != null) {
    return _cachedInitState!;
  }

  final words = List<int>.filled(14, 0, growable: true);
  words.add((data[0] << 16) | (data[1] << 8) | data[2]);
  words.add((data[3] << 24) | (data[4] << 16) | (data[5] << 8) | data[6]);

  for (var i = 16; i < 30; i++) {
    var value = _sha256Schedule[i - 16];
    if (i - 2 >= 14) {
      value += i == 16
          ? (_sigma1(words[i - 2]) ^ _sha256Sigma1Adjustment)
          : _sigma1(words[i - 2]);
    }
    if (i - 7 >= 14) {
      value += words[i - 7];
    }
    if (i - 15 >= 14) {
      value += i == 29
          ? (_sigma0(words[i - 15]) ^ _sha256Sigma0Adjustment)
          : _sigma0(words[i - 15]);
    }
    words.add(value & _u32Mask);
  }

  words.add(
    (_sigma1(words[28]) +
            words[23] +
            _sigma0(words[15]) +
            words[14] +
            _sha256Adjustment -
            _sha256RoundConstants[14]) &
        _u32Mask,
  );
  _expandSha256Schedule(words, firstWord: 31);
  final working = _sha256Rounds(_sha256State, words, firstRound: 14);
  final result = List<int>.generate(
    8,
    (i) => (_sha256Initial[i] + working[i]) & _u32Mask,
  );
  _cachedInitKey = key;
  _cachedInitState = result;
  return result;
}

Uint8List _sha256Digest(Uint8List data) {
  if (data.length < 7) {
    throw ArgumentError('Token salt must contain at least seven bytes');
  }
  final length = 57 + data.length;
  final padZeros = (55 - length) % 64;
  final tailLen = data.length - 7;
  final padded = Uint8List(tailLen + 1 + padZeros + 8);
  padded.setRange(0, tailLen, data, 7);
  padded[tailLen] = 0x80;
  final paddedView = ByteData.sublistView(padded);
  final bitLength = length * 8;
  paddedView.setUint32(
      padded.length - 8, (bitLength >>> 32) & _u32Mask, Endian.big);
  paddedView.setUint32(padded.length - 4, bitLength & _u32Mask, Endian.big);

  var state = _sha256Init(Uint8List.sublistView(data, 0, 7));
  for (var offset = 0; offset < padded.length; offset += 64) {
    final words = List<int>.generate(
      16,
      (i) => paddedView.getUint32(offset + i * 4, Endian.big),
      growable: true,
    );
    _expandSha256Schedule(words);
    final working = _sha256Rounds(state, words);
    state = List<int>.generate(8, (i) => (state[i] + working[i]) & _u32Mask);
  }

  final out = Uint8List(32);
  final outView = ByteData.sublistView(out);
  for (var i = 0; i < 8; i++) {
    outView.setUint32(i * 4, state[i], Endian.big);
  }
  return out;
}

(int, int) _cs64Digest(Uint8List data, Uint8List digest) {
  final digestView = ByteData.sublistView(digest);
  final keyA = digestView.getUint32(0, Endian.little) | 1;
  final keyB = digestView.getUint32(4, Endian.little) | 1;
  final factors = [
    (keyA * _cs64Factor) & _u32Mask,
    (keyB * _cs64Factor) & _u32Mask,
  ];

  final terms = <int>[
    for (var i = 0; i < _cs64Coefficients.length; i++)
      (_cs64Coefficients[i].$1 * factors[i % 2]) & _u32Mask,
  ];
  final offsets = <int>[
    for (final entry in _cs64Coefficients) entry.$2,
  ];

  final prefixed = Uint8List(data.length + 1)
    ..setRange(1, data.length + 1, data);
  final inputWords = _wordsLe4Even(prefixed);
  for (var i = 0; i < inputWords.length; i++) {
    final word = inputWords[i];
    var term = word * (i.isEven ? keyA : keyB);
    var offset = _rol16(word) * (i.isEven ? 0xEF0569FB : 0xC31713DB);
    if (i == 0) {
      term += _cs64Adjustment0 * factors[0];
      offset += _cs64Adjustment1;
    }
    terms.add(term & _u32Mask);
    offsets.add(offset & _u32Mask);
  }

  var swapAcc = 0;
  var swapLast = 0;
  var state = 0;
  var acc = 0;

  for (var i = 0; i < terms.length; i += 2) {
    final x = terms[i];
    final y = terms[i + 1];

    var t = _rol16((offsets[i] + x) & _u32Mask);
    var q = (t * 0x76F50F34) & _u32Mask;
    swapAcc += (_rol16(q) * 0xC3EFEA97 + q) & _u32Mask;

    t = _rol16((offsets[i + 1] + y) & _u32Mask);
    q = (t * 0x1881CE3C) & _u32Mask;
    swapLast = (_rol16(q) * 0x35BD1EC9 + q) & _u32Mask;
    swapAcc = (swapAcc + swapLast) & _u32Mask;

    state = (state * keyA + x) & _u32Mask;
    state = (_rol16(state) * 0xCF98B111) & _u32Mask;
    state = (_rol16(state) * 0x87085B9F) & _u32Mask;
    state = (_rol16(state) * 0x12CEB96D) & _u32Mask;
    state = (_rol16(state) * 0x257E1D83) & _u32Mask;
    acc += state;

    t = (state * keyB + y) & _u32Mask;
    t = (_rol16(t) * 0xA27416F5) & _u32Mask;
    t = (_rol16(t) * 0xD38396FF) & _u32Mask;
    state =
        (_rol16((_rol16(t) * 0x7C932B89) & _u32Mask) * 0xBFA49F69) & _u32Mask;
    acc = (acc + state) & _u32Mask;
  }

  return ((swapLast ^ state) & _u32Mask, (swapAcc ^ acc) & _u32Mask);
}

String _bytesToUpperHex(Uint8List bytes) {
  final buffer = StringBuffer();
  for (final b in bytes) {
    buffer.write(b.toRadixString(16).padLeft(2, '0'));
  }
  return buffer.toString().toUpperCase();
}

String? _cachedTokenInput;
String? _cachedTokenValue;

/// Compute the v2 Sec-MS-GEC token (`<16 hex>-<64 hex>`) from the ASCII hash input.
String computeSecMsGecV2Token(String asciiInput) {
  if (_cachedTokenInput == asciiInput && _cachedTokenValue != null) {
    return _cachedTokenValue!;
  }
  final data = Uint8List.fromList(ascii.encode(asciiInput));
  final digest = _sha256Digest(data);
  final (w0, w1) = _cs64Digest(data, digest);
  final cs64Bytes = Uint8List(8);
  final cs64View = ByteData.sublistView(cs64Bytes);
  cs64View.setUint32(0, w0, Endian.little);
  cs64View.setUint32(4, w1, Endian.little);

  final token = '${_bytesToUpperHex(cs64Bytes)}-${_bytesToUpperHex(digest)}';
  _cachedTokenInput = asciiInput;
  _cachedTokenValue = token;
  return token;
}
