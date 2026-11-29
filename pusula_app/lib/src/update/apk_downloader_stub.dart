/// Web ve Android dışı platformlar için yer tutucu APK indirici.
Future<String> downloadApkToFile({
  required Uri uri,
  required String destinationPath,
  void Function(double progress)? onProgress,
  int? expectedSizeBytes,
  int maxSizeBytes = 250 * 1024 * 1024,
  bool Function(Uri uri)? isTrustedUri,
}) {
  throw UnsupportedError('APK indirme yalnızca Android cihazda desteklenir.');
}

