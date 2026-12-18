import 'package:firebase_auth/firebase_auth.dart';

import 'api_functions.dart';

/// دور المستخدم الحالي كما يراه السيرفر (getMyAdminRole).
class AdminRole {
  final bool isOwner;
  final bool isAdmin;
  final bool isStaff;
  final String fullName;

  const AdminRole({this.isOwner = false, this.isAdmin = false, this.isStaff = false, this.fullName = ''});
}

/// خطأ تغيير الاسم، ومعاه علم لو السيرفر طلب إعادة تأكيد كلمة المرور.
class OwnerNameException implements Exception {
  final String message;
  final bool reauthRequired;
  const OwnerNameException(this.message, {this.reauthRequired = false});
}

/// المالك بس هو اللي بيغيّر اسمه بنفسه، وبعد تأكيد كلمة المرور.
/// التحقق من الدور ومن التعديل نفسه بيحصلوا على السيرفر (getMyAdminRole وupdateOwnerName).
class OwnerProfileService {
  static Future<AdminRole?> myRole() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return null;
    try {
      final res = await FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('getMyAdminRole')
          .call<Map<String, dynamic>>();
      final data = Map<String, dynamic>.from(res.data);
      return AdminRole(
        isOwner: data['isOwner'] == true,
        isAdmin: data['isAdmin'] == true,
        isStaff: data['isStaff'] == true,
        fullName: (data['fullName'] ?? '').toString().trim(),
      );
    } catch (_) {
      return null;
    }
  }

  static Future<bool> isOwner() async => (await myRole())?.isOwner == true;

  /// بيحدّث اسم المالك على السيرفر. لازم يكون فيه تأكيد كلمة مرور حديث (أقل من 5 دقايق)،
  /// وإلا السيرفر بيرجّع REAUTH_REQUIRED.
  static Future<String> updateName(String fullName) async {
    try {
      final res = await FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('updateOwnerName')
          .call<Map<String, dynamic>>({'fullName': fullName});
      final saved = (res.data['fullName'] ?? fullName).toString().trim();
      final user = FirebaseAuth.instance.currentUser;
      if (user != null) {
        try {
          await user.updateDisplayName(saved);
        } catch (_) {
          // الاسم اتحفظ على السيرفر؛ تحديث نسخة الجهاز مش شرط.
        }
      }
      return saved;
    } on FirebaseFunctionsException catch (e) {
      final msg = (e.message ?? '').trim();
      if (msg.contains('REAUTH_REQUIRED')) {
        throw const OwnerNameException('انتهت صلاحية تأكيد كلمة المرور. اكتبها تاني وأعد المحاولة.', reauthRequired: true);
      }
      throw OwnerNameException(msg.isEmpty ? 'تعذر حفظ الاسم. جرب تاني.' : msg);
    } catch (e) {
      if (e is OwnerNameException) rethrow;
      throw const OwnerNameException('تعذر حفظ الاسم. جرب تاني.');
    }
  }
}
