import 'api_functions.dart';

class RoleService {
  final FirebaseFunctions _functions = FirebaseFunctions.instance;

  /// تغيير الدور بين مفهم ومستفهم.
  /// اسم الدالة على السيرفر هو `switchAccountMode` بمدخل `role` (نفس اللي بيستخدمه
  /// `setWebRole` في hub_common)؛ الاسم القديم `switchLearningRole` مش منشور وبيرجّع 404.
  Future<String> switchLearningRole(String targetRole) async {
    if (targetRole != 'student' && targetRole != 'instructor') {
      throw ArgumentError('الدور غير مسموح');
    }
    final role = targetRole == 'instructor' ? 'mufhem' : 'mustafhem';

    final result = await _functions.httpsCallable('switchAccountMode').call<Map<String, dynamic>>({'role': role});

    return (result.data['role'] ?? role).toString();
  }
}
