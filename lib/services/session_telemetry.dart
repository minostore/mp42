import 'dart:async';
import 'dart:convert';

import 'package:battery_plus/battery_plus.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// نوع الجلسة: استفهام (محاضرة) أو مجموعة.
enum SessionKind { istifham, group }

/// وضع الوسائط داخل الجلسة.
enum SessionMediaMode { audioOnly, audioVideo, screenShare }

/// سبب انتهاء الجلسة.
enum SessionEndReason { left, endedByModerator, disconnected, appClosed, error, unknown }

/// الوجهة اللي السجل بيتبعت لها. لسه فاضي لحد ما عقد الويب يوصل:
/// التطبيق بيجمع ويسجل محليًا، ولما العقد يوصل بنعمل Adapter واحد
/// (SessionTelemetryService.toContract) ونربط الـsink.
abstract class SessionTelemetrySink {
  Future<void> send(Map<String, dynamic> session);
}

/// سجل جلسات الاتصال: نبضة كل ٣٠ ثانية + أحداث Agora + بداية/نهاية الجلسة.
///
/// كل حاجة بتتخزن بشكل محايد (أسماء داخلية) لحد ما العقد يوصل، وبيتسجل محليًا
/// كمان عشان خروج مفاجئ أو انقطاع ما يضيّعش السجل.
class SessionTelemetryService {
  SessionTelemetryService._();
  static final SessionTelemetryService instance = SessionTelemetryService._();

  /// الوجهة (تتحدد لما العقد يوصل). من غيرها السجل بيتخزن محليًا بس.
  SessionTelemetrySink? sink;

  static const Duration heartbeatEvery = Duration(seconds: 30);
  static const String _queueKey = 'session_telemetry_queue_v1';
  static const int _maxQueued = 30; // آخر ٣٠ جلسة على الأكثر

  Timer? _timer;
  String? _sessionId;
  SessionKind? _kind;
  String _role = 'participant';
  String _userId = '';
  String _appVersion = '';
  String _platform = 'android';
  DateTime? _startedAt;
  DateTime? _endedAt;
  bool _ended = false;

  // حالة الوسائط والحالة المعروفة الأخيرة
  bool _mic = false;
  bool _camera = false;
  bool _screen = false;
  int? _rttMs;
  double? _packetLossPct;
  String _network = '';
  int? _batteryPct;
  String? _lastNetworkQualityTx;
  String? _lastNetworkQualityRx;
  String? _lastConnectionState;

  final List<Map<String, dynamic>> _events = <Map<String, dynamic>>[];
  final List<Map<String, dynamic>> _heartbeats = <Map<String, dynamic>>[];

  bool get isRunning => _sessionId != null && !_ended;
  String? get sessionId => _sessionId;

  /// بدء الجلسة. بيتنادى بعد نجاح الدخول للقناة.
  Future<void> start({
    required String sessionId,
    required SessionKind kind,
    String role = 'participant',
    String userId = '',
    bool micOn = false,
    bool cameraOn = false,
    bool screenSharing = false,
  }) async {
    if (isRunning) await end(reason: SessionEndReason.unknown, endedBy: 'unknown');
    _sessionId = sessionId;
    _kind = kind;
    _role = role;
    _userId = userId;
    _ended = false;
    _endedAt = null;
    _startedAt = DateTime.now();
    _mic = micOn;
    _camera = cameraOn;
    _screen = screenSharing;
    _rttMs = null;
    _packetLossPct = null;
    _lastNetworkQualityTx = null;
    _lastNetworkQualityRx = null;
    _lastConnectionState = null;
    _events.clear();
    _heartbeats.clear();
    await _loadDeviceInfo();
    _timer?.cancel();
    _timer = Timer.periodic(heartbeatEvery, (_) => heartbeat());
    await heartbeat();
  }

  /// نبضة واحدة (٣٠ ثانية). بتتنادى تلقائيًا وبتحتاجش تدخّل.
  Future<void> heartbeat() async {
    if (_sessionId == null || _ended) return;
    await _refreshNetwork();
    await _refreshBattery();
    _heartbeats.add(<String, dynamic>{
      'at': DateTime.now().toIso8601String(),
      'network': _network,
      'rttMs': _rttMs,
      'packetLossPct': _packetLossPct,
      'mic': _mic,
      'camera': _camera,
      'screenShare': _screen,
      'appVersion': _appVersion,
      'batteryPct': _batteryPct,
      'networkQualityTx': _lastNetworkQualityTx,
      'networkQualityRx': _lastNetworkQualityRx,
    });
  }

  /// تحديث حالة الوسائط (مايك/كاميرا/مشاركة شاشة) — بيتسجل كحدث لو اتغيرت.
  void mediaState({bool? micOn, bool? cameraOn, bool? screenSharing}) {
    if (_sessionId == null || _ended) return;
    final changed = <String, dynamic>{};
    if (micOn != null && micOn != _mic) {
      _mic = micOn;
      changed['mic'] = micOn;
    }
    if (cameraOn != null && cameraOn != _camera) {
      _camera = cameraOn;
      changed['camera'] = cameraOn;
    }
    if (screenSharing != null && screenSharing != _screen) {
      _screen = screenSharing;
      changed['screenShare'] = screenSharing;
    }
    if (changed.isNotEmpty) {
      changed['mediaMode'] = mediaMode.name;
      event('media_state_changed', data: changed);
    }
  }

  /// إحصاءات Agora (onRtcStats) — بتحدّث rtt وفقد الحزم اللي النبضة بتاخدها.
  void rtcStats({int? gatewayRtt, int? txPacketLossRate, int? rxPacketLossRate}) {
    if (_sessionId == null || _ended) return;
    if (gatewayRtt != null) _rttMs = gatewayRtt;
    final tx = txPacketLossRate;
    final rx = rxPacketLossRate;
    if (tx != null || rx != null) {
      final a = (tx ?? 0).toDouble();
      final b = (rx ?? 0).toDouble();
      _packetLossPct = a > b ? a : b;
    }
  }

  // ===== أحداث Agora =====
  void userJoined(int uid) => event('user_joined', data: {'uid': uid});

  void userLeft(int uid, {String? reason}) => event('user_left', data: {'uid': uid, 'reason': reason});

  void connectionStateChanged(String state, String reason) {
    if (_lastConnectionState == state) return;
    _lastConnectionState = state;
    event('connection_state_changed', data: {'state': state, 'reason': reason});
  }

  void networkQuality(int uid, String txQuality, String rxQuality) {
    _lastNetworkQualityTx = txQuality;
    _lastNetworkQualityRx = rxQuality;
    event('network_quality', data: {'uid': uid, 'tx': txQuality, 'rx': rxQuality});
  }

  void agoraError(String code, String? message) => event('agora_error', data: {'code': code, 'message': message ?? ''});

  void remoteVideoState(int uid, String state, String reason) => event('remote_video_state_changed', data: {'uid': uid, 'state': state, 'reason': reason});

  void remoteAudioState(int uid, String state, String reason) => event('remote_audio_state_changed', data: {'uid': uid, 'state': state, 'reason': reason});

  /// حدث عام بأي اسم — للتوثيق والتوسعة.
  void event(String name, {Map<String, dynamic>? data}) {
    if (_sessionId == null) return;
    _events.add(<String, dynamic>{
      'at': DateTime.now().toIso8601String(),
      'name': name,
      if (data != null && data.isNotEmpty) 'data': data,
    });
  }

  SessionMediaMode get mediaMode {
    if (_screen) return SessionMediaMode.screenShare;
    if (_camera) return SessionMediaMode.audioVideo;
    return SessionMediaMode.audioOnly;
  }

  /// إنهاء الجلسة بشكل طبيعي وتسليم السجل.
  Future<void> end({
    required SessionEndReason reason,
    String? endedBy,
  }) async {
    if (_sessionId == null || _ended) return;
    _ended = true;
    _endedAt = DateTime.now();
    _timer?.cancel();
    _timer = null;
    // نبضة أخيرة عشان الحالة المعروفة تبقى محدّثة لحظة الخروج.
    await heartbeat();
    final record = _record(reason: reason, endedBy: endedBy);
    await _deliver(record);
    _reset();
  }

  /// خروج مفاجئ (إغلاق التطبيق/انقطاع/تدمير الشاشة): بنسجل آخر حالة معروفة.
  Future<void> abrupt({String reason = 'abrupt_exit'}) async {
    if (_sessionId == null || _ended) return;
    _ended = true;
    _endedAt = DateTime.now();
    _timer?.cancel();
    _timer = null;
    final record = _record(reason: SessionEndReason.appClosed, endedBy: 'unknown', extraEndReason: reason);
    await _deliver(record);
    _reset();
  }

  Map<String, dynamic> _record({required SessionEndReason reason, String? endedBy, String? extraEndReason}) {
    return <String, dynamic>{
      'sessionId': _sessionId,
      'kind': _kind?.name,
      'role': _role,
      'userId': _userId,
      'appVersion': _appVersion,
      'platform': _platform,
      'startedAt': _startedAt?.toIso8601String(),
      'endedAt': _endedAt?.toIso8601String(),
      'mediaMode': mediaMode.name,
      'endedBy': endedBy ?? 'unknown',
      'endReason': (extraEndReason ?? reason.name),
      'lastKnown': <String, dynamic>{
        'network': _network,
        'rttMs': _rttMs,
        'packetLossPct': _packetLossPct,
        'mic': _mic,
        'camera': _camera,
        'screenShare': _screen,
        'batteryPct': _batteryPct,
        'connectionState': _lastConnectionState,
        'networkQualityTx': _lastNetworkQualityTx,
        'networkQualityRx': _lastNetworkQualityRx,
      },
      'events': List<Map<String, dynamic>>.from(_events),
      'heartbeats': List<Map<String, dynamic>>.from(_heartbeats),
    };
  }

  /// تسليم السجل: لو فيه sink بنبعته، وأي فشل بيرجع للطابور المحلي.
  Future<void> _deliver(Map<String, dynamic> record) async {
    final s = sink;
    if (s != null) {
      try {
        await s.send(toContract(record));
        return;
      } catch (_) {
        // فشل الإرسال: بنحفظه محليًا ونكمّل.
      }
    }
    await _enqueue(record);
  }

  /// تحويل السجل لشكل العقد. **لسه مش متظبط** لحد ما عقد الويب يوصل —
  /// ده المكان الوحيد اللي بيتغير فيه أسماء الحقول.
  Map<String, dynamic> toContract(Map<String, dynamic> record) => record;

  Future<void> _enqueue(Map<String, dynamic> record) async {
    try {
      final sp = await SharedPreferences.getInstance();
      final raw = sp.getStringList(_queueKey) ?? <String>[];
      raw.add(jsonEncode(record));
      while (raw.length > _maxQueued) {
        raw.removeAt(0);
      }
      await sp.setStringList(_queueKey, raw);
    } catch (_) {}
  }

  /// السجلات المحفوظة (للتشخيص، ولما الـsink يتظبط بيتبعت اللي فيها).
  Future<List<Map<String, dynamic>>> pending() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final raw = sp.getStringList(_queueKey) ?? <String>[];
      return raw.map((e) {
        try {
          return jsonDecode(e) as Map<String, dynamic>;
        } catch (_) {
          return <String, dynamic>{};
        }
      }).where((e) => e.isNotEmpty).toList();
    } catch (_) {
      return <Map<String, dynamic>>[];
    }
  }

  /// إرسال السجلات المعلّقة (بعد ما الـsink يتظبط).
  Future<int> flushPending() async {
    final s = sink;
    if (s == null) return 0;
    final items = await pending();
    if (items.isEmpty) return 0;
    final left = <String>[];
    for (final item in items) {
      try {
        await s.send(toContract(item));
      } catch (_) {
        left.add(jsonEncode(item));
      }
    }
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setStringList(_queueKey, left);
    } catch (_) {}
    return items.length - left.length;
  }

  Future<void> _loadDeviceInfo() async {
    try {
      final info = await PackageInfo.fromPlatform();
      _appVersion = info.version.isEmpty ? info.buildNumber : '${info.version}+${info.buildNumber}';
    } catch (_) {}
    try {
      final d = await DeviceInfoPlugin().deviceInfo;
      _platform = d.data['version.sdkInt'] != null ? 'android' : 'android';
    } catch (_) {}
    await _refreshNetwork();
    await _refreshBattery();
  }

  Future<void> _refreshNetwork() async {
    try {
      final r = await Connectivity().checkConnectivity();
      _network = r.isEmpty ? 'unknown' : r.first.name;
    } catch (_) {
      _network = _network.isEmpty ? 'unknown' : _network;
    }
  }

  Future<void> _refreshBattery() async {
    try {
      final level = await Battery().batteryLevel;
      if (level >= 0) _batteryPct = level;
    } catch (_) {}
  }

  void _reset() {
    _sessionId = null;
    _kind = null;
    _startedAt = null;
    _ended = false;
    _events.clear();
    _heartbeats.clear();
  }

  /// للتشخيص فقط.
  @visibleForTesting
  Map<String, dynamic> debugState() => <String, dynamic>{
        'running': isRunning,
        'sessionId': _sessionId,
        'events': _events.length,
        'heartbeats': _heartbeats.length,
      };
}
