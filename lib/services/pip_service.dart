import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// نافذة مصغرة عائمة (Picture-in-Picture) أصلية في أندرويد: لا تحتاج صلاحية «الظهور فوق التطبيقات».
/// تُفعَّل فقط أثناء الجلسة/الفيديو؛ عند الضغط على Home أو التبديل لتطبيق آخر يتحول التطبيق إلى نافذة صغيرة.
class PipService {
  PipService._();
  static const MethodChannel _ch = MethodChannel('fahmt/pip');
  static final ValueNotifier<bool> inPip = ValueNotifier<bool>(false);
  static bool _inited = false;
  static int _holders = 0;

  static void init() {
    if (_inited) return;
    _inited = true;
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'pipChanged') inPip.value = call.arguments == true;
      return null;
    });
  }

  /// يسمح بالدخول التلقائي للنافذة المصغرة عند مغادرة التطبيق. استدعِ allow(false) عند إغلاق الشاشة.
  static Future<void> allow(bool on) async {
    init();
    _holders += on ? 1 : -1;
    if (_holders < 0) _holders = 0;
    try {
      await _ch.invokeMethod('allow', {'on': _holders > 0});
    } catch (_) {}
  }

  /// يحوّل التطبيق إلى نافذة مصغرة الآن (يرجع false لو غير مدعوم).
  static Future<bool> enter() async {
    init();
    try {
      return (await _ch.invokeMethod('enter')) == true;
    } catch (_) {
      return false;
    }
  }
}
