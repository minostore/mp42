import 'api_functions.dart';

/// إشعارات المستخدم: القراءة من `users/{uid}/notifications`، والتحديد عبر دوال السيرفر.
/// مفيش أي كتابة إشعارات من التطبيق.
class NotificationsService {
  NotificationsService._();
  static final NotificationsService instance = NotificationsService._();

  Future<Map<String, dynamic>> _call(String name, [Map<String, dynamic> data = const {}]) async {
    final r = await FirebaseFunctions.instanceFor(region: 'us-central1').httpsCallable(name).call<Map<String, dynamic>>(data);
    return Map<String, dynamic>.from(r.data);
  }

  /// تحديد إشعارات كمقروءة. من غير [ids] يعني الكل. ترجع عدد اللي اتحدد.
  Future<int> markRead({List<String>? ids}) async {
    final d = await _call('markNotificationsRead', {
      if (ids != null && ids.isNotEmpty) 'ids': ids,
    });
    return (d['marked'] is num) ? (d['marked'] as num).toInt() : 0;
  }

  Future<int> unreadCount() async {
    final d = await _call('getUnreadNotificationCount');
    return (d['count'] is num) ? (d['count'] as num).toInt() : 0;
  }
}
