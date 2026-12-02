import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

/// حالة الاتصال بالإنترنت على مستوى التطبيق.
/// offline.value == true تعني: لا إنترنت فعليًا (لا شبكة، أو شبكة بدون وصول للإنترنت)
/// — التطبيق يتحول تلقائيًا للمحتوى المُنزَّل.
class ConnectivityService {
  ConnectivityService._();
  static final ConnectivityService instance = ConnectivityService._();

  final ValueNotifier<bool> offline = ValueNotifier<bool>(false);
  StreamSubscription<List<ConnectivityResult>>? _sub;
  Timer? _debounce;
  Timer? _poll;
  bool _inited = false;

  Future<void> init() async {
    if (_inited) return;
    _inited = true;
    try {
      final results = await Connectivity().checkConnectivity();
      offline.value = _isOffline(results) || !await _reachable();
    } catch (_) {
      // لو فشل الاستعلام نفترض وجود نت حتى لا نحبس المستخدم في وضع الأوفلاين.
      offline.value = false;
    }
    try {
      _sub = Connectivity().onConnectivityChanged.listen((results) {
        if (_isOffline(results)) {
          _set(true);
        } else {
          recheck();
        }
      });
    } catch (_) {}
    // فحص دوري خفيف: شبكة واي فاي بدون إنترنت لا تُرسل حدث انقطاع.
    _poll = Timer.periodic(const Duration(seconds: 20), (_) => recheck());
  }

  /// فحص فعلي للوصول للإنترنت (يستخدمه زر إعادة المحاولة). يرجع true لو متصل.
  Future<bool> recheck() async {
    try {
      final results = await Connectivity().checkConnectivity();
      if (_isOffline(results)) {
        _set(true);
        return false;
      }
    } catch (_) {}
    final ok = await _reachable();
    _set(!ok);
    return ok;
  }

  Future<bool> _reachable() async {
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
  }
}
