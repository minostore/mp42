import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

/// قاعدة الجنس في الاستفهامات: الذكر لا يقدّم عرضًا لمستفهمة، والأنثى لا تقدّم عرضًا لمستفهم،
/// والمستفهم لا يرى المفهمين من الجنس الآخر في القوائم (بند 50).
/// (القاعدة نفسها مفروضة في firestore.rules من جهة الخادم، وهذا فحص مبكر لرسالة واضحة.)
class GenderRules {
  static Future<String> genderOf(String uid) async {
    final d = await FirebaseFirestore.instance.collection('users').doc(uid).get();
    return normalize((d.data()?['gender'] ?? '').toString());
  }

  /// يوحّد صيغ الجنس المختلفة (male/female/ذكر/أنثى) إلى male أو female أو ''.
  static String normalize(String g) {
    final v = g.trim().toLowerCase();
    if (v.isEmpty) return '';
    if (v.startsWith('f') || v.contains('أنث') || v.contains('انث')) return 'female';
    if (v.startsWith('m') || v.contains('ذكر')) return 'male';
    return '';
  }

  static const String blockedText = 'لا يمكنك التواصل مع هذا المستخدم';

  /// يرجّع null لو مسموح، وإلا رسالة السبب.
  static Future<String?> offerBlockReason({required String mufhemUid, required String mustafhemUid}) async {
    final a = await genderOf(mufhemUid);
    final b = await genderOf(mustafhemUid);
    if (a.isEmpty || b.isEmpty) return null; // حسابات قديمة بدون جنس: لا نمنع
    if (a != b) {
      return blockedText;
    }
    return null;
  }

  /// هل خطأ السيرفر رفض بسبب قاعدة الجنس؟ (permission-denied عند إرسال عرض/استفهام)
  static String? serverBlockMessage(Object error) {
    if (error is FirebaseException && error.code == 'permission-denied') return blockedText;
    return null;
  }

  /// جنس المستخدم الحالي ودوره، لتقرير الفلترة في القوائم.
  static Future<Viewer?> viewer() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return null;
    final d = await FirebaseFirestore.instance.collection('users').doc(uid).get();
    final m = d.data() ?? const <String, dynamic>{};
    final role = (m['role'] ?? '').toString();
    final mode = (m['mode'] ?? m['accountType'] ?? '').toString();
    final isAdmin = m['isAdmin'] == true || role == 'admin';
    final isMufhem = role == 'mufhem' || mode == 'mofahhem';
    return Viewer(
      gender: normalize((m['gender'] ?? '').toString()),
      isMustafhem: !isAdmin && !isMufhem,
    );
  }

  /// خريطة uid → جنس لكل المفهمين لفلترة قوائم الأعمال.
  /// استعلامان مفردان ودمج في العميل: OR على حقلين محتاج فهرس مركّب، والدمج هنا بيشيل
  /// الحاجة للفهرس ويشتغل على أي مشروع.
  static Future<Map<String, String>> mufhemGenders() async {
    final col = FirebaseFirestore.instance.collection('users');
    final snaps = await Future.wait([
      col.where('role', isEqualTo: 'mufhem').get(),
      col.where('mode', isEqualTo: 'mofahhem').get(),
    ]);
    final genders = <String, String>{};
    for (final snap in snaps) {
      for (final d in snap.docs) {
        final g = normalize((d.data()['gender'] ?? '').toString());
        if (g.isNotEmpty) genders[d.id] = g;
      }
    }
    return genders;
  }
}

/// المستخدم الحالي من ناحية قاعدة الجنس: جنسه وهل هو مستفهم.
class Viewer {
  final String gender;
  final bool isMustafhem;
  const Viewer({required this.gender, required this.isMustafhem});

  /// المستفهم لا يرى حسابًا من الجنس الآخر (الحسابات بدون جنس تظهر).
  bool hides(String otherGender) {
    if (!isMustafhem || gender.isEmpty) return false;
    final other = GenderRules.normalize(otherGender);
    if (other.isEmpty) return false;
    return other != gender;
  }
}
