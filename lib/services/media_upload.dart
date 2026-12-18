import 'dart:io';
import 'dart:typed_data';

import 'api_functions.dart';
import 'r2_upload.dart';

/// رفع وسائط إلى Cloudflare R2 عبر رابط مؤقت من السيرفر (بدون Firebase Storage).
/// kind: 'profile' | 'portfolio' | 'meeting' — يرجّع الرابط العام للملف.
class MediaUpload {
  static FirebaseFunctions get _fn => FirebaseFunctions.instanceFor(region: 'us-central1');

  static Future<String> uploadFile({
    required String kind,
    required File file,
    required String fileName,
    required String contentType,
    String? channel,
    void Function(double)? onProgress,
  }) async {
    final r = await uploadFileWithKey(
      kind: kind, file: file, fileName: fileName, contentType: contentType, channel: channel, onProgress: onProgress,
    );
    return r.publicUrl;
  }

  /// نفس [uploadFile] بس بترجّع كمان `key` الملف على R2، عشان نقدر نحذفه بعدين.
  static Future<({String publicUrl, String key})> uploadFileWithKey({
    required String kind,
    required File file,
    required String fileName,
    required String contentType,
    String? channel,
    void Function(double)? onProgress,
  }) async {
    final res = await _fn.httpsCallable('createMediaUploadUrl').call<Map<String, dynamic>>({
      'kind': kind, 'fileName': fileName, 'contentType': contentType, 'size': await file.length(), if (channel != null) 'channel': channel,
    });
    final url = (res.data['url'] ?? '').toString();
    final publicUrl = (res.data['publicUrl'] ?? '').toString();
    final key = (res.data['key'] ?? '').toString();
    if (url.isEmpty || publicUrl.isEmpty) throw Exception('تعذر تجهيز رابط الرفع');
    await R2Uploader.put(url: url, file: file, contentType: contentType, onProgress: onProgress);
    return (publicUrl: publicUrl, key: key);
  }

  /// للملفات الصغيرة الموجودة في الذاكرة (مثل ملف اختاره المستخدم بـ withData).
  static Future<String> uploadBytes({
    required String kind,
    required Uint8List bytes,
    required String fileName,
    required String contentType,
    String? channel,
  }) async {
    final tmp = File('${Directory.systemTemp.path}/up_${DateTime.now().microsecondsSinceEpoch}');
    await tmp.writeAsBytes(bytes);
    try {
      return await uploadFile(kind: kind, file: tmp, fileName: fileName, contentType: contentType, channel: channel);
    } finally {
      try { await tmp.delete(); } catch (_) {}
    }
  }
}
