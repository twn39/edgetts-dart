import 'dart:io';
import 'package:edge_tts_dart/edge_tts_dart.dart';

class _DemoItem {
  final String fileName;
  final String voice;
  final String text;
  final String rate;
  final String pitch;
  final String boundary;

  const _DemoItem({
    required this.fileName,
    required this.voice,
    required this.text,
    this.rate = '+0%',
    this.pitch = '+0Hz',
    this.boundary = 'SentenceBoundary',
  });
}

const _demos = [
  _DemoItem(
    fileName: '01_zh_xiaoxiao',
    voice: 'zh-CN-XiaoxiaoNeural',
    text: '你好！欢迎体验 Edge TTS Dart 语音合成库。'
        '当前版本已完成 Sec-MS-GEC v2 鉴权、断连自动重试、截断检测以及中日文标点智能切分。',
  ),
  _DemoItem(
    fileName: '02_zh_yunxi_fast',
    voice: 'zh-CN-YunxiNeural',
    rate: '+15%',
    pitch: '+2Hz',
    text: '这是一段加速播报示例，由云希男声朗读。'
        '通过调节语速、音调和音量参数，可以轻松适配有声书、新闻播报和智能助手等不同场景。',
  ),
  _DemoItem(
    fileName: '03_en_emma_word',
    voice: 'en-US-EmmaMultilingualNeural',
    boundary: 'WordBoundary',
    text: 'Hello! This demo is synthesized directly by edge_tts_dart '
        'using the updated v2 DRM protocol, with word-level SRT subtitle timestamps.',
  ),
  _DemoItem(
    fileName: '04_ja_nanami',
    voice: 'ja-JP-NanamiNeural',
    text: 'こんにちは！Edge TTS Dart のデモ音声です。'
        '日本語の句読点や自然なイントネーションにも対応しています。',
  ),
];

Future<void> main() async {
  final outDir = Directory('demo_output');
  if (!outDir.existsSync()) {
    outDir.createSync(recursive: true);
  }

  for (final demo in _demos) {
    final mp3Path = '${outDir.path}/${demo.fileName}.mp3';
    final srtPath = '${outDir.path}/${demo.fileName}.srt';
    stdout.writeln('Synthesizing ${demo.fileName} (${demo.voice})...');

    final comm = Communicate(
      text: demo.text,
      voice: demo.voice,
      rate: demo.rate,
      pitch: demo.pitch,
      boundary: demo.boundary,
    );
    final subMaker = SubMaker();
    final sink = File(mp3Path).openWrite();

    try {
      await for (final chunk in comm.stream()) {
        if (chunk.type == 'audio' && chunk.audioData != null) {
          sink.add(chunk.audioData!);
        } else if (chunk.type == 'WordBoundary' ||
            chunk.type == 'SentenceBoundary') {
          subMaker.feed(chunk);
        }
      }
    } finally {
      await sink.close();
    }

    final srt = subMaker.getSrt();
    await File(srtPath).writeAsString(srt);
    final size = await File(mp3Path).length();
    stdout.writeln(
        '  -> $mp3Path ($size bytes), $srtPath (${subMaker.cues.length} cues)');
  }

  stdout.writeln('All demo audio files generated successfully.');
}
