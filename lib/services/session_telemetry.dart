import 'dart:async';
import 'dart:convert';

import 'package:battery_plus/battery_plus.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api_functions.dart';

/// نوع الجلسة: استفهام (محاضرة) أو مجموعة.
enum SessionKind { istifham, group }

/// سبب انتهاء الجلسة — نفس قيم العقد: left · disconnected · timeout · kicked · ended · app_closed · unknown
enum SessionEndReason { left, disconnected, timeout, kicked, ended, app_closed, unknown }

/// سجل جلسات الاتصال على العقد المتفق عليه مع المنصة:
/// - `sessionLogStart` عند الدخول (السيرفر بيفتح السجل تلقائي، فالنداء اختياري).
/// - `sessionHeartbeat` كل ٣٠ ثانية (أقصى معدل مسموح ٢٠ ثانية لكل مستخدم).
/// - `sessionEvent` بدفعات حتى ٥٠ حدث (join · leave · error · reconnect · media_change · screen_share · network).
/// - `sessionLogEnd` عند الخروج.
/// - `sessionLogBatch` لدفعة الجلسات اللي اتحفظت محليًا (حتى ٤٠).
///
/// كل حاجة بتتسجل محليًا كمان، فلو الشبكة قطعت أو التطبيق قفل فجأة السجل مايضيعش.
class SessionTelemetryService {
  SessionTelemetryService._();
  static final SessionTelemetryService instance = SessionTelemetryService._();

  /// إيقاف الإرسال للسيرفر (للاختبارات أو لو حبينا نجمّع محليًا بس).
  bool uploadEnabled = true;

  static const Duration heartbeatEvery = Duration(seconds: 30);
  static const String _queueKey = 'session_telemetry_queue_v1';
  static const int _maxQueued = 40; // حد الـsessionLogBatch
  static const int _maxEventsPerBatch = 50; // حد الـsessionEvent

  Timer? _timer;
  String? _sessionLogId;
  String? _sessionId;
  SessionKind? _kind;
  String? _groupId;
  String? _requestId;
  String _role = 'unknown';
  String _userId = '';
  String _appVersion = '';
  String _deviceModel = '';
  String _osVersion = '';
  DateTime? _startedAt;
  bool _ended = false;
  bool _flushing = false;
  /// نداءات السيرفر اترفضت (عضوية/سجل مقفول): منكمل محليًا من غير محاولات متكررة.
  bool _uploadBlocked = false;

  // حالة الوسائط
  bool _mic = false;
  bool _camera = false;
  bool _screen = false;

  // آخر إحصائيات
  int? _rttMs;
  double? _packetLossPct;
  String _network = '';
  String? _networkQuality;
  int? _batteryPct;
  String? _lastConnectionState;

  final List<Map<String, dynamic>> _pendingEvents = <Map<String, dynamic>>[];
  final List<Map<String, dynamic>> _heartbeats = <Map<String, dynamic>>[];
  final List<Map<String, dynamic>> _events = <Map<String, dynamic>>[];

  bool get isRunning => _sessionId != null && !_ended;
  String? get sessionLogId => _sessionLogId;

  // ============================ دورة الحياة ============================

  /// بدء الجلسة بعد نجاح الدخول للقناة.
  Future<void> start({
    required String sessionId,
    required SessionKind kind,
    String? groupId,
    String? requestId,
    String role = 'unknown',
    String userId = '',
    bool micOn = false,
    bool cameraOn = false,
    bool screenSharing = false,
  }) async {
    if (isRunning) await end(reason: SessionEndReason.unknown, endedBy: 'unknown');
    _sessionId = sessionId;
    _kind = kind;
    _groupId = groupId;
    _requestId = requestId;
    _role = _normalizeRole(role);
    _userId = userId;
    _startedAt = DateTime.now();
    _ended = false;
    _mic = micOn;
    _camera = cameraOn;
    _screen = screenSharing;
    _rttMs = null;
    _packetLossPct = null;
    _networkQuality = null;
    _lastConnectionState = null;
    _pendingEvents.clear();
    _heartbeats.clear();
    _events.clear();

    await _loadDeviceInfo();

    // محاولة تفريغ الجلسات القديمة المحفوظة محليًا (late:true).
    unawaited(flushPending());

    // نداء اختياري: السيرفر بيفتح السجل تلقائي، ولو رجع id بنستخدمه.
    _sessionLogId = await _logStart();

    _timer?.cancel();
    _timer = Timer.periodic(heartbeatEvery, (_) => heartbeat());
    await heartbeat();
  }

  /// نبضة كل ٣٠ ثانية.
  Future<void> heartbeat() async {
    if (_sessionId == null || _ended) return;
    await _refreshNetwork();
    await _refreshBattery();
    final at = DateTime.now().toIso8601String();
    final payload = <String, dynamic>{
      'sessionLogId': _sessionLogId,
      'at': at,
      'rttMs': _rttMs,
      'packetLossPct': _packetLossPct,
      'networkQuality': _networkQuality,
      'networkType': _network,
      'mediaMode': _mediaModeMap(),
      'audioOnly': !_camera && !_screen,
      'cameraOn': _camera,
      'screenSharing': _screen,
      'appVersion': _appVersion,
      'deviceModel': _deviceModel,
      'osVersion': _osVersion,
      'batteryPct': _batteryPct,
      'role': _role,
    };
    _heartbeats.add(payload);
    // النبضة بتتمم كمان على الأحداث المعلّقة.
    await _flushEvents();
    if (!uploadEnabled || _uploadBlocked || _sessionLogId == null) return;
    try {
      await FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('sessionHeartbeat')
          .call<Map<String, dynamic>>(payload)
          .timeout(const Duration(seconds: 12));
    } on FirebaseFunctionsException catch (e) {
      // عضوية غير مؤكدة أو سجل مقفول: منكمل بهدوء (السجل بيتحفظ محليًا).
      if (_isFatal(e)) _uploadBlocked = true;
    } catch (_) {
      // فشل شبكة: عادي، النبضة الجاية هتحاول تاني.
    }
  }

  /// تحديث حالة الوسائط.
  void mediaState({bool? micOn, bool? cameraOn, bool? screenSharing}) {
    if (_sessionId == null || _ended) return;
    final changed = <String, dynamic>{};
    if (micOn != null && micOn != _mic) {
      _mic = micOn;
      changed['audio'] = micOn;
    }
    if (cameraOn != null && cameraOn != _camera) {
      _camera = cameraOn;
      changed['video'] = cameraOn;
    }
    if (screenSharing != null && screenSharing != _screen) {
      _screen = screenSharing;
      changed['screenShare'] = screenSharing;
    }
    if (changed.isEmpty) return;
    final isScreen = changed.containsKey('screenShare');
    _addEvent(
      isScreen ? 'screen_share' : 'media_change',
      source: 'client',
      data: {
        ...changed,
        'mediaMode': _mediaModeMap(),
        'audioOnly': !_camera && !_screen,
      },
    );
  }

  /// إحصاءات Agora (onRtcStats).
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

  // ============================ أحداث Agora ============================

  /// انضمام مشارك: [uid] هو معرّف المستخدم على المنصة (Firebase) لو معروف،
  /// و[agoraUid] هو الرقم الداخلي لـAgora (للتتبع بس).
  void userJoined(int agoraUid, {String? uid}) => _addEvent(
        'join',
        source: 'sdk',
        data: {'uid': (uid ?? '').isNotEmpty ? uid : agoraUid, 'agoraUid': agoraUid, 'name': 'user_joined'},
      );

  void userLeft(int agoraUid, {String? uid, String? reason}) => _addEvent(
        'leave',
        source: 'sdk',
        data: {'uid': (uid ?? '').isNotEmpty ? uid : agoraUid, 'agoraUid': agoraUid, 'leaveReason': _leaveReason(reason)},
      );

  void connectionStateChanged(String state, String reason) {
    if (_lastConnectionState == state) return;
    _lastConnectionState = state;
    final st = state.toLowerCase();
    final type = (st.contains('reconnect') || st.contains('connecting')) ? 'reconnect' : 'network';
    _addEvent(type, source: 'sdk', data: {'state': state, 'reason': reason, 'name': 'connection_state_changed'});
  }

  void networkQuality(int uid, String txQuality, String rxQuality) {
    _networkQuality = txQuality;
    _addEvent('network', source: 'network', data: {'uid': uid, 'tx': txQuality, 'rx': rxQuality});
  }

  void agoraError(String code, String? message) => _addEvent(
        'error',
        source: 'sdk',
        data: {'code': code, 'message': message ?? ''},
      );

  void remoteVideoState(int uid, String state, String reason) => _addEvent(
        'media_change',
        source: 'sdk',
        data: {'uid': uid, 'state': state, 'reason': reason, 'name': 'remote_video_state_changed'},
      );

  void remoteAudioState(int uid, String state, String reason) => _addEvent(
        'media_change',
        source: 'sdk',
        data: {'uid': uid, 'state': state, 'reason': reason, 'name': 'remote_audio_state_changed'},
      );

  // ============================ النهاية ============================

  /// إنهاء طبيعي.
  Future<void> end({required SessionEndReason reason, String? endedBy}) async {
    if (_sessionId == null || _ended) return;
    _ended = true;
    _timer?.cancel();
    _timer = null;
    await heartbeat();
    await _flushEvents();
    final endReason = reason.name;
    final by = endedBy ?? 'unknown';
    if (uploadEnabled && !_uploadBlocked && _sessionLogId != null) {
      try {
        await FirebaseFunctions.instanceFor(region: 'us-central1')
            .httpsCallable('sessionLogEnd')
            .call<Map<String, dynamic>>({
          'sessionLogId': _sessionLogId,
          'endReason': endReason,
          'endedBy': by,
          'summary': _summary(),
        }).timeout(const Duration(seconds: 12));
        _reset();
        return;
      } on FirebaseFunctionsException catch (e) {
        // السجل مقفول/مكرر أو مفيش عضوية: مفيش داعي نعيد الإرسال.
        if (_isFatal(e) || _isClosed(e)) {
          _reset();
          return;
        }
      } catch (_) {
        // فشل شبكة: بنحفظ الجلسة كاملة في الطابور وتتبعت batch بعدين.
      }
    }
    await _enqueue(_sessionRecord(endReason: endReason, endedBy: by));
    _reset();
  }

  /// خروج مفاجئ (إغلاق التطبيق/انقطاع/تدمير الشاشة).
  Future<void> abrupt() async {
    if (_sessionId == null || _ended) return;
    await end(reason: SessionEndReason.app_closed, endedBy: 'unknown');
  }

  // ============================ الداخل ============================

  void _addEvent(String type, {required String source, Map<String, dynamic>? data}) {
    if (_sessionId == null) return;
    final e = <String, dynamic>{
      'type': type,
      'source': source,
      'at': DateTime.now().toIso8601String(),
      if (data != null) ...data,
    };
    _pendingEvents.add(e);
    _events.add(e);
    // الأخطاء بتتبعت فورًا، والباقي بيتجمع لحد النبضة أو ٥٠ حدث.
    if (type == 'error' || _pendingEvents.length >= _maxEventsPerBatch) {
      unawaited(_flushEvents());
    }
  }

  Future<void> _flushEvents() async {
    if (_pendingEvents.isEmpty) return;
    final batch = List<Map<String, dynamic>>.from(_pendingEvents.take(_maxEventsPerBatch));
    _pendingEvents.removeRange(0, batch.length);
    if (!uploadEnabled || _uploadBlocked || _sessionLogId == null) return;
    try {
      await FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('sessionEvent')
          .call<Map<String, dynamic>>({'sessionLogId': _sessionLogId, 'events': batch})
          .timeout(const Duration(seconds: 12));
    } on FirebaseFunctionsException catch (e) {
      if (_isFatal(e)) {
        _uploadBlocked = true; // مفيش عضوية/السجل مقفول: منكمل محليًا من غير محاولات.
      } else {
        _pendingEvents.insertAll(0, batch);
      }
    } catch (_) {
      _pendingEvents.insertAll(0, batch);
    }
  }

  Future<String?> _logStart() async {
    if (!uploadEnabled) return null;
    try {
      final res = await FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('sessionLogStart')
          .call<Map<String, dynamic>>({
        'groupId': _groupId,
        'requestId': _requestId,
        'role': _role,
        'mediaMode': _mediaModeMap(),
        'startedAt': _startedAt?.toIso8601String(),
      }).timeout(const Duration(seconds: 12));
      final id = (res.data['sessionLogId'] ?? '').toString();
      return id.isEmpty ? null : id;
    } on FirebaseFunctionsException catch (e) {
      if (_isFatal(e)) _uploadBlocked = true;
      return null; // السيرفر بيفتح السجل بنفسه؛ هنكمل ونبعت batch في الآخر.
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic> _mediaModeMap() => <String, dynamic>{
        'audio': _mic,
        'video': _camera,
        'screenShare': _screen,
      };

  Map<String, dynamic> _summary() => <String, dynamic>{
        'events': _events.length,
        'heartbeats': _heartbeats.length,
        'mediaMode': _mediaModeMap(),
        'appVersion': _appVersion,
      };

  Map<String, dynamic> _sessionRecord({required String endReason, required String endedBy}) {
    return <String, dynamic>{
      'kind': _kind?.name,
      'groupId': _groupId,
      'requestId': _requestId,
      'title': null,
      'room': _sessionId,
      'hostUid': _role == 'mufhem' ? _userId : null,
      'mediaMode': _mediaModeMap(),
      'startedAt': _startedAt?.toIso8601String(),
      'endedAt': DateTime.now().toIso8601String(),
      'endedBy': endedBy,
      'endReason': endReason,
      'participants': _participants(),
      'errors': _events.where((e) => e['type'] == 'error').toList(),
      'appSummary': _summary(),
    };
  }

  /// المشاركون: من أحداث الدخول والخروج + صاحب الجهاز.
  List<Map<String, dynamic>> _participants() {
    final ids = <String>{if (_userId.isNotEmpty) _userId};
    for (final e in _events) {
      final uid = e['uid'];
      if (uid != null) ids.add(uid.toString());
    }
    return ids.map((id) => <String, dynamic>{'uid': id}).toList();
  }

  /// أخطاء مش هتتحل بإعادة المحاولة (عضوية/صلاحية).
  bool _isFatal(FirebaseFunctionsException e) {
    final code = e.code.toLowerCase();
    final msg = (e.message ?? '').toLowerCase();
    return code.contains('permission') || msg.contains('permission-denied') || msg.contains('unauthenticated');
  }

  /// السجل اتقفل أو الجلسة اتسجلت قبل كده.
  bool _isClosed(FirebaseFunctionsException e) {
    final msg = (e.message ?? '').toLowerCase();
    return msg.contains('already_closed') || msg.contains('duplicate') || msg.contains('skipped');
  }

  String _normalizeRole(String r) {
    const ok = {'mufhem', 'mustafhem', 'owner', 'editor', 'student', 'admin', 'unknown'};
    return ok.contains(r) ? r : 'unknown';
  }

  /// سبب خروج الطرف الآخر من Agora → leaveReason في العقد.
  String _leaveReason(String? agoraReason) {
    final r = (agoraReason ?? '').toLowerCase();
    if (r.contains('quit')) return 'left';
    if (r.contains('dropped')) return 'disconnected';
    if (r.contains('become')) return 'timeout';
    return 'unknown';
  }

  // ============================ الطابور المحلي ============================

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

  Future<List<Map<String, dynamic>>> pending() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final raw = sp.getStringList(_queueKey) ?? <String>[];
      return raw
          .map((e) {
            try {
              return jsonDecode(e) as Map<String, dynamic>;
            } catch (_) {
              return <String, dynamic>{};
            }
          })
          .where((e) => e.isNotEmpty)
          .toList();
    } catch (_) {
      return <Map<String, dynamic>>[];
    }
  }

  /// إرسال الجلسات المحفوظة عبر sessionLogBatch (حتى ٤٠).
  Future<int> flushPending() async {
    if (!uploadEnabled || _flushing) return 0;
    _flushing = true;
    try {
      final items = await pending();
      if (items.isEmpty) return 0;
      final batch = items.take(_maxQueued).toList();
      try {
        await FirebaseFunctions.instanceFor(region: 'us-central1')
            .httpsCallable('sessionLogBatch')
            .call<Map<String, dynamic>>({'sessions': batch})
            .timeout(const Duration(seconds: 25));
      } on FirebaseFunctionsException catch (e) {
        // already_closed / skipped / duplicate: الجلسة محسوبة خلاص — تتشال من الطابور.
        if (!_isClosed(e)) return 0; // غير كده نسيبه للمرة الجاية.
      } catch (_) {
        return 0; // نسيبه في الطابور للمرة الجاية.
      }
      final left = items.skip(batch.length).toList();
      try {
        final sp = await SharedPreferences.getInstance();
        await sp.setStringList(_queueKey, left.map((e) => jsonEncode(e)).toList());
      } catch (_) {}
      return batch.length;
    } finally {
      _flushing = false;
    }
  }

  // ============================ معلومات الجهاز ============================

  Future<void> _loadDeviceInfo() async {
    try {
      final info = await PackageInfo.fromPlatform();
      _appVersion = info.version.isEmpty ? info.buildNumber : '${info.version}+${info.buildNumber}';
    } catch (_) {}
    try {
      final d = await DeviceInfoPlugin().androidInfo;
      _deviceModel = '${d.manufacturer} ${d.model}'.trim();
      _osVersion = 'Android ${d.version.release} (SDK ${d.version.sdkInt})';
    } catch (_) {}
    await _refreshNetwork();
    await _refreshBattery();
  }

  Future<void> _refreshNetwork() async {
    try {
      final r = await Connectivity().checkConnectivity();
      _network = r.isEmpty ? 'unknown' : r.first.name;
    } catch (_) {
      if (_network.isEmpty) _network = 'unknown';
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
    _sessionLogId = null;
    _kind = null;
    _groupId = null;
    _requestId = null;
    _startedAt = null;
    _ended = false;
    _pendingEvents.clear();
    _events.clear();
    _heartbeats.clear();
  }
}
