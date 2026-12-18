import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;

/// حالة الاتصال بالإنترنت على مستوى التطبيق.
/// offline.value == true تعني: لا إنترنت فعليًا (لا شبكة، أو شبكة بدون وصول للإنترنت)
/// — التطبيق يتحول تلقائيًا للمحتوى المُنزَّل.
///
/// الانقطاع ما يتعلنش غير بعد فحصين فاشلين متتاليين (شبكة + طلب فعلي للسيرفر)،
/// عشان فشل لحظي عند فتح التطبيق ما يعرضش صفحة «لا يوجد اتصال» والمستخدم متصل.
class ConnectivityService {
  ConnectivityService._();
  static final ConnectivityService instance = ConnectivityService._();

  final ValueNotifier<bool> offline = ValueNotifier<bool>(false);
  StreamSubscription<List<ConnectivityResult>>? _sub;
  Timer? _debounce;
  Timer? _poll;
  bool _inited = false;
  bool _checking = false;
  int _failures = 0;
  int _tick = 0;
  _LifecycleWatcher? _lifecycle;

  /// ملف صغير موجود على المنصة، بيستخدم كفحص وصول حقيقي للسيرفر.
  static const String _probeUrl = 'https://www.fahemt.online/manifest.json';

  Future<void> init() async {
    if (_inited) return;
    _inited = true;
    try {
      _lifecycle = _LifecycleWatcher(this);
      WidgetsBinding.instance.addObserver(_lifecycle!);
    } catch (_) {}
    // فحص أولي بمحاولتين: فشل واحد عند الإقلاع لا يعني انقطاعًا.
    await _checkOnce();
    if (_failures > 0) {
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      await _checkOnce();
    }
    try {
      _sub = Connectivity().onConnectivityChanged.listen((results) {
        if (_isOffline(results)) {
          _registerFailure();
        } else {
          recheck();
        }
      });
    } catch (_) {}
    _poll = Timer.periodic(const Duration(seconds: 5), (_) {
      if (offline.value) {
        // وقت الانقطاع: فحص كل 5 ثوانٍ عشان نرجع فورًا لما النت يرجع.
        recheck();
        return;
      }
      _tick = (_tick + 1) % 6;
      if (_tick == 0) recheck(); // وقت الاتصال: فحص خفيف كل 30 ثانية.
    });
  }

  /// فحص فعلي للوصول للإنترنت (يستخدمه زر إعادة المحاولة). يرجع true لو متصل.
  Future<bool> recheck() => _checkOnce();

  Future<bool> _checkOnce() async {
    if (_checking) return !offline.value;
    _checking = true;
    try {
      var networkUp = true;
      try {
        final results = await Connectivity().checkConnectivity();
        networkUp = !_isOffline(results);
      } catch (_) {
        // لو الاستعلام نفسه فشل، ما نستنتجش انقطاعًا من هذه الخطوة.
      }
      if (!networkUp) {
        _registerFailure();
        return false;
      }
      final ok = await _reachable();
      if (ok) {
        _failures = 0;
        _set(false);
      } else {
        _registerFailure();
      }
      return ok;
    } finally {
      _checking = false;
    }
  }

  void _registerFailure() {
    _failures++;
    if (_failures >= 2) _set(true);
  }

  /// فحص وصول حقيقي: طلب HTTP للسيرفر. أي رد HTTP (حتى 404) معناه الشبكة شغالة.
  Future<bool> _reachable() async {
    try {
      final res = await http
          .get(Uri.parse(_probeUrl), headers: const {'Cache-Control': 'no-cache'})
          .timeout(const Duration(seconds: 5));
      if (res.statusCode > 0) return true;
    } catch (_) {}
    // لو الطلب فشل، نجرب DNS كخط ثاني قبل ما نعلن الانقطاع.
    try {
      final r = await InternetAddress.lookup('www.fahemt.online').timeout(const Duration(seconds: 4));
      return r.isNotEmpty && r.first.rawAddress.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  // الانقطاع يُعلن بعد ثانيتين ثابتتين (حتى لا يطرد المستخدم انقطاع لحظي)؛ العودة فورية.
  void _set(bool value) {
    _debounce?.cancel();
    if (!value) {
      _failures = 0;
      offline.value = false;
      return;
    }
    if (offline.value) return;
    _debounce = Timer(const Duration(seconds: 2), () => offline.value = true);
  }

  static bool _isOffline(List<ConnectivityResult> results) {
    if (results.isEmpty) return true;
    return results.every((r) => r == ConnectivityResult.none);
  }

  Future<void> dispose() async {
    await _sub?.cancel();
    _debounce?.cancel();
    _poll?.cancel();
    if (_lifecycle != null) {
      try {
        WidgetsBinding.instance.removeObserver(_lifecycle!);
      } catch (_) {}
    }
  }
}

/// يعيد الفحص لما المستخدم يرجع للتطبيق من الخلفية (غالبًا النت اتغير وقتها).
class _LifecycleWatcher with WidgetsBindingObserver {
  _LifecycleWatcher(this._service);
  final ConnectivityService _service;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _service.recheck();
  }
}
