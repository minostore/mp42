import '../widgets/post_session_prompt.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/pip_service.dart';
import '../services/player_service.dart';
import '../services/certificate_service.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:go_router/go_router.dart';
import 'package:video_player/video_player.dart';
import '../services/firestore_service.dart';
import '../services/api_functions.dart' show FirebaseFunctionsException;
import '../services/course_extras_service.dart';
import '../services/course_gate.dart';
import '../services/course_lessons_service.dart';
import 'group_pdf_screen.dart';
import '../services/download_service.dart';
import '../services/r2_worker_service.dart';
import '../models/lesson.dart';
import '../theme/app_theme.dart';
import '../services/learning_service.dart';
import '../widgets/lesson_locked_view.dart';
import '../widgets/moving_watermark.dart';

class LessonPlayerScreen extends StatefulWidget {
  final String courseId;
  final String lessonId;

  const LessonPlayerScreen({super.key, required this.courseId, required this.lessonId});

  @override
  State<LessonPlayerScreen> createState() => _LessonPlayerScreenState();
}

class _LessonPlayerScreenState extends State<LessonPlayerScreen> {
  /// ملفات PDF المرتبطة بهذا الدرس (ملزمة الدرس)
  List<CourseFileItem> _lessonFiles = const [];

  /// بوابة الاختبارات النصفية: lessonId → الاختبار اللي بيمنع فتح الدرس، و[_blocker] للدرس الحالي.
  Map<String, LessonLock> _blockedAll = const {};
  LessonLock? _blocker;

  /// دروس الكورس من السيرفر (getCourseLessons): من غير روابط فيديو، وبحالة القفل.
  List<CourseLessonItem>? _serverLessons;
  final _firestore = FirestoreService();
  VideoPlayerController? _controller;
  Timer? _progressTimer;
  Timer? _urlRefreshTimer;
  bool _loading = true;
  bool _fullscreen = false;
  String? _error;
  double _speed = 1.0;
  double _volume = 1.0;
  final _learning = LearningService();
  static const int _previewLimitSeconds = 120;
  bool _previewEnded = false;
  bool _showControls = true;
  Timer? _hideTimer;

  String get _uid => FirebaseAuth.instance.currentUser?.uid ?? '';

  bool _endShown = false;

  // بند 7: تنزيل الدرس للمشاهدة أوفلاين — بند 10: كابشن الدرس (WebVTT من السيرفر)
  String? _videoUrl;
  bool _isPreview = false;
  bool _captionsEnabled = false;
  String _lessonTitle = '';
  bool _handedOff = false; // true عندما انتقل الـ controller للمشغل المصغّر
  bool _popping = false; // يسمح للخروج بعد اكتمال التصغير
  bool _ccOn = false;
  bool _captionsLoading = false;
  List<_VttCue> _cues = const [];
  String _currentCue = '';
  bool _downloading = false;
  double _dlProgress = 0;

  /// عند انتهاء الدرس: رسالة «استفهم الآن» + «الدرس التالي».
  void _maybeShowEnd(VideoPlayerController c) {
    if (_endShown || !mounted) return;
    final v = c.value;
    if (v.duration.inMilliseconds <= 0) return;
    final atEnd = v.isCompleted || (!v.isPlaying && v.position.inMilliseconds >= v.duration.inMilliseconds - 500);
    if (!atEnd) return;
    _endShown = true;
    _saveProgress(completed: true).catchError((_) {}); // الدرس اكتمل → يزيد شريط تقدم الكورس
    // تسجيل الإتمام على السيرفر: عند اكتمال الكورس كله تُصدَر الشهادة تلقائيًا
    CertificateService.instance.reportLessonProgress(courseId: widget.courseId, lessonId: widget.lessonId).then((r) {
      if (r == null || !mounted) return;
      final cert = (r['certificateId'] ?? '').toString();
      if (cert.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          duration: const Duration(seconds: 8),
          content: const Text('مبروك! تم إصدار شهادتك لإتمام الكورس'),
          action: SnackBarAction(label: 'شهاداتي', onPressed: () => context.push('/certificates')),
        ));
      } else if (r['finalExamRequired'] == true) {
        // اكتملت الدروس وبقي الاختبار النهائي لإصدار الشهادة
        final qid = (r['finalQuizId'] ?? '').toString();
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          duration: const Duration(seconds: 10),
          content: Text('أكملت كل الدروس! تبقّى الاختبار النهائي (النجاح من ${(r['finalExamPassPercent'] ?? '').toString()}) لإصدار الشهادة.'),
          action: qid.isEmpty ? null : SnackBarAction(label: 'ابدأ الاختبار', onPressed: () => context.push('/course/${widget.courseId}/quiz/$qid')),
        ));
      }
    }).catchError((e) {
      // رفض السيرفر (مثل اختبار نصفي غير مُجتاز): نعرض رسالته كما هي
      if (mounted && e is FirebaseFunctionsException) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          duration: const Duration(seconds: 10),
          content: Text(e.message ?? 'تعذر تسجيل إتمام الدرس'),
          action: SnackBarAction(label: 'ابدأ الاختبار', onPressed: _openBlockingQuiz),
        ));
      }
    });
    _showEndPrompt();
  }

  Future<void> _showEndPrompt() async {
    Lesson? next;
    try {
      final lessons = (await _firestore.getLessons(widget.courseId)).toList()..sort((a, b) => a.order.compareTo(b.order));
      final i = lessons.indexWhere((l) => l.id == widget.lessonId);
      if (i >= 0 && i + 1 < lessons.length) next = lessons[i + 1];
    } catch (_) {}
    if (!mounted) return;

    // لو في اختبار نصفي بين الدرس ده واللي بعده: الزر بيبقى «حل الاختبار» والدرس بعده يفتح بعد النجاح.
    LessonLock? gate;
    if (next != null) {
      try {
        final blocked = await CourseGate.locks(widget.courseId);
        gate = blocked[next.id];
      } catch (_) {}
    }
    if (!mounted) return;

    final r = await showAskNowPrompt(
      context,
      secondLabel: gate != null ? 'حل الاختبار' : 'الدرس التالي',
      secondEnabled: next != null,
      withNotNow: true,
    );
    if (!mounted) return;
    if (r == 'ask') {
      context.push('/requests/new');
    } else if (r == 'second' && next != null) {
      if (gate != null) {
        final passed = await _openQuizAndWait(gate.quizId);
        if (!mounted) return;
        CourseGate.clear(widget.courseId);
        if (!passed) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('لازم تنجح في الاختبار عشان الدرس اللي بعده يفتح')));
          return;
        }
      }
      if (!mounted) return;
      context.pushReplacement('/course/${widget.courseId}/lesson/${next.id}');
    }
  }

  /// يفتح الاختبار وينتظر النتيجة (شاشة الاختبار بترجع {passed})، ويسأل السيرفر لو رجع بدون نتيجة.
  Future<bool> _openQuizAndWait(String quizId) async {
    final res = await context.push<Object?>('/course/${widget.courseId}/quiz/$quizId');
    if (res is Map && res.containsKey('passed')) return res['passed'] == true;
    try {
      final r = await CourseExtrasService.instance.getCourseQuizzes(widget.courseId);
      for (final q in r.items) {
        if (q.id == quizId) return q.state.passed;
      }
    } catch (_) {}
    return false;
  }

  /// من شاشة القفل أو من قائمة الدروس: نحل الاختبار، وبعد النجاح نفتح الدرس فورًا.
  Future<void> _openQuizAndContinue(LessonLock quiz, {required String lessonId}) async {
    final passed = await _openQuizAndWait(quiz.quizId);
    if (!mounted) return;
    CourseGate.clear(widget.courseId);
    if (!passed) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('لسه محتاج تنجح في الاختبار عشان الدرس يفتح')));
      return;
    }
    if (lessonId == widget.lessonId) {
      setState(() => _blocker = null);
      _load();
    } else {
      context.pushReplacement('/course/${widget.courseId}/lesson/$lessonId');
    }
  }

  /// فتح درس من «حلقات الكورس»: بيحترم قفل الاختبار.
  Future<void> _openLesson(String lessonId) async {
    final gate = _blockedAll[lessonId];
    if (gate != null) {
      final go = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('الدرس مقفول'),
          content: Text('لازم تحل اختبار «${gate.title}» وتنجح فيه الأول عشان الدرس ده يفتح.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حل الاختبار')),
          ],
        ),
      );
      if (go == true && mounted) await _openQuizAndContinue(gate, lessonId: lessonId);
      return;
    }
    context.pushReplacement('/course/${widget.courseId}/lesson/$lessonId');
  }

  @override
  void initState() {
    super.initState();
    _loadLessonFiles();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    PipService.allow(true);
    try { const MethodChannel('masar_app/audio_protection').invokeMethod('blockAudioCapture'); } catch (_) {}
    _load();
  }

  // مستمعون مُسمّون حتى يمكن فصلهم عند تسليم الـ controller للمشغل المصغّر
  void _cueListener() {
    final c = _controller;
    if (c != null) _updateCue(c);
  }

  void _endListener() {
    final c = _controller;
    if (c != null) _maybeShowEnd(c);
  }

  void _attachListeners(VideoPlayerController c) {
    if (_isPreview) c.addListener(_enforcePreviewLimit);
    c.addListener(_cueListener);
    c.addListener(_endListener);
  }

  void _detachListeners(VideoPlayerController c) {
    c.removeListener(_enforcePreviewLimit);
    c.removeListener(_cueListener);
    c.removeListener(_endListener);
  }

  /// رجوع = تصغير للمشغل المصغّر (لو يوجد فيديو جاهز)، وإلا خروج عادي.
  void _minimizeAndPop() {
    _minimize();
    if (!mounted || _popping) return;
    // نفعّل canPop أولًا وننتظر إعادة البناء حتى لا يُمنع الخروج اليدوي
    setState(() => _popping = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.pop();
    });
  }

  /// تصغير الدرس: يستمر الصوت ويظهر المشغل المصغّر فوق التطبيق.
  void _minimize() {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    _progressTimer?.cancel();
    _urlRefreshTimer?.cancel();
    _detachListeners(c);
    PlayerService.instance.minimize(
      controller: c,
      courseId: widget.courseId,
      lessonId: widget.lessonId,
      title: _lessonTitle,
    );
    _handedOff = true;
    _controller = null;
  }

  Future<void> _load() async {
    _progressTimer?.cancel();
    _urlRefreshTimer?.cancel();
    final old = _controller;
    _controller = null;
    await old?.dispose();

    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }

    // بوابة الاختبار النصفي: الدرس مقفول لحد النجاح في الاختبار اللي قبله (مفيش تشغيل ولا تحميل).
    _blocker = null;
    try {
      _blockedAll = await CourseGate.locks(widget.courseId);
    } catch (_) {
      _blockedAll = const {};
    }
    try {
      _serverLessons = await CourseLessonsService.instance.fetch(widget.courseId);
    } catch (_) {
      _serverLessons = null;
    }
    final gate = _blockedAll[widget.lessonId];
    if (gate != null) {
      if (!mounted) return;
      setState(() {
        _blocker = gate;
        _loading = false;
      });
      return;
    }

    // عودة من المشغل المصغّر لنفس الدرس: نسترد الـ controller الجاهز بدون تحميل.
    final adopted = PlayerService.instance.adopt(widget.courseId, widget.lessonId);
    if (adopted != null && adopted.value.isInitialized) {
      try {
        final lessons = await _firestore.getLessons(widget.courseId);
        for (final l in lessons) {
          if (l.id == widget.lessonId) {
            _isPreview = l.isPreview;
            _captionsEnabled = l.captionsEnabled;
            _lessonTitle = l.title;
          }
        }
      } catch (_) {}
      _controller = adopted;
      _attachListeners(adopted);
      await adopted.play();
      if (mounted) setState(() => _loading = false);
      _progressTimer = Timer.periodic(const Duration(seconds: 10), (_) { _saveProgress().catchError((_) {}); });
      return;
    }
    // فتح درس آخر أثناء وجود مشغل مصغّر لدرس مختلف: نستبدله (سلوك المشغلات المعتاد).
    if (PlayerService.instance.active) PlayerService.instance.close();

    try {
      String videoUrl;
      DateTime? expiresAt;
      try {
        // التشغيل من getLessonPlayback: بيرفض بـ failed-precondition لو في اختبار غير مُجتاز قبل الدرس.
        final signed = await CourseLessonsService.instance.playback(
          courseId: widget.courseId,
          lessonId: widget.lessonId,
        );
        videoUrl = signed.url;
        expiresAt = signed.expiresAt;
      } on FirebaseFunctionsException catch (e) {
        if (e.code == 'failed-precondition') {
          final lock = _blockedAll[widget.lessonId] ??
              LessonLock(quizId: '', title: 'اختبار الكورس', passPercent: 0, remainingAttempts: null);
          if (mounted) {
            setState(() {
              _blocker = lock;
              _loading = false;
              _error = null;
            });
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message ?? 'لازم تحل الاختبار الأول عشان الدرس يفتح')));
          }
          return;
        }
        final fallback = await _r2FallbackUrl();
        if (fallback == null) rethrow;
        videoUrl = fallback;
      } catch (e) {
        // الخادم رفض أو غير متاح: نقرأ من Cloudflare R2 مباشرة، فقط إذا كان الحساب مشتريًا
        // للكورس (من Firestore) أو الدرس معاينة مجانية.
        final fallback = await _r2FallbackUrl();
        if (fallback == null) rethrow;
        videoUrl = fallback;
      }
      _videoUrl = videoUrl;
      try {
        final lessons = await _firestore.getLessons(widget.courseId);
        for (final l in lessons) {
          if (l.id == widget.lessonId) {
            _isPreview = l.isPreview;
            _captionsEnabled = l.captionsEnabled;
            _lessonTitle = l.title;
          }
        }
      } catch (_) {}
      // قراءة التقدّم اختيارية: فشلها لا يجب أن يمنع التشغيل ولا يظهر كأن الكورس غير مشترى.
      int savedSeconds = 0;
      try {
        savedSeconds = await _firestore.getLessonProgressSeconds(_uid, widget.courseId, widget.lessonId);
      } catch (_) {}
      final controller = VideoPlayerController.networkUrl(Uri.parse(videoUrl));
      await controller.initialize();

      if (savedSeconds > 0 && savedSeconds < controller.value.duration.inSeconds) {
        await controller.seekTo(Duration(seconds: savedSeconds));
      }

      await controller.setPlaybackSpeed(_speed);
      // رسالة «استفهم الآن» + «الدرس التالي» بعد انتهاء أي درس (المعاينة أيضًا)
      _controller = controller;
      _attachListeners(controller);
      await controller.play();

      if (!mounted) {
        await controller.dispose();
        return;
      }

      setState(() {
        _controller = controller;
        _loading = false;
      });

      if (expiresAt != null) {
        final refreshIn = expiresAt.difference(DateTime.now()) - const Duration(seconds: 30);
        _urlRefreshTimer = Timer(
          refreshIn.isNegative ? const Duration(seconds: 5) : refreshIn,
          _load,
        );
      }
      _progressTimer = Timer.periodic(const Duration(seconds: 10), (_) { _saveProgress().catchError((_) {}); });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = (e is FirebaseFunctionsException && e.code == 'permission-denied')
              ? 'هذا الكورس غير مشترى على هذا الحساب.'
              : 'تعذر تحميل الفيديو. حاول مرة أخرى.\n(${e.toString().split('\n').first})';
          _loading = false;
        });
      }
    }
  }

  Future<String?> _r2FallbackUrl() async {
    final lessons = await _firestore.getLessons(widget.courseId);
    Lesson? lesson;
    for (final l in lessons) {
      if (l.id == widget.lessonId) lesson = l;
    }
    if (lesson == null || lesson.r2Key.isEmpty) return null;
    final allowed = lesson.isPreview || await _firestore.hasPurchased(_uid, widget.courseId);
    return allowed ? R2WorkerService.keyToUrl(lesson.r2Key) : null;
  }

  // ===== الكابشن (بند 10) =====
  Future<void> _toggleCaptions() async {
    if (_ccOn) {
      setState(() => _ccOn = false);
      return;
    }
    if (_cues.isNotEmpty) {
      setState(() => _ccOn = true);
      return;
    }
    if (_captionsLoading) return;
    setState(() => _captionsLoading = true);
    try {
      final c = await CourseExtrasService.instance.getLessonCaptions(courseId: widget.courseId, lessonId: widget.lessonId);
      if (c != null) _cues = _parseVtt(c.vtt);
      if (mounted) {
        setState(() => _ccOn = _cues.isNotEmpty);
        if (_cues.isEmpty) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('لا توجد ترجمة متاحة لهذا الدرس بعد')));
        }
      }
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تعذر تحميل الترجمة')));
    } finally {
      if (mounted) setState(() => _captionsLoading = false);
    }
  }

  void _updateCue(VideoPlayerController c) {
    if (!_ccOn || _cues.isEmpty || !mounted) return;
    final p = c.value.position;
    var t = '';
    for (final cue in _cues) {
      if (p >= cue.start && p < cue.end) {
        t = cue.text;
        break;
      }
    }
    if (t != _currentCue) setState(() => _currentCue = t);
  }

  static List<_VttCue> _parseVtt(String vtt) {
    final cues = <_VttCue>[];
    Duration? ts(String s) {
      final m = RegExp(r'(\d{1,2}):(\d{2})(?::(\d{2}))?[.,](\d{3})').firstMatch(s.trim());
      if (m == null) return null;
      final hasH = m.group(3) != null;
      return Duration(
        hours: hasH ? int.parse(m.group(1)!) : 0,
        minutes: int.parse(hasH ? m.group(2)! : m.group(1)!),
        seconds: int.parse(hasH ? m.group(3)! : m.group(2)!),
        milliseconds: int.parse(m.group(4)!),
      );
    }

    final lines = vtt.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (!line.contains('-->')) continue;
      final parts = line.split('-->');
      final start = ts(parts[0]);
      final end = ts(parts[1]);
      if (start == null || end == null) continue;
      final buf = <String>[];
      i++;
      while (i < lines.length && lines[i].trim().isNotEmpty) {
        buf.add(lines[i].trim());
        i++;
      }
      if (buf.isNotEmpty) cues.add(_VttCue(start, end, buf.join('\n')));
    }
    return cues;
  }

  // ===== تنزيل الدرس للمشاهدة أوفلاين (بند 7) =====
  Future<void> _downloadLesson() async {
    final url = _videoUrl;
    if (_downloading || url == null) return;
    var title = widget.lessonId;
    try {
      final lessons = await _firestore.getLessons(widget.courseId);
      for (final l in lessons) {
        if (l.id == widget.lessonId) title = l.title;
      }
    } catch (_) {}
    setState(() {
      _downloading = true;
      _dlProgress = 0;
    });
    try {
      await DownloadService.instance.download(
        uid: _uid,
        key: DownloadService.keyForCourse(widget.courseId, widget.lessonId),
        kind: 'course',
        refId: widget.courseId,
        title: title,
        url: url,
        onProgress: (p) {
          if (mounted) setState(() => _dlProgress = p);
        },
      );
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم التنزيل — ستجده في «التحميلات» بالقائمة الجانبية')));
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تعذر التنزيل. تحقق من الإنترنت وحاول مرة أخرى')));
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  /// يفتح أول اختبار نصي بعد درس غير مُجتاز (سبب منع إتمام الدرس)
  Future<void> _openBlockingQuiz() async {
    try {
      final r = await CourseExtrasService.instance.getCourseQuizzes(widget.courseId);
      for (final q in r.items) {
        if (q.placement != 'final' && !q.state.passed) {
          if (!mounted) return;
          final passed = await _openQuizAndWait(q.id);
          if (!mounted) return;
          CourseGate.clear(widget.courseId);
          if (passed) _load();
          return;
        }
      }
    } catch (_) {/* تجاهل */}
  }

  /// ملزمة الدرس: ملفات الكورس المرتبطة بمعرّف هذا الدرس
  Future<void> _loadLessonFiles() async {
    try {
      final r = await CourseExtrasService.instance.listCourseFiles(widget.courseId);
      final mine = r.items.where((f) => f.lessonId == widget.lessonId).toList();
      if (mounted) setState(() => _lessonFiles = mine);
    } catch (_) {/* الملفات اختيارية */}
  }

  void _openLessonFile(CourseFileItem f) {
    Navigator.of(context).push(MaterialPageRoute(
      // نفس قارئ ملفات المجموعات: قلم/تحديد/تعليق/ممحاة، والملاحظات لكل مستخدم لوحده.
      builder: (_) => GroupPdfScreen(courseId: widget.courseId, fileId: f.id, title: f.title),
    ));
  }

  void _enforcePreviewLimit() {
    final c = _controller;
    if (c == null || !c.value.isInitialized || _previewEnded) return;
    if (c.value.position.inSeconds >= _previewLimitSeconds) {
      _previewEnded = true;
      c.pause();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('انتهت المعاينة المجانية. اشترِ الكورس لمتابعة الدرس.')));
      }
    }
  }

  Future<void> _saveBookmark() async {
    final c = _controller; if (c == null) return;
    await _learning.saveBookmark(uid: _uid, courseId: widget.courseId, lessonId: widget.lessonId, seconds: c.value.position.inSeconds);
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم حفظ العلامة المرجعية')));
  }

  Future<void> _addNote() async {
    final c = _controller; if (c == null) return;
    final controller = TextEditingController();
    final text = await showDialog<String>(context: context, builder: (_) => AlertDialog(title: const Text('ملاحظة جديدة'), content: TextField(controller: controller, maxLines: 4, decoration: const InputDecoration(hintText: 'اكتب ملاحظتك...')), actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')), FilledButton(onPressed: () => Navigator.pop(context, controller.text), child: const Text('حفظ'))]));
    if (text != null && text.trim().isNotEmpty) await _learning.saveNote(uid: _uid, courseId: widget.courseId, lessonId: widget.lessonId, seconds: c.value.position.inSeconds, text: text);
  }

  Future<void> _saveProgress({bool completed = false}) async {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    await _firestore.saveLessonProgress(
      uid: _uid,
      courseId: widget.courseId,
      lessonId: widget.lessonId,
      positionSeconds: c.value.position.inSeconds,
      durationSeconds: c.value.duration.inSeconds,
      completed: completed,
    );
  }

  Future<void> _seek(int seconds) async {
    final c = _controller;
    if (c == null) return;
    final target = c.value.position + Duration(seconds: seconds);
    final max = c.value.duration;
    await c.seekTo(target < Duration.zero ? Duration.zero : (target > max ? max : target));
  }

  Future<void> _setSpeed(double speed) async {
    _speed = speed;
    await _controller?.setPlaybackSpeed(speed);
    if (mounted) setState(() {});
  }

  Future<void> _toggleFullscreen() async {
    _fullscreen = !_fullscreen;
    if (_fullscreen) {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    if (mounted) setState(() {});
  }

  // ===== أزرار المشغل فوق الفيديو (مألوفة مثل أي مشغل فيديو) =====
  void _pokeControls() {
    _hideTimer?.cancel();
    if (!_showControls) setState(() => _showControls = true);
    _hideTimer = Timer(const Duration(seconds: 3), () {
      final playing = _controller?.value.isPlaying ?? false;
      if (mounted && playing) setState(() => _showControls = false);
    });
  }

  void _onVideoTap() {
    if (_showControls) {
      _hideTimer?.cancel();
      setState(() => _showControls = false);
    } else {
      _pokeControls();
    }
  }

  void _togglePlay() {
    final c = _controller;
    if (c == null) return;
    c.value.isPlaying ? c.pause() : c.play();
    setState(() {});
    _pokeControls();
  }

  String _fmt(Duration d) {
    String two(int n) => n.toString().padLeft(2, '0');
    final h = d.inHours;
    final m = d.inMinutes.remainder(60);
    final sec = d.inSeconds.remainder(60);
    return h > 0 ? '$h:${two(m)}:${two(sec)}' : '${two(m)}:${two(sec)}';
  }

  void _showVolumeSheet() {
    final c = _controller;
    if (c == null) return;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.ink,
      builder: (_) => Padding(
        padding: const EdgeInsets.all(18),
        child: StatefulBuilder(
          builder: (ctx, setLocal) => Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('الصوت', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
            Slider(
              value: _volume,
              min: 0,
              max: 1,
              divisions: 10,
              onChanged: (v) async {
                setLocal(() => _volume = v);
                await c.setVolume(v);
                if (mounted) setState(() {});
              },
            ),
          ]),
        ),
      ),
    );
  }

  void _showSpeedSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.ink,
      builder: (_) => _SpeedSheet(current: _speed, onPick: _setSpeed),
    );
  }

  Widget _overlayIcon(IconData icon, VoidCallback onTap, {double size = 28, String? tooltip}) {
    return IconButton(
      tooltip: tooltip,
      onPressed: () {
        onTap();
        _pokeControls();
      },
      iconSize: size,
      color: Colors.white,
      icon: Icon(icon),
    );
  }

  Widget _buildControlsOverlay(VideoPlayerController c) {
    return AnimatedOpacity(
      opacity: _showControls ? 1 : 0,
      duration: const Duration(milliseconds: 200),
      child: IgnorePointer(
        ignoring: !_showControls,
        child: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Colors.black54, Colors.transparent, Colors.black54],
            ),
          ),
          child: Column(
            children: [
              // الصف العلوي: رجوع + الصوت + السرعة
              Row(
                children: [
                  _overlayIcon(Icons.arrow_forward, _minimizeAndPop, size: 24),
                  const Spacer(),
                  if (_captionsEnabled)
                    _captionsLoading
                        ? const Padding(
                            padding: EdgeInsets.all(10),
                            child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)),
                          )
                        : _overlayIcon(_ccOn ? Icons.closed_caption : Icons.closed_caption_off, _toggleCaptions, size: 24, tooltip: 'الترجمة'),
                  _overlayIcon(_volume == 0 ? Icons.volume_off : Icons.volume_up, _showVolumeSheet, size: 22, tooltip: 'الصوت'),
                  TextButton(
                    onPressed: () {
                      _showSpeedSheet();
                      _pokeControls();
                    },
                    child: Text('${_speed}x', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                  ),
                  const SizedBox(width: 44),
                ],
              ),
              // المنتصف: تأخير / تشغيل / تقديم
              Expanded(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _overlayIcon(Icons.replay_10, () => _seek(-10), size: 38, tooltip: 'تأخير 10 ثوانٍ'),
                    const SizedBox(width: 18),
                    IconButton(
                      onPressed: _togglePlay,
                      iconSize: 56,
                      color: Colors.white,
                      icon: Icon(c.value.isPlaying ? Icons.pause_circle_filled : Icons.play_circle_filled),
                    ),
                    const SizedBox(width: 18),
                    _overlayIcon(Icons.forward_10, () => _seek(10), size: 38, tooltip: 'تقديم 10 ثوانٍ'),
                  ],
                ),
              ),
              // الصف السفلي: الوقت + شريط التقدم + ملء الشاشة
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  textDirection: TextDirection.ltr,
                  children: [
                    ValueListenableBuilder<VideoPlayerValue>(
                      valueListenable: c,
                      builder: (_, v, __) => Text(
                        '${_fmt(v.position)} / ${_fmt(v.duration)}',
                        style: const TextStyle(color: Colors.white, fontSize: 12),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: VideoProgressIndicator(
                        c,
                        allowScrubbing: true,
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        colors: const VideoProgressColors(
                          playedColor: AppColors.accent,
                          bufferedColor: Colors.white24,
                          backgroundColor: Colors.white12,
                        ),
                      ),
                    ),
                    _overlayIcon(
                      _fullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
                      _toggleFullscreen,
                      size: 26,
                      tooltip: 'تكبير الشاشة',
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildVideoArea(VideoPlayerController? c) {
    return Stack(
      alignment: Alignment.center,
      children: [
        Container(color: Colors.black),
        if (_loading) const CircularProgressIndicator(color: AppColors.accent),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.all(20),
            child: Text(_error!, style: const TextStyle(color: Colors.white), textAlign: TextAlign.center),
          ),
        if (c != null && c.value.isInitialized)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _onVideoTap,
            child: AspectRatio(aspectRatio: c.value.aspectRatio, child: VideoPlayer(c)),
          ),
        // كابشن الدرس (WebVTT من السيرفر) أسفل الفيديو، لا يعترض اللمس
        if (c != null && c.value.isInitialized && _ccOn && _currentCue.isNotEmpty)
          Positioned(
            left: 16,
            right: 16,
            bottom: 12,
            child: IgnorePointer(
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(6)),
                  child: Text(_currentCue, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 15, height: 1.35)),
                ),
              ),
            ),
          ),
        // علامة مائية متحركة (IP + الهاتف + البريد) وأيقونة فهمت أعلى اليمين
        if (c != null && c.value.isInitialized) const Positioned.fill(child: MovingWatermark()),
        if (c != null && c.value.isInitialized) _buildControlsOverlay(c),
        if (c != null && c.value.isInitialized) const Positioned(top: 8, right: 10, child: FahmtLogoBadge(size: 28)),
        // زر الرجوع عند الخطأ أو التحميل (لا توجد أزرار فوق الفيديو بعد)
        if (c == null || !c.value.isInitialized)
          Positioned(
            top: 6,
            right: 6,
            child: IconButton(icon: const Icon(Icons.arrow_forward, color: Colors.white), onPressed: _minimizeAndPop),
          ),
      ],
    );
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    PipService.allow(false);
    if (!_handedOff) _saveProgress();
    _progressTimer?.cancel();
    _urlRefreshTimer?.cancel();
    if (!_handedOff) _controller?.dispose();
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;

    final blocker = _blocker;
    if (blocker != null) {
      return Scaffold(
        backgroundColor: AppColors.ink,
        appBar: AppBar(backgroundColor: AppColors.ink, foregroundColor: Colors.white, title: const Text('الدرس مقفول')),
        body: SafeArea(
          child: LessonLockedView(
            quizTitle: blocker.title,
            passPercent: blocker.passPercent,
            remainingAttempts: blocker.remainingAttempts,
            onSolve: () => _openQuizAndContinue(blocker, lessonId: widget.lessonId),
          ),
        ),
      );
    }

    return PopScope(
      canPop: _popping,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        // زر الرجوع بنظام أندرويد: صغّر بدل إيقاف الدرس
        _minimizeAndPop();
      },
      child: Scaffold(
      backgroundColor: AppColors.ink,
      body: SafeArea(
        child: Column(
          children: [
            if (_fullscreen)
              Expanded(child: _buildVideoArea(c))
            else
              AspectRatio(aspectRatio: 16 / 9, child: _buildVideoArea(c)),
            if (!_fullscreen)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Row(
                  children: [
                    IconButton(onPressed: _saveBookmark, icon: const Icon(Icons.bookmark_add_outlined, color: Colors.white), tooltip: 'حفظ علامة'),
                    IconButton(onPressed: _addNote, icon: const Icon(Icons.note_add_outlined, color: Colors.white), tooltip: 'إضافة ملاحظة'),
                    if (_lessonFiles.isNotEmpty)
                      IconButton(
                        onPressed: () => _openLessonFile(_lessonFiles.first),
                        icon: const Icon(Icons.picture_as_pdf_outlined, color: Colors.white),
                        tooltip: _lessonFiles.length > 1 ? 'ملازم الدرس (${_lessonFiles.length})' : 'ملزمة الدرس (PDF)',
                      ),
                    if (!_isPreview)
                      _downloading
                          ? Padding(
                              padding: const EdgeInsets.all(12),
                              child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white, value: _dlProgress > 0 ? _dlProgress : null)),
                            )
                          : IconButton(onPressed: _downloadLesson, icon: const Icon(Icons.download_for_offline_outlined, color: Colors.white), tooltip: 'تنزيل للمشاهدة أوفلاين'),
                  ],
                ),
              ),
            if (!_fullscreen)
              Expanded(
                child: StreamBuilder<List<Lesson>>(
                  stream: _firestore.watchLessons(widget.courseId),
                  builder: (context, snap) {
                    final lessons = snap.data ?? <Lesson>[];
                    // دروس السيرفر (getCourseLessons) هي المصدر لو متاحة؛ Firestore احتياطي فقط.
                    final server = _serverLessons;
                    final entries = server != null
                        ? [
                            for (final s in server)
                              (id: s.id, title: s.title, order: s.order, subtitle: '${s.durationMinutes} دقيقة'),
                          ]
                        : [
                            for (final l in lessons) (id: l.id, title: l.title, order: l.order, subtitle: l.durationLabel),
                          ];
                    String? currentTitle;
                    var currentOrder = 0;
                    for (final e in entries) {
                      if (e.id == widget.lessonId) {
                        currentTitle = e.title;
                        currentOrder = e.order;
                      }
                    }

                    return ListView(
                      padding: const EdgeInsets.fromLTRB(14, 8, 14, 24),
                      children: [
                        if (currentTitle != null) ...[
                          Text(
                            currentTitle,
                            style: const TextStyle(
                              color: AppColors.paper,
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'الدرس $currentOrder من ${entries.length}',
                            style: const TextStyle(color: Color(0xFF8FA0A8), fontSize: 12),
                          ),
                          const SizedBox(height: 18),
                        ],
                        const Text(
                          'حلقات الكورس',
                          style: TextStyle(color: AppColors.paper, fontWeight: FontWeight.w700),
                        ),
                        ...entries.map(
                          (lesson) => ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: CircleAvatar(
                              radius: 14,
                              backgroundColor: lesson.id == widget.lessonId
                                  ? AppColors.gold
                                  : Colors.white12,
                              child: Text(
                                '${lesson.order}',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: lesson.id == widget.lessonId
                                      ? AppColors.ink
                                      : Colors.white70,
                                ),
                              ),
                            ),
                            title: Text(
                              lesson.title,
                              style: const TextStyle(color: AppColors.paper, fontSize: 13),
                            ),
                            subtitle: Text(
                              lesson.subtitle,
                              style: const TextStyle(color: Color(0xFF8FA0A8), fontSize: 11),
                            ),
                            trailing: _blockedAll.containsKey(lesson.id)
                                ? const Icon(Icons.lock_outline, size: 16, color: Color(0xFF8FA0A8))
                                : null,
                            onTap: () => _openLesson(lesson.id),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
          ],
        ),
      ),
      ),
    );
  }
}

class _VttCue {
  final Duration start;
  final Duration end;
  final String text;
  const _VttCue(this.start, this.end, this.text);
}

class _SpeedSheet extends StatelessWidget {
  final double current;
  final Future<void> Function(double) onPick;

  const _SpeedSheet({required this.current, required this.onPick});

  @override
  Widget build(BuildContext context) {
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.all(18),
      children: [
        const Text(
          'سرعة التشغيل',
          style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
        ),
        ...[0.5, 0.75, 1.0, 1.25, 1.5, 2.0].map(
          (speed) => ListTile(
            title: Text('${speed}x', style: const TextStyle(color: Colors.white)),
            trailing: current == speed ? const Icon(Icons.check, color: AppColors.gold) : null,
            onTap: () async {
              await onPick(speed);
              if (context.mounted) Navigator.pop(context);
            },
          ),
        ),
      ],
    );
  }
}
