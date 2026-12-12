import 'api_functions.dart';

/// بيانات المستخدمين العامة من السيرفر (`getPublicProfiles`) بدل قراءة مجموعة `users`
/// من المتصفح/التطبيق، لأن قواعد Firestore على /users/{id} مالك-أو-أدمن فأي استعلام
/// من مستخدم عادي بيترفض permission-denied.
///
/// المدخلات: `{ role: 'mufhem' }` (أعلى 500) أو `{ ids: [...] }` (أعلى 300).
/// الرد: `{ profiles: [ { id, fullName, profilePictureUrl, gender, specialization,
/// isVerified, bio, createdAt, role, status, isBanned, publicId, mode, rating,
/// ratingCount, followersCount } ] }` — من غير إيميل ولا موبايل.
class PublicProfilesService {
  PublicProfilesService._();
  static final PublicProfilesService instance = PublicProfilesService._();

  FirebaseFunctions get _fn => FirebaseFunctions.instanceFor(region: 'us-central1');

  Future<List<Map<String, dynamic>>> byRole(String role) async {
    final res = await _fn.httpsCallable('getPublicProfiles').call<Map<String, dynamic>>({'role': role});
    return _profiles(res.data);
  }

  Future<List<Map<String, dynamic>>> byIds(List<String> ids) async {
    final clean = ids.map((e) => e.trim()).where((e) => e.isNotEmpty).toSet().toList();
    if (clean.isEmpty) return const <Map<String, dynamic>>[];
    final res = await _fn.httpsCallable('getPublicProfiles').call<Map<String, dynamic>>({'ids': clean});
    return _profiles(res.data);
  }

  static List<Map<String, dynamic>> _profiles(Map<String, dynamic> d) {
    final list = d['profiles'];
    if (list is! List) return const <Map<String, dynamic>>[];
    return list.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }
}
