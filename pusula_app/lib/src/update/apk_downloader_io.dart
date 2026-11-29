import 'dart:async';
import 'dart:io';

const Duration _requestTimeout = Duration(seconds: 45);
const int _maxRedirects = 5;
const int defaultMaxApkSizeBytes = 250 * 1024 * 1024;

bool _defaultIsTrustedApkUri(Uri uri) {
  if (uri.scheme != 'https' || uri.userInfo.isNotEmpty) return false;
  if (uri.hasPort && uri.port != 443) return false;
  final h = uri.host.toLowerCase();
  return h == 'github.com' ||
      h == 'api.github.com' ||
      (h.endsWith('.githubusercontent.com') && h.length > '.githubusercontent.com'.length);
}

bool _isRedirectStatus(int statusCode) =>
    statusCode == HttpStatus.movedPermanently ||
    statusCode == HttpStatus.found ||
    statusCode == HttpStatus.seeOther ||
    statusCode == HttpStatus.temporaryRedirect ||
    statusCode == HttpStatus.permanentRedirect;

bool _hasZipMagicHeader(List<int> headerBytes) =>
    headerBytes.length >= 4 &&
    headerBytes[0] == 0x50 &&
    headerBytes[1] == 0x4B &&
    headerBytes[2] == 0x03 &&
    headerBytes[3] == 0x04;

/// Güvenilir HTTPS kaynağından APK dosyasını akış (stream) ile diske indirir ve ilerleme bildirir.
Future<String> downloadApkToFile({
  required Uri uri,
  required String destinationPath,
  void Function(double progress)? onProgress,
  int? expectedSizeBytes,
  int maxSizeBytes = defaultMaxApkSizeBytes,
  bool Function(Uri uri)? isTrustedUri,
}) async {
  if (maxSizeBytes <= 0) {
    throw ArgumentError.value(maxSizeBytes, 'maxSizeBytes', 'Sınır pozitif olmalıdır.');
  }
  if (expectedSizeBytes != null && expectedSizeBytes > maxSizeBytes) {
    throw HttpException('APK boyutu izin verilen sınırı aşıyor.', uri: uri);
  }
  if (!destinationPath.toLowerCase().endsWith('.apk')) {
    throw ArgumentError.value(destinationPath, 'destinationPath', 'Hedef dosya .apk uzantılı olmalıdır.');
  }

  final trustCheck = isTrustedUri ?? _defaultIsTrustedApkUri;
  if (!trustCheck(uri)) {
    throw HttpException('Güvenilmeyen güncelleme bağlantısı reddedildi.', uri: uri);
  }

  final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
  try {
    var currentUri = uri;
    HttpClientResponse? resp;

    for (var hop = 0; hop <= _maxRedirects; hop++) {
      final req = await client.getUrl(currentUri).timeout(_requestTimeout);
      req.followRedirects = false;
      req.headers.set(HttpHeaders.userAgentHeader, 'Pusula-App-Updater/1.0');
      final candidate = await req.close().timeout(_requestTimeout);

      if (_isRedirectStatus(candidate.statusCode)) {
        final location = candidate.headers.value(HttpHeaders.locationHeader);
        await candidate.drain<void>().catchError((_) {});
        if (hop == _maxRedirects) {
          throw HttpException('Çok fazla yönlendirme.', uri: currentUri);
        }
        if (location == null || location.trim().isEmpty) {
          throw HttpException('Geçersiz yönlendirme.', uri: currentUri);
        }
        final nextUri = currentUri.resolve(location.trim());
        if (!trustCheck(nextUri)) {
          throw HttpException('Güvensiz yönlendirme reddedildi.', uri: nextUri);
        }
        currentUri = nextUri;
        continue;
      }

      resp = candidate;
      break;
    }

    if (resp == null) {
      throw HttpException('Çok fazla yönlendirme.', uri: currentUri);
    }
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      await resp.drain<void>().catchError((_) {});
      throw HttpException('İndirme sunucusu HTTP ${resp.statusCode} döndürdü.', uri: currentUri);
    }
    if (resp.contentLength > maxSizeBytes) {
      await resp.drain<void>().catchError((_) {});
      throw HttpException('APK boyutu izin verilen sınırı aşıyor.', uri: currentUri);
    }

    final file = File(destinationPath);
    if (!await file.parent.exists()) {
      await file.parent.create(recursive: true);
    }
    final tmpFile = File('$destinationPath.part');
    final sink = tmpFile.openWrite();
    final total = resp.contentLength;
    var received = 0;
    final headerBytes = <int>[];

    try {
      await for (final chunk in resp.timeout(_requestTimeout)) {
        if (received + chunk.length > maxSizeBytes) {
          throw HttpException('APK boyutu izin verilen sınırı aşıyor.', uri: currentUri);
        }
        if (headerBytes.length < 4 && chunk.isNotEmpty) {
          final take = (4 - headerBytes.length).clamp(0, chunk.length);
          headerBytes.addAll(chunk.take(take));
        }
        sink.add(chunk);
        received += chunk.length;
        final denom = total > 0 ? total : (expectedSizeBytes ?? 0);
        if (denom > 0) {
          onProgress?.call((received / denom).clamp(0.0, 1.0));
        }
      }
      await sink.flush();
      await sink.close();

      if (!_hasZipMagicHeader(headerBytes)) {
        throw const FormatException('İndirilen dosya geçerli bir APK arşivi değil.');
      }
      if (expectedSizeBytes != null && expectedSizeBytes > 0 && received != expectedSizeBytes) {
        throw HttpException('İndirilen APK boyutu beklenenle eşleşmiyor.', uri: currentUri);
      }
    } catch (_) {
      await sink.close().catchError((_) {});
      if (await tmpFile.exists()) {
        await tmpFile.delete();
      }
      rethrow;
    }

    if (await file.exists()) {
      await file.delete();
    }
    await tmpFile.rename(file.path);
    onProgress?.call(1.0);
    return file.path;
  } finally {
    client.close(force: true);
  }
}

