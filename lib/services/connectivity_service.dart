import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

/// حالة الاتصال بالإنترنت على مستوى التطبيق.
/// offline.value == true تعني: لا واي فاي ولا بيانات — التطبيق يفتح على المحتوى المُنزَّل فقط.
class ConnectivityService {
  ConnectivityService._();
  static final ConnectivityService instance = ConnectivityService._();

  final ValueNotifier<bool> offline = ValueNotifier<bool>(false);
  StreamSubscription<List<ConnectivityResult>>? _sub;
  bool _inited = false;

  Future<void> init() async {
    if (_inited) return;
    _inited = true;
    try {
      final results = await Connectivity().checkConnectivity();
      offline.value = _isOffline(results);
    } catch (_) {
      // لو فشل الاستعلام نفترض وجود نت حتى لا نحبس المستخدم في وضع الأوفلاين.
      offline.value = false;
    }
    try {
      _sub = Connectivity().onConnectivityChanged.listen((results) {
        offline.value = _isOffline(results);
      });
    } catch (_) {}
  }

  static bool _isOffline(List<ConnectivityResult> results) {
    if (results.isEmpty) return true;
    return results.every((r) => r == ConnectivityResult.none);
  }

  Future<void> dispose() async {
    await _sub?.cancel();
  }
}
