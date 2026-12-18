import 'dart:async';
import 'dart:convert';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:go_router/go_router.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'app_update_service.dart';
import 'notification_router.dart';

/// قنوات الإشعارات على أندرويد: قناة عامة للإشعارات العادية، وقناة منفصلة بصوت مختلف
/// لتذاكر الدعم ورسايل العملاء ومراجعة الطلبات وخدمات الدعم.
class NotificationService {
  static const String ordersChannelId = 'orders_v1';
  static const String supportChannelId = 'support_v1';
  static const String supportChannelName = 'إشعارات الدعم والتذاكر';
  static const String supportChannelDescription = 'تذاكر الدعم ورسايل العملاء ومراجعة الطلبات وخدمات الدعم';
  static const String ordersChannelName = 'إشعارات الطلبات والموافقات';
  static const String ordersChannelDescription = 'الموافقات على الطلبات والكورسات وإشعارات المنصة العامة';
  static const String supportSound = 'support_ping';
  static const String ordersSound = 'orders_ping';

  /// أنواع إشعارات الدعم والمراجعة (صوت مختلف عن إشعارات الموافقة على الطلبات).
  static const Set<String> supportTypes = <String>{
    'support', 'support_ticket', 'support_message', 'support_reply', 'support_chat',
    'support_handoff', 'support_rating', 'support_complaint',
    'ticket_created', 'ticket_message', 'ticket_reply', 'ticket_closed', 'ticket_reopened', 'ticket_rating',
    'order_review', 'request_review', 'offer_review', 'review_request',
  };

  /// هل الإشعار من نوع الدعم/المراجعة؟ السيرفر يقدر يحددها صريح بـ data.channel = 'support'.
  static bool isSupportNotification(Map<String, dynamic> data) {
    // السيرفر بيبعت channelId الصريح: support_v1 للدعم، orders_v1 للموافقات.
    final channelId = (data['channelId'] ?? data['channel_id'] ?? '').toString().trim();
    if (channelId == supportChannelId) return true;
    if (channelId == ordersChannelId) return false;
    final channel = (data['channel'] ?? data['notifyChannel'] ?? data['notify_channel'] ?? '').toString().toLowerCase().trim();
    if (channel == 'support' || channel == 'support_chat') return true;
    if (channel == 'general' || channel == 'default' || channel == 'orders') return false;
    final type = (data['type'] ?? data['kind'] ?? '').toString().toLowerCase().trim();
    if (type.isEmpty) return false;
    if (supportTypes.contains(type)) return true;
    return type.startsWith('support') || type.startsWith('ticket');
  }

  static const AndroidNotificationChannel _ordersChannel = AndroidNotificationChannel(
    ordersChannelId,
    ordersChannelName,
    description: ordersChannelDescription,
    importance: Importance.high,
    playSound: true,
    sound: RawResourceAndroidNotificationSound(ordersSound),
    enableVibration: true,
  );

  static const AndroidNotificationChannel _supportChannel = AndroidNotificationChannel(
    supportChannelId,
    supportChannelName,
    description: supportChannelDescription,
    importance: Importance.high,
    playSound: true,
    sound: RawResourceAndroidNotificationSound(supportSound),
    enableVibration: true,
  );

  /// أصوات مسموح بها بس: أي اسم تاني في data.sound يتجاهل ونرجع لصوت القناة.
  static String? _soundFromData(Object? value) {
    final v = (value ?? '').toString().trim();
    if (v == supportSound || v == ordersSound) return v;
    return null;
  }

  static AndroidNotificationCategory _categoryFromData(Object? value, {required bool support}) {
    switch ((value ?? '').toString().toLowerCase().trim()) {
      case 'message':
        return AndroidNotificationCategory.message;
      case 'email':
        return AndroidNotificationCategory.email;
      case 'call':
        return AndroidNotificationCategory.call;
      case 'reminder':
        return AndroidNotificationCategory.reminder;
      case 'event':
        return AndroidNotificationCategory.event;
      case 'progress':
        return AndroidNotificationCategory.progress;
      case 'status':
        return AndroidNotificationCategory.status;
      case 'order':
      case 'approval':
        return AndroidNotificationCategory.status;
      default:
        return support ? AndroidNotificationCategory.message : AndroidNotificationCategory.status;
    }
  }

  static NotificationDetails _details({required bool support, Map<String, dynamic>? data}) {
    final dataChannel = (data?['channelId'] ?? data?['channel_id'] ?? '').toString().trim();
    final isSupport = dataChannel == supportChannelId
        ? true
        : (dataChannel == ordersChannelId ? false : support);
    final dataSound = _soundFromData(data?['sound']);
    final category = _categoryFromData(data?['category'], support: isSupport);
    if (isSupport) {
      return NotificationDetails(
        android: AndroidNotificationDetails(
          supportChannelId,
          supportChannelName,
          channelDescription: supportChannelDescription,
          importance: Importance.high,
          priority: Priority.high,
          icon: '@mipmap/ic_launcher',
          playSound: true,
          sound: RawResourceAndroidNotificationSound(dataSound ?? supportSound),
          enableVibration: true,
          category: category,
        ),
      );
    }
    return NotificationDetails(
      android: AndroidNotificationDetails(
        ordersChannelId,
        ordersChannelName,
        channelDescription: ordersChannelDescription,
        importance: Importance.high,
        priority: Priority.high,
        icon: '@mipmap/ic_launcher',
        playSound: true,
        sound: RawResourceAndroidNotificationSound(dataSound ?? ordersSound),
        enableVibration: true,
        category: category,
      ),
    );
  }

  FirebaseMessaging get _messaging => FirebaseMessaging.instance;
  FirebaseFirestore get _db => FirebaseFirestore.instance;
  StreamSubscription<String>? _tokenSub;
  StreamSubscription<RemoteMessage>? _messageSub;
  StreamSubscription<User?>? _authSub;
  final FlutterLocalNotificationsPlugin _local = FlutterLocalNotificationsPlugin();

  /// [router] يُستخدم لفتح الشاشة المعنيّة عند الضغط على إشعار محلي (التطبيق في المقدمة).
  Future<void> init({GoRouter? router}) async {
    const android = AndroidInitializationSettings('@mipmap/ic_launcher');
    const ios = DarwinInitializationSettings(requestAlertPermission: true, requestBadgePermission: true, requestSoundPermission: true);
    const localSettings = InitializationSettings(android: android, iOS: ios);
    await _local.initialize(
      localSettings,
      onDidReceiveNotificationResponse: (response) {
        final data = NotificationRouter.decodePayload(response.payload);
        if (data == null) return;
        final route = NotificationRouter.routeFor(data);
        if (route != null && route.isNotEmpty) router?.push(route);
      },
    );
    await _local.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.requestNotificationsPermission();
    final androidPlugin = _local.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    await androidPlugin?.createNotificationChannel(_ordersChannel);
    await androidPlugin?.createNotificationChannel(_supportChannel);
    await _messaging.setAutoInitEnabled(true);
    final messagingSettings = await _messaging.requestPermission(alert: true, badge: true, sound: true, provisional: false);
    if (messagingSettings.authorizationStatus == AuthorizationStatus.denied) return;
    final user = FirebaseAuth.instance.currentUser;
    if (user != null) await _saveToken(user.uid);
    await _authSub?.cancel();
    _authSub = FirebaseAuth.instance.authStateChanges().listen((user) async {
      if (user != null) {
        try { await _saveToken(user.uid); } catch (_) {}
      }
    });
    await _messageSub?.cancel();
    _messageSub = FirebaseMessaging.onMessage.listen((message) async {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid == null) return;
      // إشعار «فيه تحديث جديد» ما يظهرش لو الجهاز على آخر إصدار بالفعل.
      if ((message.data['type'] ?? '').toString() == 'app_update') {
        final target = int.tryParse((message.data['versionCode'] ?? '').toString()) ?? 0;
        if (target > 0) {
          try {
            final info = await PackageInfo.fromPlatform();
            final current = AppUpdateService.normalizeVersionCode(int.tryParse(info.buildNumber) ?? 0);
            if (current >= target) return;
          } catch (_) {}
        }
      }
      final n = message.notification;
      final title = n?.title ?? message.data['title'] ?? '';
      final body = n?.body ?? message.data['body'] ?? '';
      await _local.show(
        DateTime.now().millisecondsSinceEpoch.remainder(2147483647),
        title.toString(),
        body.toString(),
        _details(
          support: isSupportNotification(Map<String, dynamic>.from(message.data)),
          data: Map<String, dynamic>.from(message.data),
        ),
      );
    });
    _tokenSub = _messaging.onTokenRefresh.listen((token) async {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid == null || token.isEmpty) return;
      await _saveToken(uid, token);
    });
  }

  Future<void> _saveToken(String uid, [String? suppliedToken]) async {
    final token = suppliedToken ?? await _messaging.getToken();
    if (token == null || token.isEmpty) return;
    await _db.collection('users').doc(uid).collection('fcmTokens').doc(token).set({
      'token': token, 'platform': 'flutter', 'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    await _db.collection('devices').doc(token).set({
      'uid': uid, 'token': token, 'platform': 'flutter', 'lastSeenAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  Future<void> dispose() async {
    await _tokenSub?.cancel();
    await _messageSub?.cancel();
    await _authSub?.cancel();
  }
}
