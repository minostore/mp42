import '../widgets/smart_image.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../services/app_update_service.dart';
import '../services/update_downloader.dart';

/// ألوان المنصة (نفس ألوان الموقع: أزرق سماوي + برتقالي).
class _C {
  static const primary = Color(0xFF28B5F6);
  static const primaryDark = Color(0xFF0E8FCB);
  static const accent = Color(0xFFFF6E42);
  static const ink = Color(0xFF14191F);
  static const muted = Color(0xFF6B7A86);
  static const bg = Color(0xFFF9FAFB);
  static const soft = Color(0xFFEEF4F6);
}

/// شاشة التحديث بملء الصفحة: صورة + عنوان + وصف + تنزيل (بإيقاف واستكمال) وتثبيت.
/// - إجباري: لا يوجد زر تخطي ولا رجوع.
/// - اختياري: زر «تخطي الآن».
///
/// التنزيل نفسه يجري في خدمة أمامية داخل أندرويد (UpdateDownloadService):
/// يحفظ عدد البايتات على القرص، يستكمل بـ HTTP Range، يكمل بعد إغلاق التطبيق،
/// ويعرض شريط تقدم في الإشعارات.
class AppUpdateScreen extends StatefulWidget {
  final AppUpdateInfo update;
  final VoidCallback? onSkip;

  /// يُستبدل في الاختبارات بنسخة وهمية.
  final UpdateDownloaderBase? downloader;

  const AppUpdateScreen({super.key, required this.update, this.onSkip, this.downloader});

  @override
  State<AppUpdateScreen> createState() => _AppUpdateScreenState();
}

class _AppUpdateScreenState extends State<AppUpdateScreen> {
  late final UpdateDownloaderBase _dl = widget.downloader ?? UpdateDownloader.instance;

  UpdateDownloadState _state = const UpdateDownloadState();
  Timer? _poll;
  bool _starting = false;
  bool _autoInstallTried = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _restore();
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  /// يستعيد حالة تنزيل سابقة (متوقف/مكتمل/جارٍ) حتى لو التطبيق اتقفل وفتح تاني.
  Future<void> _restore() async {
    try {
      final s = await _dl.status();
      if (!mounted) return;
      if (s.status == UpdateDownloadStatus.idle) return;
      if (s.versionCode != 0 && s.versionCode != widget.update.versionCode) return;
      setState(() => _state = s);
      if (s.status == UpdateDownloadStatus.downloading) _startPolling();
      if (s.status == UpdateDownloadStatus.completed) _onCompleted();
    } catch (_) {
      // المنصة غير متاحة (اختبار/سطح مكتب): لا شيء نستعيده
    }
  }

  void _startPolling() {
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(milliseconds: 700), (_) async {
      try {
        final s = await _dl.status();
        if (!mounted) return;
        final wasActive = _state.status;
        setState(() => _state = s);
        if (s.status == UpdateDownloadStatus.completed) {
          _poll?.cancel();
          if (wasActive != UpdateDownloadStatus.completed) _onCompleted();
        } else if (s.status == UpdateDownloadStatus.failed) {
          _poll?.cancel();
        } else if (!s.isActive) {
          _poll?.cancel();
        }
      } catch (_) {
        _poll?.cancel();
      }
    });
  }

  /// اكتمل التنزيل: نفتح مثبّت أندرويد تلقائيًا مرة واحدة.
  void _onCompleted() {
    if (_autoInstallTried) return;
    _autoInstallTried = true;
    _install();
  }

  Future<void> _askNotificationPermission() async {
    // إشعار التقدم لا يظهر على أندرويد 13+ بدون إذن الإشعارات
    try {
      final st = await Permission.notification.status;
      if (!st.isGranted) await Permission.notification.request();
    } catch (_) {}
  }

  Future<void> _start() async {
    setState(() {
      _starting = true;
      _error = null;
    });
    await _askNotificationPermission();
    try {
      final u = widget.update;
      final url = u.directUrl.isNotEmpty ? u.directUrl : await AppUpdateService.instance.downloadUrl(u.id);
      final s = await _dl.start(
        url: url,
        versionCode: u.versionCode,
        versionName: u.versionName,
        total: u.apkSize,
      );
      if (!mounted) return;
      setState(() {
        _starting = false;
        _state = s;
      });
      _startPolling();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _starting = false;
        _error = 'تعذر بدء التنزيل. تأكد من الإنترنت ثم أعد المحاولة.';
      });
    }
  }

  Future<void> _pause() async {
    try {
      final s = await _dl.pause();
      if (!mounted) return;
      setState(() => _state = s);
      _startPolling(); // قد يستغرق ثانية ليقفل الاتصال ويحفظ العدد
    } catch (_) {}
  }

  Future<void> _resume() async {
    try {
      final s = await _dl.resume();
      if (!mounted) return;
      setState(() => _state = s);
      _startPolling();
    } catch (_) {}
  }

  Future<void> _cancel() async {
    try {
      final s = await _dl.cancel();
      _poll?.cancel();
      if (!mounted) return;
      setState(() => _state = s);
    } catch (_) {}
  }

  Future<void> _install() async {
    final path = _state.path;
    if (path == null || path.isEmpty) {
      setState(() => _error = 'ملف التحديث غير موجود. اضغط «تحديث الآن» لتنزيله من جديد.');
      return;
    }
    try {
      final r = await _dl.install(path);
      if (!mounted) return;
      if (r == 'needPermission') {
        setState(() => _error =
            'اسمح لفهمت بتثبيت التطبيقات من الشاشة اللي اتفتحت، ثم ارجع واضغط «تثبيت التحديث».');
      } else if (r == 'missing') {
        setState(() => _error = 'ملف التحديث غير موجود. اضغط «تحديث الآن» لتنزيله من جديد.');
      } else {
        setState(() => _error = null);
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'تعذر بدء التثبيت. أعد المحاولة.');
    }
  }

  String _mb(num bytes) => (bytes / (1024 * 1024)).toStringAsFixed(1);

  String _size(int b) {
    if (b <= 0) return '';
    final mb = b / (1024 * 1024);
    return '${mb.toStringAsFixed(mb >= 100 ? 0 : 1)} ميجا';
  }

  String _statusText(AppUpdateInfo u) {
    final s = _state;
    final total = s.total > 0 ? s.total : u.apkSize;
    switch (s.status) {
      case UpdateDownloadStatus.downloading:
        if (total > 0) {
          return 'جارٍ التنزيل ${s.percent}% • ${_mb(s.bytes)} من ${_mb(total)} ميجا';
        }
        return 'جارٍ التنزيل • ${_mb(s.bytes)} ميجا';
      case UpdateDownloadStatus.paused:
        return 'متوقف مؤقتًا عند ${_mb(s.bytes)} ميجا • هيستكمل من نفس النقطة';
      case UpdateDownloadStatus.completed:
        return 'تم تنزيل ${_mb(s.bytes)} ميجا • أكمل التثبيت من نافذة أندرويد';
      case UpdateDownloadStatus.failed:
        return 'التنزيل اتوقف. اضغط «استكمال» لمحاولة الإكمال من نفس النقطة.';
      default:
        return '';
    }
  }

  @override
  Widget build(BuildContext context) {
    final u = widget.update;
    final mandatory = u.mandatory;
    final hasImage = u.imageUrl.isNotEmpty;
    final s = _state;
    final busy = _starting || s.status == UpdateDownloadStatus.downloading;
    final showBar = s.isActive || s.status == UpdateDownloadStatus.completed || _starting;

    return PopScope(
      canPop: !mandatory,
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          backgroundColor: _C.ink,
          body: SizedBox.expand(
            child: Stack(fit: StackFit.expand, children: [
              // الخلفية: صورة التحديث تملأ الصفحة كاملة (أو تدرّج بألوان المنصة لو لا توجد صورة)
              if (hasImage)
                SmartImage(u.imageUrl, fit: BoxFit.cover, placeholder: const ColoredBox(color: _C.ink), error: const _GradientBg())
              else
                const _GradientBg(),
              // تدرّج داكن أسفل الصفحة ليظهر النص بوضوح فوق أي صورة
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x66000000), Color(0x00000000), Color(0xCC000000), Color(0xF2000000)],
                    stops: [0, .3, .62, 1],
                  ),
                ),
              ),
              SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    // الأعلى: زر «تخطي» للاختياري فقط
                    SizedBox(
                      height: 48,
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: mandatory
                            ? Container(
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                                decoration: BoxDecoration(color: _C.accent, borderRadius: BorderRadius.circular(99)),
                                child: const Text('تحديث إجباري',
                                    style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 12.5)),
                              )
                            : TextButton(
                                onPressed: busy ? null : widget.onSkip,
                                style: TextButton.styleFrom(
                                  foregroundColor: Colors.white,
                                  backgroundColor: Colors.black38,
                                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(99)),
                                ),
                                child: const Text('تخطي', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
                              ),
                      ),
                    ),
                    const Spacer(),
                    const Text('يتوفر الآن تحديث جديد من التطبيق', style: TextStyle(color: Colors.white70, fontWeight: FontWeight.w800, fontSize: 13.5)),
                    const SizedBox(height: 6),
                    Text(u.title,
                        style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w900, color: Colors.white, height: 1.3)),
                    const SizedBox(height: 6),
                    Text('الإصدار ${u.versionName}${_size(u.apkSize).isEmpty ? '' : ' • ${_size(u.apkSize)}'}',
                        style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.w700)),
                    if (mandatory) ...[
                      const SizedBox(height: 12),
                      const Text('يجب تحديث التطبيق للمتابعة.',
                          style: TextStyle(color: Color(0xFFFFB199), fontWeight: FontWeight.w800)),
                    ],
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Text(_error!, style: const TextStyle(color: Color(0xFFFF8A8A), fontWeight: FontWeight.w700)),
                    ],
                    const SizedBox(height: 18),
                    if (showBar) ...[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(99),
                        child: LinearProgressIndicator(
                          value: s.status == UpdateDownloadStatus.completed
                              ? 1.0
                              : (s.total > 0 ? s.fraction : null),
                          minHeight: 10,
                          backgroundColor: Colors.white24,
                          valueColor: const AlwaysStoppedAnimation(_C.primary),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(_statusText(u), style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.w700)),
                      if (s.status == UpdateDownloadStatus.downloading || s.status == UpdateDownloadStatus.paused) ...[
                        const SizedBox(height: 4),
                        const Text('التنزيل بيكمل في الخلفية ولو قفلت التطبيق، والتقدم بيبان في الإشعارات.',
                            style: TextStyle(color: Colors.white54, fontWeight: FontWeight.w600, fontSize: 12)),
                      ],
                      const SizedBox(height: 12),
                    ],
                    ..._buttons(u),
                  ]),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  /// الأزرار حسب الحالة: تنزيل / إيقاف مؤقت / استكمال / تثبيت.
  List<Widget> _buttons(AppUpdateInfo u) {
    final s = _state;
    final primary = _primaryButton(u);
    if (s.status == UpdateDownloadStatus.downloading || s.status == UpdateDownloadStatus.paused) {
      return [
        primary,
        const SizedBox(height: 8),
        SizedBox(
          height: 44,
          child: TextButton.icon(
            onPressed: _cancel,
            icon: const Icon(Icons.close_rounded, size: 18),
            label: const Text('إلغاء التنزيل', style: TextStyle(fontWeight: FontWeight.w800)),
            style: TextButton.styleFrom(foregroundColor: Colors.white70),
          ),
        ),
      ];
    }
    return [primary];
  }

  Widget _primaryButton(AppUpdateInfo u) {
    final s = _state;
    late final IconData icon;
    late final String label;
    VoidCallback? onTap;

    if (_starting) {
      icon = Icons.downloading_rounded;
      label = 'جارٍ بدء التنزيل...';
    } else if (s.status == UpdateDownloadStatus.downloading) {
      icon = Icons.pause_circle_filled_rounded;
      label = 'إيقاف مؤقت';
      onTap = _pause;
    } else if (s.status == UpdateDownloadStatus.paused) {
      icon = Icons.play_circle_fill_rounded;
      label = 'استكمال التنزيل';
      onTap = _resume;
    } else if (s.status == UpdateDownloadStatus.completed) {
      icon = Icons.system_update_rounded;
      label = 'تثبيت التحديث';
      onTap = _install;
    } else if (s.status == UpdateDownloadStatus.failed) {
      icon = Icons.refresh_rounded;
      label = 'استكمال التنزيل';
      onTap = _resume;
    } else {
      icon = Icons.system_update_rounded;
      label = 'تحديث الآن';
      onTap = _start;
    }

    return SizedBox(
      height: 56,
      child: ElevatedButton.icon(
        onPressed: onTap,
        icon: Icon(icon),
        label: Text(label, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 17)),
        style: ElevatedButton.styleFrom(
          backgroundColor: _C.primary,
          foregroundColor: Colors.white,
          disabledBackgroundColor: _C.primary.withOpacity(.5),
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        ),
      ),
    );
  }
}

/// خلفية بألوان المنصة عند عدم وجود صورة (لا حاجة لأي صورة داخل المشروع).
class _GradientBg extends StatelessWidget {
  const _GradientBg();
  @override
  Widget build(BuildContext context) => const DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [_C.primary, _C.primaryDark],
            begin: Alignment.topRight,
            end: Alignment.bottomLeft,
          ),
        ),
      );
}
