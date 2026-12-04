import 'package:flutter/foundation.dart';
import 'package:video_player/video_player.dart';

/// جلسة تشغيل مصغّرة على مستوى التطبيق.
///
/// عند مغادرة شاشة الدرس وهو يعمل، تنتقل ملكية الـ controller هنا بدل إتلافه،
/// فيستمر الصوت ويظهر «المشغل المصغّر» فوق كل الشاشات. الضغط على شريط المشغل
/// يعيد فتح شاشة الدرس التي تتبنّى الـ controller نفسه بدون إعادة تحميل.
class PlayerService extends ChangeNotifier {
  PlayerService._();
  static final PlayerService instance = PlayerService._();

  VideoPlayerController? controller;
  String courseId = '';
  String lessonId = '';
  String title = '';
  bool active = false;

  /// شاشة الدرس تستدعيها عند التصغير. ملكية الـ controller تنتقل للخدمة.
  void minimize({
    required VideoPlayerController controller,
    required String courseId,
    required String lessonId,
    required String title,
  }) {
    close();
    this.controller = controller;
    this.courseId = courseId;
    this.lessonId = lessonId;
    this.title = title;
    active = true;
    notifyListeners();
  }

  /// شاشة الدرس تستدعيها عند إعادة الفتح لتسترد الـ controller نفسه.
  VideoPlayerController? adopt(String courseId, String lessonId) {
    if (!active || this.courseId != courseId || this.lessonId != lessonId) return null;
    final c = controller;
    controller = null;
    active = false;
    title = '';
    this.courseId = '';
    this.lessonId = '';
    notifyListeners();
    return c;
  }

  void togglePlay() {
    final c = controller;
    if (c == null) return;
    c.value.isPlaying ? c.pause() : c.play();
    notifyListeners();
  }

  Future<void> seekBy(int seconds) async {
    final c = controller;
    if (c == null || !c.value.isInitialized) return;
    final target = c.value.position + Duration(seconds: seconds);
    final max = c.value.duration;
    await c.seekTo(target < Duration.zero ? Duration.zero : (target > max ? max : target));
    notifyListeners();
  }

  /// إيقاف نهائي وإتلاف الـ controller (زر الإغلاق ×).
  void close() {
    final c = controller;
    controller = null;
    active = false;
    courseId = '';
    lessonId = '';
    title = '';
    notifyListeners();
    c?.dispose();
  }
}
