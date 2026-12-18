import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'session_recorder.dart';

/// صيانة تخزين الجهاز: تعمل مرة عند فتح التطبيق (في الخلفية، لا تؤخر الإقلاع).
/// - تحذف نسخ APK التحديثات القديمة من مساحة التطبيق (كانت تُنزَّل داخليًا وتبقى بعد التثبيت).
/// - تحدّ حجم ملفات الكاش المؤقتة بسقف ثابت (الأقدم أولًا).
/// - تحذف تسجيلات الجلسات التي تجاوزت أسبوعًا دون اكتمال رفعها (السيرفر يحتفظ بما وصله).
class StorageJanitor {
  StorageJanitor._();

  /// سقف مساحة الملفات المؤقتة (الكاش).
  static const int _maxTempBytes = 120 * 1024 * 1024; // 120MB

  /// أقصى عمر لتسجيل لم يكتمل رفعه قبل التخلي عنه محليًا.
  static const Duration _recordingMaxAge = Duration(days: 7);

  static Future<void> run() async {
    try {
      await _deleteUpdateApks();
    } catch (e) {
      debugPrint('StorageJanitor apks: $e');
    }
    try {
      await _pruneTemp();
    } catch (e) {
      debugPrint('StorageJanitor temp: $e');
    }
    try {
      await SessionRecorder.pruneStale(_recordingMaxAge);
    } catch (e) {
      debugPrint('StorageJanitor recordings: $e');
    }
  }

  static Future<Directory?> _safe(Future<Directory?> Function() get) async {
    try {
      return await get();
    } catch (_) {
      return null;
    }
  }

  /// حذف أي APK منزّل داخل مساحة التطبيق. التثبيت لا يحتاج النسخة بعد اكتماله،
  /// والتحديث الجديد يجلب نسخة جديدة دائمًا (التنزيل الآن عبر المتصفح خارج مساحة التطبيق).
  static Future<void> _deleteUpdateApks() async {
    final dirs = <Directory?>[
      await _safe(() => getExternalStorageDirectory()),
      await _safe(() => getApplicationSupportDirectory()),
      await _safe(() => getApplicationDocumentsDirectory()),
      await _safe(() => getTemporaryDirectory()),
    ];
    final seen = <String>{};
    for (final d in dirs) {
      if (d == null || !seen.add(d.path) || !await d.exists()) continue;
      try {
        await for (final e in d.list(recursive: true, followLinks: false)) {
          if (e is! File) continue;
          final name = e.path.split('/').last.toLowerCase();
          if (name.endsWith('.apk') || name.endsWith('.apk.tmp') || name.endsWith('.apk.part')) {
            try {
              await e.delete();
            } catch (_) {}
          }
        }
      } catch (_) {}
    }
  }

  /// سقف لمساحة الكاش المؤقت: لو تجاوزت نحذف الأقدم حتى ننزل تحت السقف.
  static Future<void> _pruneTemp() async {
    final dir = await _safe(() => getTemporaryDirectory());
    if (dir == null || !await dir.exists()) return;
    final files = <File>[];
    var total = 0;
    try {
      await for (final e in dir.list(recursive: true, followLinks: false)) {
        if (e is! File) continue;
        try {
          total += await e.length();
          files.add(e);
        } catch (_) {}
      }
    } catch (_) {}
    if (total <= _maxTempBytes) return;
    files.sort((a, b) {
      final am = a.statSync().modified;
      final bm = b.statSync().modified;
      return am.compareTo(bm);
    });
    for (final f in files) {
      if (total <= _maxTempBytes) break;
      try {
        final len = await f.length();
        await f.delete();
        total -= len;
      } catch (_) {}
    }
  }
}
