import 'package:flutter/services.dart';

/// حالة تنزيل تحديث التطبيق كما يحفظها الجزء الأصلي (Native) على القرص.
enum UpdateDownloadStatus { idle, downloading, paused, completed, failed }

class UpdateDownloadState {
  final UpdateDownloadStatus status;
  final int bytes;
  final int total;
  final String? path;
  final int versionCode;
  final String? error;

  const UpdateDownloadState({
    this.status = UpdateDownloadStatus.idle,
    this.bytes = 0,
    this.total = 0,
    this.path,
    this.versionCode = 0,
    this.error,
  });

  bool get isActive =>
      status == UpdateDownloadStatus.downloading || status == UpdateDownloadStatus.paused;

  double get fraction => total > 0 ? (bytes / total).clamp(0.0, 1.0) : 0.0;

  int get percent => (fraction * 100).floor();

  static UpdateDownloadStatus _parseStatus(String? s) {
    switch (s) {
      case 'downloading':
        return UpdateDownloadStatus.downloading;
      case 'paused':
        return UpdateDownloadStatus.paused;
      case 'completed':
        return UpdateDownloadStatus.completed;
      case 'failed':
        return UpdateDownloadStatus.failed;
      default:
        return UpdateDownloadStatus.idle;
    }
  }

  static UpdateDownloadState fromMap(dynamic raw) {
    if (raw is! Map) return const UpdateDownloadState();
    return UpdateDownloadState(
      status: _parseStatus(raw['status']?.toString()),
      bytes: (raw['bytes'] as num?)?.toInt() ?? 0,
      total: (raw['total'] as num?)?.toInt() ?? 0,
      path: raw['path']?.toString(),
      versionCode: (raw['versionCode'] as num?)?.toInt() ?? 0,
      error: raw['error']?.toString(),
    );
  }
}

/// واجهة التنزيل — تُستبدل في الاختبارات بنسخة وهمية.
abstract class UpdateDownloaderBase {
  Future<UpdateDownloadState> status();
  Future<UpdateDownloadState> start({
    required String url,
    required int versionCode,
    required String versionName,
    required int total,
  });
  Future<UpdateDownloadState> pause();
  Future<UpdateDownloadState> resume();
  Future<UpdateDownloadState> cancel();

  /// يفتح مثبّت أندرويد للملف المنزّل. يرجّع 'started' أو 'needPermission' أو 'missing'.
  Future<String> install(String path);
}

/// التنزيل الحقيقي: خدمة أمامية في أندرويد تحفظ عدد البايتات وتكمل بـ HTTP Range.
class UpdateDownloader implements UpdateDownloaderBase {
  UpdateDownloader._();
  static final UpdateDownloader instance = UpdateDownloader._();

  static const MethodChannel _ch = MethodChannel('fahmt/update_download');

  @override
  Future<UpdateDownloadState> status() async {
    final r = await _ch.invokeMethod<dynamic>('status');
    return UpdateDownloadState.fromMap(r);
  }

  @override
  Future<UpdateDownloadState> start({
    required String url,
    required int versionCode,
    required String versionName,
    required int total,
  }) async {
    final r = await _ch.invokeMethod<dynamic>('start', {
      'url': url,
      'versionCode': versionCode,
      'versionName': versionName,
      'total': total,
    });
    return UpdateDownloadState.fromMap(r);
  }

  @override
  Future<UpdateDownloadState> pause() async =>
      UpdateDownloadState.fromMap(await _ch.invokeMethod<dynamic>('pause'));

  @override
  Future<UpdateDownloadState> resume() async =>
      UpdateDownloadState.fromMap(await _ch.invokeMethod<dynamic>('resume'));

  @override
  Future<UpdateDownloadState> cancel() async =>
      UpdateDownloadState.fromMap(await _ch.invokeMethod<dynamic>('cancel'));

  @override
  Future<String> install(String path) async =>
      await _ch.invokeMethod<String>('install', {'path': path}) ?? 'missing';
}
