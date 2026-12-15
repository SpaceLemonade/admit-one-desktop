import 'dart:async';
import 'dart:developer';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../api/api.dart';
import 'form_factor.dart';

/// Development aid: with ADMITONE_FRAMES=1, prints [what] with the same clock as the slow-frame
/// lines, so a stall can be matched to what happened just before it.
void perfMark(String what) {
  // ignore: avoid_print
  if (_marks) print('FRAME mark +${(Timeline.now / 1000).round()} ms: $what');
}

final bool _marks = Platform.environment['ADMITONE_FRAMES'] == '1';

/// Time since the app started, for the ADMITONE_TIMING development aid.
final Stopwatch sinceStart = Stopwatch()..start();

/// What the app keeps on disk between runs so it can open at once: the server's replies to
/// read-only requests (the library's lists) and the artwork. Lives in the user's cache folder
/// (~/.cache/admit-one on Linux); deleting that folder is always safe.
abstract final class DiskCache {
  static final Directory root = _root();

  static Directory _root() {
    if (mobileCacheBase != null) return Directory('$mobileCacheBase${Platform.pathSeparator}admit-one');
    final env = Platform.environment;
    final base = env['XDG_CACHE_HOME'] ?? (Platform.isWindows ? (env['LOCALAPPDATA'] ?? '.') : '${env['HOME'] ?? '.'}/.cache');
    return Directory('$base${Platform.pathSeparator}admit-one');
  }

  static bool _private = false;

  /// Make the cache folder readable by its owner only (it names what is in the library). Called
  /// before anything is written; cheap after the first time.
  static void keepPrivate() {
    if (_private) return;
    _private = true;
    try {
      root.createSync(recursive: true);
      if (!Platform.isWindows && !isMobile) {
        unawaited(Process.run('chmod', ['700', root.path]).then<void>((_) {}, onError: (_) {}));
      }
    } catch (_) {}
  }

  static Directory get _replies => Directory('${root.path}${Platform.pathSeparator}replies');
  static Directory get _images => Directory('${root.path}${Platform.pathSeparator}images');

  /// A short, file-safe name for [key] (two 32-bit FNV-1a hashes and the length).
  static String _name(String key) {
    var a = 0x811c9dc5, b = 0x01000193;
    for (final c in key.codeUnits) {
      a = ((a ^ c) * 0x01000193) & 0xFFFFFFFF;
      b = ((b ^ (c + 31)) * 0x811c9dc5) & 0xFFFFFFFF;
    }
    return '${a.toRadixString(16).padLeft(8, '0')}${b.toRadixString(16).padLeft(8, '0')}-${key.length}';
  }

  /// A file of the app's own in the cache folder (not a server reply, so it outlives a sign-out).
  static File file(String name) => File('${root.path}${Platform.pathSeparator}$name');

  static File imageFile(String url) => File('${_images.path}${Platform.pathSeparator}${_name(url)}');

  /// Forget the saved replies (on sign-out: they belong to one account). Artwork is kept.
  static void clearReplies() {
    DiskResponseCache._clearMemory();
    try {
      if (_replies.existsSync()) _replies.deleteSync(recursive: true);
    } catch (_) {}
  }

  /// Keep the artwork under [maxBytes] by deleting the pictures used longest ago. Runs once at start.
  static Future<void> prune({int maxBytes = 600 * 1024 * 1024}) async {
    try {
      // saved replies not refreshed for a month belong to things no longer visited
      if (_replies.existsSync()) {
        final old = DateTime.now().subtract(const Duration(days: 30));
        await for (final f in _replies.list()) {
          if (f is File && (await f.stat()).modified.isBefore(old)) await f.delete();
        }
      }
    } catch (_) {}
    try {
      if (!_images.existsSync()) return;
      final files = [
        await for (final f in _images.list())
          if (f is File) (f, await f.stat()),
      ];
      var total = files.fold<int>(0, (sum, f) => sum + f.$2.size);
      if (total <= maxBytes) return;
      files.sort((x, y) => x.$2.accessed.compareTo(y.$2.accessed));
      for (final (file, stat) in files) {
        if (total <= maxBytes * 0.8) break;
        await file.delete();
        total -= stat.size;
      }
    } catch (_) {}
  }
}

/// The saved replies, as the server client expects them.
class DiskResponseCache implements ResponseCache {
  const DiskResponseCache();

  static const int _maxMemEntries = 128;
  static final Map<String, String> _mem = {};
  static int _clearGen = 0;
  static Future<void> _writeQueue = Future<void>.value();

  static void _clearMemory() {
    _clearGen++;
    _mem.clear();
  }

  static void _putMem(String key, String body) {
    _mem.remove(key);
    _mem[key] = body;
    while (_mem.length > _maxMemEntries) {
      _mem.remove(_mem.keys.first);
    }
  }

  File _file(String key) => File('${DiskCache._replies.path}${Platform.pathSeparator}${DiskCache._name(key)}.json');

  @override
  String? read(String key) {
    final inMem = _mem[key];
    if (inMem != null) return inMem;
    try {
      final f = _file(key);
      if (!f.existsSync()) return null;
      final body = f.readAsStringSync();
      _putMem(key, body);
      return body;
    } catch (_) {
      return null;
    }
  }

  @override
  void write(String key, String body) {
    _putMem(key, body);
    final gen = _clearGen;
    final f = _file(key);
    // Queue disk persistence asynchronously off the UI build path so startup and scrolling don't stall on sync I/O.
    _writeQueue = _writeQueue.then((_) async {
      if (gen != _clearGen) return;
      try {
        DiskCache.keepPrivate();
        await f.parent.create(recursive: true);
        final tmp = File('${f.path}.tmp');
        await tmp.writeAsString(body);
        if (gen == _clearGen) {
          await tmp.rename(f.path);
        } else {
          await tmp.delete().catchError((_) => tmp);
        }
      } catch (_) {}
    });
  }
}

/// How many pixels to ask the server for, for artwork drawn [logical] units tall (or wide) here:
/// the screen's own pixel count (so an ordinary monitor is not sent, and made to decode, pictures
/// four times the size it shows), with room for a focused card's zoom, in steps so that nearby
/// sizes share one saved picture.
int artPixels(BuildContext context, double logical) {
  final exact = logical * MediaQuery.devicePixelRatioOf(context) * 1.06;
  return (exact / 60).ceil() * 60;
}

/// Width in physical pixels for a full-window backdrop, bucketed so minor window resizes
/// reuse the exact same cached URL and decoded texture.
int backdropPixels(BuildContext context) {
  final raw = (MediaQuery.sizeOf(context).width * MediaQuery.devicePixelRatioOf(context)).clamp(1280, 3840);
  return ((raw / 320).ceil() * 320).clamp(1280, 3840);
}

/// A network picture that is saved to disk the first time and read from there afterwards.
/// Jellyfin's image addresses change when the picture does (they carry a tag), so a saved copy
/// never goes stale.
///
/// A picture already on this computer (a `file:` address) is read where it is; a `height` in its
/// query is how tall, in pixels, it will be drawn, so a large picture is not decoded at full size.
/// Pass [maxWidth] or [maxHeight] when the source may exceed its painted pixel box.
ImageProvider cachedImage(String url, {int? maxWidth, int? maxHeight}) {
  if (!url.startsWith('file:')) {
    return ResizeImage.resizeIfNeeded(maxWidth, maxHeight, _CachedImage(url));
  }
  final uri = Uri.parse(url);
  return ResizeImage.resizeIfNeeded(maxWidth, maxHeight ?? int.tryParse(uri.queryParameters['height'] ?? ''), FileImage(File(Uri(scheme: 'file', path: uri.path).toFilePath())));
}

final HttpClient _http = HttpClient()..connectionTimeout = const Duration(seconds: 15);

/// The largest picture fetched (a 4K backdrop is 1–3 MB), and how long one may take: a server
/// sending endless data must not fill the memory or the disk.
const _maxPictureBytes = 24 << 20;
const _pictureTimeout = Duration(seconds: 30);

@immutable
class _CachedImage extends ImageProvider<_CachedImage> {
  const _CachedImage(this.url);

  final String url;

  @override
  Future<_CachedImage> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(_CachedImage key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _load(decode), scale: 1, debugLabel: 'cached picture');

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    final file = DiskCache.imageFile(url);
    Uint8List? bytes;
    try {
      if (await file.exists()) bytes = await file.readAsBytes();
    } catch (_) {}
    if (bytes == null || bytes.isEmpty) {
      final request = await _http.getUrl(Uri.parse(url));
      final response = await request.close().timeout(_pictureTimeout);
      if (response.statusCode != 200 || response.contentLength > _maxPictureBytes) {
        await response.drain<void>().catchError((_) {});
        throw HttpException('picture request failed with ${response.statusCode}', uri: Uri.parse(url).replace(query: ''));
      }
      // a picture without a stated size is still cut off once it is clearly not a picture
      bytes = await consolidateHttpClientResponseBytes(response, onBytesReceived: (got, _) {
        if (got > _maxPictureBytes) throw HttpException('picture larger than $_maxPictureBytes bytes', uri: Uri.parse(url).replace(query: ''));
      }).timeout(_pictureTimeout);
      unawaited(_save(file, bytes));
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final codec = await decode(buffer);
    perfMark('picture ready to decode: ${bytes.length ~/ 1024} KB ${Uri.parse(url).pathSegments.skip(2).join('/')} ${Uri.parse(url).query.replaceAll(RegExp('tag=[^&]*&?'), '')}');
    return codec;
  }

  static Future<void> _save(File file, Uint8List bytes) async {
    try {
      DiskCache.keepPrivate();
      await file.parent.create(recursive: true);
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsBytes(bytes);
      await tmp.rename(file.path);
    } catch (_) {}
  }

  @override
  bool operator ==(Object other) => other is _CachedImage && other.url == url;

  @override
  int get hashCode => url.hashCode;
}
