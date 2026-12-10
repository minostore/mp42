import 'dart:convert';
import 'dart:io';

import 'api_functions.dart';

/// حالة توثيق الهوية كما يرجّعها السيرفر (getIdentityStatus):
/// none | pending | verified | rejected — مع سبب الرفض لو موجود.
class IdentityStatus {
  final String status;
  final String rejectReason;
  final bool verified;
  final List<String> blockedActions;
  final int maxImageBytes;

  const IdentityStatus({
    this.status = 'none',
    this.rejectReason = '',
    this.verified = false,
    this.blockedActions = const <String>[],
    this.maxImageBytes = 512000,
  });

  factory IdentityStatus.fromMap(Map<String, dynamic> m) {
    final raw = (m['identityStatus'] ?? m['status'] ?? 'none').toString();
    final allowed = const {'none', 'pending', 'verified', 'rejected'};
    final status = allowed.contains(raw) ? raw : 'none';
    return IdentityStatus(
      status: status,
      rejectReason: (m['rejectReason'] ?? '').toString(),
      verified: m['verified'] == true || status == 'verified',
      blockedActions: (m['blockedActions'] is List) ? (m['blockedActions'] as List).map((e) => e.toString()).toList() : const <String>[],
      maxImageBytes: m['maxImageBytes'] is num ? (m['maxImageBytes'] as num).toInt() : 512000,
    );
  }

  bool get isPending => status == 'pending';
  bool get isRejected => status == 'rejected';

  /// النص المعروض للمستخدم.
  String get label {
    switch (status) {
      case 'pending':
        return 'قيد المراجعة';
      case 'verified':
        return 'موثّق';
      case 'rejected':
        return 'مرفوض';
      default:
        return 'غير موثّق';
    }
  }
}

/// توثيق الهوية: رفع صورة البطاقة (وجه وضهر) + سيلفي، والسيرفر هو المرجع في الحالة.
/// العقد مطابق لـ src/server/functions/identity.js على المنصة:
///   submitIdentityVerification({ docType, front, back?, selfie? }) — الصور data URL
///   getIdentityStatus() — { identityStatus, rejectReason, verified, blockedActions, docTypes, maxImageBytes }
class IdentityService {
  /// أنواع الوثائق المقبولة على السيرفر.
  static const List<String> docTypes = <String>['national_id', 'passport', 'driver_license'];

  static const Map<String, String> docTypeLabels = <String, String>{
    'national_id': 'بطاقة رقم قومي',
    'passport': 'جواز سفر',
    'driver_license': 'رخصة قيادة',
  };

  /// أقصى حجم للصورة الواحدة قبل التحويل (السيرفر: 700 ألف حرف data URL ≈ 500 كيلوبايت صورة).
  static const int maxImageBytes = 480 * 1024;

  static Future<IdentityStatus> fetch() async {
    final res = await HttpsCallable('getIdentityStatus').call<Map<String, dynamic>>();
    return IdentityStatus.fromMap(Map<String, dynamic>.from(res.data));
  }

  static Future<String> submit({
    required String docType,
    required File front,
    File? back,
    File? selfie,
  }) async {
    final payload = <String, dynamic>{
      'docType': docType,
      'front': await fileToDataUrl(front),
      if (back != null) 'back': await fileToDataUrl(back),
      if (selfie != null) 'selfie': await fileToDataUrl(selfie),
    };
    final res = await HttpsCallable('submitIdentityVerification').call<Map<String, dynamic>>(payload);
    return (res.data['identityStatus'] ?? 'pending').toString();
  }

  /// الصورة → data URL بالشكل اللي السيرفر بيقبله (jpeg/png/webp فقط).
  static Future<String> fileToDataUrl(File file) async {
    final bytes = await file.readAsBytes();
    return 'data:${_mime(bytes)};base64,${base64Encode(bytes)}';
  }

  static String _mime(List<int> b) {
    if (b.length > 8 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47) return 'image/png';
    if (b.length > 12 && b[0] == 0x52 && b[1] == 0x49 && b[2] == 0x46 && b[3] == 0x46 && b[8] == 0x57 && b[9] == 0x45) return 'image/webp';
    return 'image/jpeg';
  }
}
