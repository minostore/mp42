import '../widgets/course_progress.dart';
import '../widgets/course_validity.dart';
import 'package:flutter/material.dart';

import '../services/admin_view_mode.dart';
import '../services/certificate_service.dart';
import '../widgets/rating_inline.dart';
import '../widgets/rating_prompt_card.dart';
import '../widgets/ratings_section.dart';
import '../widgets/smart_image.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:go_router/go_router.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../services/firestore_service.dart';
import '../services/course_extras_service.dart';
import '../services/course_gate.dart';
import 'quiz_grading_screen.dart';
import '../models/course.dart';
import '../models/lesson.dart';
import '../models/user_profile.dart';
import '../theme/app_theme.dart';
import '../widgets/course_purchase_sheet.dart';
import 'course_group_codes_screen.dart';
import 'course_group_orders_screen.dart';
import 'course_group_purchase_screen.dart';

class CourseDetailScreen extends StatefulWidget {
  final String courseId;
  final int initialLessonNumber;
  const CourseDetailScreen({super.key, required this.courseId, this.initialLessonNumber = 1});

  @override
  State<CourseDetailScreen> createState() => _CourseDetailScreenState();
}

class _CourseDetailScreenState extends State<CourseDetailScreen> {
  bool _openedInitialLesson = false;
  bool _openedPurchasedLesson = false;
  /// بوابة الاختبارات النصفية: lessonId → الاختبار اللي بيمنع فتح الدرس.
  Map<String, LessonLock> _blocked = const {};
  String _blockedKey = '';
  bool _following = false;
  final FirestoreService _fs = FirestoreService();
  late Future<Course?> _courseFuture;
  Future<bool>? _purchasedFuture;

  @override
  void initState() {
    super.initState();
    _courseFuture = _fs.getCourse(widget.courseId);
  }

  /// نحدّث خريطة الدروس المقفولة لما قائمة الدروس تتغير (مرة لكل تشكيلة).
  void _syncBlocked(List<Lesson> lessons) {
    final key = lessons.map((l) => '${l.id}#${l.order}').join('|');
    if (key == _blockedKey) return;
    _blockedKey = key;
    CourseGate.locks(widget.courseId, lessons: lessons).then((m) {
      if (mounted) setState(() => _blocked = m);
    }).catchError((_) {});
  }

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

  /// درس مقفول باختبار: نشرح السبب ونفتح الاختبار، وبعد النجاح نفتح الدرس فورًا.
  Future<void> _openLockedLesson(LessonLock quiz, Lesson lesson) async {
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('الدرس مقفول'),
        content: Text('لازم تحل اختبار «${quiz.title}» وتنجح فيه الأول عشان الدرس ده يفتح.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حل الاختبار')),
        ],
      ),
    );
    if (go != true || !mounted) return;
    final passed = await _openQuizAndWait(quiz.quizId);
    if (!mounted) return;
    CourseGate.clear(widget.courseId);
    if (!passed) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('لسه محتاج تنجح في الاختبار عشان الدرس يفتح')));
      return;
    }
    final refreshed = await CourseGate.locks(widget.courseId, refresh: true);
    if (!mounted) return;
    setState(() => _blocked = refreshed);
    if (!refreshed.containsKey(lesson.id)) {
      context.push('/course/${widget.courseId}/lesson/${lesson.id}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final firestore = _fs;
    final uid = FirebaseAuth.instance.currentUser?.uid;

    return Scaffold(
      body: FutureBuilder<Course?>(
        future: _courseFuture,
        builder: (context, courseSnap) {
          if (courseSnap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
          final course = courseSnap.data;
          if (course == null) {
            return SafeArea(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.cloud_off_outlined, size: 44, color: AppColors.muted),
                    const SizedBox(height: 12),
                    const Text('تعذر تحميل بيانات الكورس الآن', style: TextStyle(fontWeight: FontWeight.w800)),
                    const SizedBox(height: 6),
                    const Text('تحقق من الاتصال ثم أعد المحاولة. بياناتك ومشترياتك محفوظة.', textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted, fontSize: 12.5)),
                    const SizedBox(height: 14),
                    FilledButton(onPressed: () => setState(() { _courseFuture = firestore.getCourse(widget.courseId); _purchasedFuture = null; }), child: const Text('إعادة المحاولة')),
                    TextButton(onPressed: () => context.go('/'), child: const Text('الرئيسية')),
                  ]),
                ),
              ),
            );
          }

          return FutureBuilder<bool>(
            future: _purchasedFuture ??= (uid == null ? Future.value(false) : firestore.hasPurchased(uid, widget.courseId)),
            builder: (context, purchasedSnap) {
              final purchased = purchasedSnap.data ?? false;
              final isOwnCourse = uid != null && uid == course.instructorId;
              if (purchased && !_openedPurchasedLesson && widget.initialLessonNumber <= 1) {
                _openedPurchasedLesson = true;
                WidgetsBinding.instance.addPostFrameCallback((_) async {
                  if (!mounted) return;
                  final lessons = await firestore.getLessons(widget.courseId);
                  if (!mounted || lessons.isEmpty) return;
                  context.push('/course/${widget.courseId}/lesson/${lessons.first.id}');
                });
              }
              return Stack(children: [
              CustomScrollView(
                slivers: [
                  SliverAppBar(
                    expandedHeight: 210,
                    pinned: true,
                    backgroundColor: AppColors.primaryDark,
                    leading: IconButton(icon: const Icon(Icons.arrow_forward, color: Colors.white), onPressed: () => context.pop()),
                    flexibleSpace: FlexibleSpaceBar(
                      background: SmartImage(course.thumbnailUrl, fit: BoxFit.cover),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(course.title, style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontSize: 21)),
                          if (purchased)
                            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              CourseProgressBar(courseId: course.id),
                              CourseValidityCountdown(courseId: course.id),
                              CourseRefundSection(courseId: course.id),
                              CourseRatingBlock(courseId: course.id, instructorId: course.instructorId, instructorName: course.instructorName),
                            ])
                          else
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Text('صلاحية الكورس: ${courseValidityLabel(course.raw)}', style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.muted)),
                            ),
                          const SizedBox(height: 8),
                          Text('المفهّم: ${course.instructorName.isEmpty ? 'مفهّم' : course.instructorName}', style: const TextStyle(color: AppColors.muted, fontSize: 13)),
                          const SizedBox(height: 14),
                          Row(children: [
                            RatingInline(rating: course.rating, count: course.ratingCount, iconSize: 15, style: const TextStyle(fontWeight: FontWeight.w700)),
                            const SizedBox(width: 8),
                            Text('${course.studentsCount} طالب   ', style: const TextStyle(color: AppColors.muted, fontSize: 12.5)),
                            Text(course.durationLabel, style: const TextStyle(color: AppColors.muted, fontSize: 12.5)),
                          ]),
                          const SizedBox(height: 16),
                          Text(course.description, style: const TextStyle(height: 1.8, fontSize: 13.5, color: Color(0xFF3C4650))),
                          const SizedBox(height: 20),
                          ...course.features.map((f) => Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: Row(children: [
                                  const Icon(Icons.check_circle, color: AppColors.emerald, size: 16),
                                  const SizedBox(width: 8),
                                  Expanded(child: Text(f, style: const TextStyle(fontSize: 13))),
                                ]),
                              )),
                          const SizedBox(height: 20),
                          RatingsSection(courseId: course.id, title: 'تقييمات الكورس'),
                          if (course.instructorId.isNotEmpty)
                            StreamBuilder<UserProfile?>(
                              stream: firestore.watchUserProfile(course.instructorId),
                              builder: (context, ps) {
                                final teacher = ps.data;
                                if (teacher == null) return const SizedBox.shrink();
                                return Card(
                                  margin: EdgeInsets.zero,
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(12),
                                    // فتح ملف المفهم (كورساته وأعماله وتقييماته) من صفحة الكورس
                                    onTap: () => context.push('/mufhems/${course.instructorId}'),
                                    child: Padding(
                                    padding: const EdgeInsets.all(14),
                                    child: Row(children: [
                                      CircleAvatar(radius: 28, backgroundImage: teacher.photoUrl.isNotEmpty ? smartImageProvider(teacher.photoUrl) : null, child: teacher.photoUrl.isEmpty ? Text(teacher.name.isNotEmpty ? teacher.name[0] : 'م') : null),
                                      const SizedBox(width: 12),
                                      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                        Text(teacher.name.isEmpty ? course.instructorName : teacher.name, style: const TextStyle(fontWeight: FontWeight.w800)),
                                        const SizedBox(height: 3),
                                        Text(teacher.bio.isEmpty ? 'مُفهّم ناشر الكورس' : teacher.bio, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppColors.muted, fontSize: 11.5)),
                                        const SizedBox(height: 5),
                                        StreamBuilder<QuerySnapshot<Map<String,dynamic>>>(
                                          stream: FirebaseFirestore.instance.collection('users').doc(course.instructorId).collection('followers').snapshots(),
                                          builder: (_, fs) => Text('${fs.data?.docs.length ?? 0} متابع  •  ${teacher.ratingCount > 0 ? 'تقييم ${teacher.rating.toStringAsFixed(1)}' : kNoRatingText}', style: const TextStyle(fontSize: 11, color: AppColors.muted)),
                                        ),
                                      ])),
                                      Column(mainAxisSize: MainAxisSize.min, children: [
                                        FilledButton.tonal(onPressed: () async {
                                          if (!await AdminViewModeService.instance.guard(context)) return;
                                          final me = FirebaseAuth.instance.currentUser;
                                          if (me == null || me.uid == course.instructorId) return;
                                          final ref = FirebaseFirestore.instance.collection('users').doc(course.instructorId).collection('followers').doc(me.uid);
                                          if (_following) { await ref.delete(); } else { await ref.set({'uid': me.uid, 'createdAt': FieldValue.serverTimestamp()}); }
                                          if (mounted) setState(() => _following = !_following);
                                        }, child: Text(_following ? 'متابَع' : 'متابعة')),
                                        const SizedBox(height: 4),
                                        const Text('الملف الشخصي', style: TextStyle(fontSize: 10.5, color: AppColors.primaryDark, fontWeight: FontWeight.w700)),
                                      ]),
                                    ]),
                                  ),
                                  ),
                                );
                              },
                            ),
                          const SizedBox(height: 20),
                          Text('محتوى الكورس', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontSize: 16.5)),
                          StreamBuilder<List<Lesson>>(
                            stream: firestore.watchLessons(widget.courseId),
                            builder: (context, lessonSnap) {
                              final lessons = lessonSnap.data ?? [];
                              if (!_openedInitialLesson && widget.initialLessonNumber >= 2 && lessons.isNotEmpty) {
                                final matches = lessons.where((l) => l.order == widget.initialLessonNumber).toList();
                                final target = matches.isEmpty ? null : matches.first;
                                if (target != null) {
                                  _openedInitialLesson = true;
                                  final targetId = target.id;
                                  WidgetsBinding.instance.addPostFrameCallback((_) async {
                                    if (!mounted) return;
                                    final blocked = await CourseGate.locks(widget.courseId, lessons: lessons);
                                    if (!mounted || blocked.containsKey(targetId)) return;
                                    context.push('/course/${widget.courseId}/lesson/$targetId');
                                  });
                                }
                              }
                              _syncBlocked(lessons);
                              return Column(
                                children: lessons.map((l) {
                                  final quizGate = purchased ? _blocked[l.id] : null;
                                  final locked = (!purchased && !l.isPreview) || quizGate != null;
                                  return ListTile(
                                    contentPadding: EdgeInsets.zero,
                                    leading: CircleAvatar(
                                      radius: 15,
                                      backgroundColor: AppColors.paperDim,
                                      child: Text('${l.order}', style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                                    ),
                                    title: Text(l.title, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                                    subtitle: Text(l.durationLabel, style: const TextStyle(fontSize: 11.5)),
                                    trailing: Icon(locked ? Icons.lock_outline : Icons.play_circle_outline, size: 18, color: AppColors.muted),
                                    onTap: quizGate != null
                                        ? () => _openLockedLesson(quizGate, l)
                                        : (locked ? null : () => context.push('/course/${widget.courseId}/lesson/${l.id}')),
                                  );
                                }).toList(),
                              );
                            },
                          ),
                          if (purchased) _CourseQuizzesSection(courseId: widget.courseId),
                          if (purchased) _CourseFilesSection(courseId: widget.courseId),
                          if (uid != null)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                              child: Row(children: [
                                if (isOwnCourse)
                                  OutlinedButton.icon(
                                    onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => CourseGroupCodesScreen(course: course))),
                                    icon: const Icon(Icons.local_offer_outlined, size: 18),
                                    label: const Text('أكواد عرض الصحاب'),
                                  ),
                                const Spacer(),
                                TextButton(
                                  onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CourseGroupOrdersScreen())),
                                  child: const Text('طلبات عرض الصحاب'),
                                ),
                              ]),
                            ),
                          const SizedBox(height: 90),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              if (!purchased && !isOwnCourse && uid != null)
                Positioned(
                  left: 0, right: 0, bottom: 0,
                  child: SafeArea(
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                      decoration: const BoxDecoration(color: Colors.white, boxShadow: [BoxShadow(blurRadius: 8, color: Colors.black12)]),
                      child: Row(children: [
                        Text(course.price <= 0 ? 'مجاني' : '${course.price.toStringAsFixed(course.price % 1 == 0 ? 0 : 2)} جنيه', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
                        const Spacer(),
                        OutlinedButton(
                          onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => CourseGroupPurchaseScreen(course: course))),
                          child: const Text('عرض الصحاب'),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: () async {
                            final ok = await showCoursePurchaseSheet(context, course);
                            if (ok && mounted) setState(() { _purchasedFuture = null; });
                          },
                          child: const Text('شراء الكورس'),
                        ),
                      ]),
                    ),
                  ),
                ),
              ]);
            },
          );
        },
      ),
    );
  }
}

/// اختبارات الكورس (نصفي/نهائي) مع حالة الطالب — بند 12.
class _CourseQuizzesSection extends StatelessWidget {
  final String courseId;
  const _CourseQuizzesSection({required this.courseId});

  String _fmtDate(int ms) {
    if (ms <= 0) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${d.year}/${d.month.toString().padLeft(2, '0')}/${d.day.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<CourseQuizzesResult>(
      future: CourseExtrasService.instance.getCourseQuizzes(courseId),
      builder: (context, s) {
        final r = s.data;
        if (r == null || r.items.isEmpty) return const SizedBox.shrink();
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const SizedBox(height: 20),
          Text('الاختبارات', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontSize: 16.5)),
          for (final q in r.items)
            Card(
              child: ListTile(
                leading: Icon(q.placement == 'final' ? Icons.workspace_premium_outlined : Icons.quiz_outlined, color: AppColors.primaryDark),
                title: Text('${q.title}${q.placement == 'final' ? ' (نهائي)' : ''}', style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                subtitle: Text(
                  q.state.passed
                      ? 'نجحت بنسبة ${q.state.bestPercent.toStringAsFixed(0)}%'
                      : q.state.lockedUntilMs > DateTime.now().millisecondsSinceEpoch
                          ? 'مقفل حتى ${_fmtDate(q.state.lockedUntilMs)}'
                          : '${q.questionCount} سؤال • النجاح من ${q.passPercent.toStringAsFixed(0)}% • المحاولات: ${q.state.remainingAttempts}',
                  style: const TextStyle(fontSize: 11.5),
                ),
                trailing: Icon(q.state.passed ? Icons.check_circle : Icons.chevron_left, color: q.state.passed ? Colors.green : AppColors.muted, size: 20),
                onTap: () => context.push('/course/$courseId/quiz/${q.id}'),
              ),
            ),
          _GradingEntry(courseId: courseId),
        ]);
      },
    );
  }
}

/// ملفات الكورس القابلة للعرض (PDF) — بند 12.
class _CourseFilesSection extends StatelessWidget {
  final String courseId;
  const _CourseFilesSection({required this.courseId});

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<({List<CourseFileItem> items, bool canDownload})>(
      future: CourseExtrasService.instance.listCourseFiles(courseId),
      builder: (context, s) {
        final r = s.data;
        if (r == null || r.items.isEmpty) return const SizedBox.shrink();
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const SizedBox(height: 20),
          Text('ملفات الكورس', style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontSize: 16.5)),
          for (final f in r.items)
            Card(
              child: ListTile(
                leading: const Icon(Icons.picture_as_pdf_outlined, color: AppColors.primaryDark),
                title: Text(f.title, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                subtitle: f.sizeLabel.isEmpty ? null : Text(f.sizeLabel, style: const TextStyle(fontSize: 11.5)),
                trailing: const Icon(Icons.chevron_left, size: 20, color: AppColors.muted),
                onTap: () => context.push('/course/$courseId/file/${f.id}?title=${Uri.encodeComponent(f.title)}&dl=${r.canDownload ? 1 : 0}'),
              ),
            ),
        ]);
      },
    );
  }
}

/// بطاقة تقييم الكورس: تظهر فقط بعد صدور شهادة إتمام الكورس (بنود 45-48).
class CourseRatingBlock extends StatefulWidget {
  final String courseId;
  final String instructorId;
  final String instructorName;
  const CourseRatingBlock({super.key, required this.courseId, required this.instructorId, required this.instructorName});
  @override
  State<CourseRatingBlock> createState() => _CourseRatingBlockState();
}

class _CourseRatingBlockState extends State<CourseRatingBlock> {
  bool? _eligible;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    try {
      final list = await CertificateService.instance.myCertificates();
      if (mounted) setState(() => _eligible = list.any((c) => c.courseId == widget.courseId));
    } catch (_) {
      if (mounted) setState(() => _eligible = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_eligible != true) return const SizedBox.shrink();
    return RatingPromptCard(
      kind: 'course',
      courseId: widget.courseId,
      mufhemId: widget.instructorId,
      mufhemName: widget.instructorName,
    );
  }
}


/// زر «تصحيح المقالي» — يظهر لصاحب الكورس فقط.
class _GradingEntry extends StatelessWidget {
  final String courseId;
  const _GradingEntry({required this.courseId});

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return const SizedBox.shrink();
    return FutureBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      future: FirebaseFirestore.instance.collection('courses').doc(courseId).get(),
      builder: (context, s) {
        final d = s.data?.data();
        if (d == null) return const SizedBox.shrink();
        final owner = (d['instructorId'] ?? d['ownerUid'] ?? '').toString();
        if (owner != uid) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: 6),
          child: OutlinedButton.icon(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => QuizGradingScreen(courseId: courseId))),
            icon: const Icon(Icons.rate_review_outlined, size: 18),
            label: const Text('تصحيح المقالي'),
          ),
        );
      },
    );
  }
}
