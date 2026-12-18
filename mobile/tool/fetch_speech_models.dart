// Puts the speech models in assets/models/, where the APK build picks them up. They are
// not in git (about 240 MB, one file over GitHub's 100 MB limit).
//
//   dart run tool/fetch_speech_models.dart
//   dart run tool/fetch_speech_models.dart --from D:\path\to\Offline-Nepali-STT-\assets\models
//
// With --from, files are copied from a folder laid out like assets/models (the speech lab's
// has whisper/); anything not found there is downloaded. Every file is checked against the
// size and SHA-256 below, the same ones the app checks when it sets them up on the phone
// (android/app/src/main/kotlin/com/bizable/app/speech/SpeechModels.kt).
//
// Sources:
// - Nepali: AI4Bharat IndicConformer, the MIT-licensed OpenVoiceOS ONNX export, pinned.
// - English: Whisper Tiny (int8) from sherpa-onnx's official asr-models release.
import 'dart:io';

import 'package:crypto/crypto.dart';

const _indic = 'https://huggingface.co/OpenVoiceOS-Model-Exports/ai4bharat-indicconformer-ne-onnx/'
    'resolve/5b29dcf7cf27dfc6dbd2e5d2f72583cb9001ddb6';
const _whisperArchive =
    'https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-whisper-tiny.tar.bz2';
const _whisperArchiveSha = 'c46116994e539aa165266d96b325252728429c12535eb9d8b6a2b10f129e66b1';

class _Model {
  const _Model(this.path, this.bytes, this.sha256, {this.url, this.inArchive});
  final String path;
  final int bytes;
  final String sha256;
  final String? url;

  /// The file's name inside the sherpa-onnx Whisper archive.
  final String? inArchive;
}

const _models = [
  _Model('indicconformer-ne/model.int8.onnx', 137677313,
      'd0ebb2298f49af137296169a9b2e7511e0aae62a780649a941ec7e10d2071513',
      url: '$_indic/model.int8.onnx?download=true'),
  _Model('indicconformer-ne/vocab.txt', 2811, '97d1001258ae296946245cc69fc75780273db0b663fc55ccd9a36047ee134ec0',
      url: '$_indic/vocab.txt?download=true'),
  _Model('whisper/encoder.int8.onnx', 12937772, 'd24fb083ae3b1041fc24e97971d60e280c9342201fbb67b0ab428a8b4a51a434',
      inArchive: 'tiny-encoder.int8.onnx'),
  _Model('whisper/decoder.int8.onnx', 89855401, 'd2fece8dd42771f1df975c6c0445770d0c292bf7547c2cae04a6c0cc57540925',
      inArchive: 'tiny-decoder.int8.onnx'),
  _Model('whisper/tokens.txt', 866987, 'febeed8e568f92d9ca984580bc2e6b605b867dc5ba4486f9646de381b44a8226',
      inArchive: 'tiny-tokens.txt'),
];

Future<void> main(List<String> args) async {
  final fromAt = args.indexOf('--from');
  final from = fromAt >= 0 && fromAt + 1 < args.length ? Directory(args[fromAt + 1]) : null;
  final root = Directory('assets/models');
  if (!File('pubspec.yaml').existsSync()) {
    stderr.writeln('Run this from the mobile/ folder.');
    exit(2);
  }

  Directory? archive;
  try {
    for (final m in _models) {
      final target = File('${root.path}/${m.path}');
      if (await _matches(target, m)) {
        stdout.writeln('ok       ${m.path}');
        continue;
      }
      await target.parent.create(recursive: true);
      final local = from == null ? null : File('${from.path}/${m.path}');
      if (local != null && await _matches(local, m)) {
        await local.copy(target.path);
        stdout.writeln('copied   ${m.path}');
      } else if (m.url != null) {
        stdout.writeln('fetching ${m.path} (${(m.bytes / 1e6).toStringAsFixed(1)} MB)');
        await _download(Uri.parse(m.url!), target);
      } else {
        archive ??= await _whisper();
        await File('${archive.path}/sherpa-onnx-whisper-tiny/${m.inArchive}').copy(target.path);
        stdout.writeln('unpacked ${m.path}');
      }
      if (!await _matches(target, m)) {
        await target.delete();
        stderr.writeln('${m.path} does not match its pinned size and SHA-256.');
        exit(1);
      }
    }
  } finally {
    await archive?.delete(recursive: true);
  }
  stdout.writeln('Speech models are ready in ${root.path}.');
}

Future<bool> _matches(File file, _Model m) async =>
    await file.exists() &&
    await file.length() == m.bytes &&
    (await sha256.bind(file.openRead()).first).toString() == m.sha256;

Future<void> _download(Uri uri, File to) async {
  final client = HttpClient();
  try {
    final response = await (await client.getUrl(uri)).close();
    if (response.statusCode != 200) throw HttpException('HTTP ${response.statusCode}', uri: uri);
    final partial = File('${to.path}.part');
    await response.pipe(partial.openWrite());
    await partial.rename(to.path);
  } finally {
    client.close();
  }
}

/// Downloads and unpacks the sherpa-onnx Whisper Tiny archive (needs `tar`, which
/// Windows 10+, macOS and Linux have).
Future<Directory> _whisper() async {
  final dir = await Directory.systemTemp.createTemp('whisper');
  final file = File('${dir.path}/whisper.tar.bz2');
  stdout.writeln('fetching Whisper Tiny archive');
  await _download(Uri.parse(_whisperArchive), file);
  if ((await sha256.bind(file.openRead()).first).toString() != _whisperArchiveSha) {
    stderr.writeln('The Whisper archive does not match its pinned SHA-256.');
    exit(1);
  }
  final tar = await Process.run('tar', ['-xjf', file.path, '-C', dir.path]);
  if (tar.exitCode != 0) {
    stderr.writeln('Could not unpack the Whisper archive: ${tar.stderr}');
    exit(1);
  }
  return dir;
}
