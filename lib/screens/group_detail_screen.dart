import '../widgets/copy_error.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../services/groups_service.dart';
import '../services/firestore_service.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../theme/app_theme.dart';
import '../services/api_functions.dart';
import '../services/error_center.dart';
import '../services/course_extras_service.dart';
import '../services/course_groups_service.dart';
import '../hub/hub_common.dart';
import '../widgets/group_plan_change_sheet.dart';
import '../widgets/group_plan_usage.dart';
import 'group_manage.dart';

/// داخل المجموعة: الفيديوهات، ملفات PDF، الاختبارات، الجلسات المباشرة والمسجلة. كل شيء يُفتح داخل التطبيق.
class GroupDetailScreen extends StatelessWidget {
  final String groupId;
  const GroupDetailScreen({super.key, required this.groupId});

  @override
  Widget build(BuildContext context) {
    final service = GroupsService();
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: service.watchGroup(groupId),
      builder: (context, snap) {
        if (snap.hasError) {
          return Scaffold(appBar: AppBar(), body: const Center(child: Text('لا يمكنك الوصول لهذه المجموعة')));
        }
        if (!snap.hasData) return const Scaffold(body: Center(child: CircularProgressIndicator()));
        final g = snap.data!.data();
        if (g == null) return Scaffold(appBar: AppBar(), body: const Center(child: Text('المجموعة غير موجودة')));
        if ((g['status'] ?? 'active') != 'active') {
          return Scaffold(appBar: AppBar(title: Text((g['name'] ?? '').toString())), body: const Center(child: Text('المجموعة متوقفة مؤقتًا')));
        }
        return GroupRoleBuilder(
          groupId: groupId,
          ownerUid: (g['ownerUid'] ?? '').toString(),
          builder: (context, role) {
            // «الطلاب» يظهر لصاحب المجموعة فقط (والمحرر الذي عنده صلاحية إضافة طلاب)
            final showStudents = role.isOwner || role.can('addStudents');
            return DefaultTabController(
              length: showStudents ? 5 : 4,
              child: Scaffold(
                appBar: AppBar(
                  title: Text((g['name'] ?? 'مجموعة').toString()),
                  actions: [
                    if (role.can('manageSessions'))
                      TextButton.icon(
                        onPressed: () => showCreateSessionDialog(context, groupId),
                        icon: const Icon(Icons.videocam, color: AppColors.accent),
                        label: const Text('إنشاء جلسة', style: TextStyle(color: AppColors.accent, fontWeight: FontWeight.w800)),
                      ),
                    if (role.can('manageSessions'))
                      IconButton(
                        tooltip: 'رصيد الجلسات المباشرة',
                        icon: const Icon(Icons.timer_outlined),
                        onPressed: () => context.push('/group/$groupId/live-credit'),
                      ),
                  ],
                  bottom: TabBar(
                    isScrollable: true,
                    tabs: [
                      const Tab(icon: Icon(Icons.play_circle_outline), text: 'الفيديوهات'),
                      const Tab(icon: Icon(Icons.picture_as_pdf_outlined), text: 'الملفات'),
                      const Tab(icon: Icon(Icons.quiz_outlined), text: 'الاختبارات'),
                      const Tab(icon: Icon(Icons.video_camera_front_outlined), text: 'الجلسات المسجلة'),
                      if (showStudents) const Tab(icon: Icon(Icons.people_alt_outlined), text: 'الطلاب'),
                    ],
                  ),
                ),
                body: Column(
                  children: [
                    if (role.isOwner) _SubscriptionBanner(groupId: groupId),
                    if (role.isOwner) GroupPlanUsageBars(groupId: groupId),
                    _LiveBanner(groupId: groupId, service: service),
                    Expanded(
                      child: TabBarView(
                        children: [
                          _ContentList(
                            groupId: groupId, kind: 'videos', icon: Icons.play_circle_fill, empty: 'لا توجد فيديوهات بعد',
                            header: role.can('uploadVideos') ? _TopButton(Icons.upload, 'رفع فيديو جديد', () => pickAndUploadGroupContent(context, groupId: groupId, kind: 'videos')) : null,
                            onOpen: (id, title) => context.push('/group/$groupId/video/$id?title=${Uri.encodeComponent(title)}&kind=videos'),
                          ),
                          _ContentList(
                            groupId: groupId, kind: 'files', icon: Icons.picture_as_pdf, empty: 'لا توجد ملفات بعد',
                            header: role.can('uploadFiles') ? _TopButton(Icons.upload_file, 'رفع PDF جديد', () => pickAndUploadGroupContent(context, groupId: groupId, kind: 'files')) : null,
                            onOpen: (id, title) => context.push('/group/$groupId/pdf/$id?title=${Uri.encodeComponent(title)}'),
                          ),
                          _ContentList(
                            groupId: groupId, kind: 'quizzes', icon: Icons.quiz, empty: 'لا توجد اختبارات بعد',
                            header: role.can('createQuizzes') ? _TopButton(Icons.add_task, 'إنشاء اختبار جديد', () => context.push('/group/$groupId/quiz-new')) : null,
                            subtitle: (d) => '${d['questionCount'] ?? 0} سؤال',
                            onOpen: (id, title) => context.push('/group/$groupId/quiz/$id'),
                          ),
                          _RefreshOnOpen(groupId: groupId, child: _ContentList(
                            groupId: groupId, kind: 'recordings', icon: Icons.slow_motion_video, empty: 'لا توجد جلسات مسجلة بعد',
                            ready: (d) => d['status'] == 'ready',
                            subtitle: (d) => d['status'] == 'ready' ? _dur(d['durationSec']) : (d['status'] == 'failed' ? 'تعذر حفظ التسجيل: ${(d['error'] ?? '').toString()}' : 'جارٍ المعالجة'),
                            onOpen: (id, title) => context.push('/group/$groupId/video/$id?title=${Uri.encodeComponent(title)}&kind=recordings'),
                          )),
                          if (showStudents) GroupStudentsTab(groupId: groupId, role: role),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  static String _dur(dynamic s) {
    final n = (s is num) ? s.toInt() : 0;
    if (n <= 0) return 'تسجيل جلسة';
    final h = n ~/ 3600, m = (n % 3600) ~/ 60;
    return h > 0 ? '$hس $mد' : '$mد';
  }
}

/// بانر اشتراك المجموعة للمالك (بند 8): يظهر عند grace/readonly/suspended مع زر «جدّد الاشتراك» على الويب.
class _SubscriptionBanner extends StatelessWidget {
  final String groupId;
  const _SubscriptionBanner({required this.groupId});

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>?>(
      future: CourseExtrasService.instance.getGroupSubscription(groupId),
      builder: (context, s) {
        final d = s.data;
        if (d == null) return const SizedBox.shrink();
        final state = (d['state'] ?? '').toString();
        final sub = d['subscription'];
        // اشتراك مدفوع ساري: المالك يقدر يغيّر الشريحة (ترقية أو تخفيض) من داخل التطبيق
        if (state == 'active') {
          // subscription.planId = الشريحة الحالية؛ و«trial» في الأسبوع المجاني معناها مفيش شريحة حالية.
          final subMap = sub is Map ? sub : const {};
          final isTrial = subMap['trial'] == true || (subMap['planId'] ?? '').toString() == 'trial';
          final planId = isTrial ? '' : (subMap['planId'] ?? '').toString();
          final renewPlanId = (subMap['renewPlanId'] ?? '').toString();
          return Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Row(children: [
              const Icon(Icons.swap_horiz, size: 18, color: AppColors.muted),
              const SizedBox(width: 6),
              const Expanded(child: Text('شريحة اشتراك المجموعة', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13))),
              OutlinedButton(
                onPressed: () async {
                  final ok = await showGroupPlanChangeSheet(context, groupId: groupId, currentPlanId: planId, renewPlanId: renewPlanId);
                  // بعد نجاح تغيير الشريحة نعيد قراءة المؤشرات من السيرفر
                  if (ok == true) bumpGroupUsage();
                },
                child: const Text('تغيير الشريحة'),
              ),
            ]),
          );
        }
        if (state != 'grace' && state != 'readonly' && state != 'suspended') return const SizedBox.shrink();
        final periodEnd = (sub is Map && sub['periodEnd'] is num) ? (sub['periodEnd'] as num).toInt() : 0;
        final end = periodEnd > 0 ? DateTime.fromMillisecondsSinceEpoch(periodEnd) : null;
        final endLabel = end == null ? '' : ' (${end.year}/${end.month.toString().padLeft(2, '0')}/${end.day.toString().padLeft(2, '0')})';
        final msg = state == 'grace'
            ? 'انتهت فترة الاشتراك$endLabel — المجموعة في فترة سماح. جدّد الآن لتفادي الإيقاف.'
            : state == 'readonly'
                ? 'المجموعة في وضع القراءة فقط — جدّد الاشتراك لاستعادة الرفع والإضافة.'
                : 'المجموعة موقوفة — جدّد الاشتراك لاستعادتها.';
        return Container(
          width: double.infinity,
          color: const Color(0xFFFFF4E5),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(children: [
            const Icon(Icons.warning_amber_rounded, color: Color(0xFFB26A00)),
            const SizedBox(width: 8),
            Expanded(child: Text(msg, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF6B4E00)))),
            FilledButton.tonal(
              onPressed: () => openWebPage(context, '/groups/$groupId'),
              child: const Text('جدّد الاشتراك'),
            ),
          ]),
        );
      },
    );
  }
}

class _LiveBanner extends StatelessWidget {
  final String groupId;
  final GroupsService service;
  const _LiveBanner({required this.groupId, required this.service});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: service.watchLiveSessions(groupId),
      builder: (context, snap) {
        if (snap.hasError) {
          // كان الخطأ يُبلع بصمت فتختفي الجلسة بدون سبب؛ الآن يظهر السبب للطالب والمُفهم.
          ErrorCenter.instance.report(snap.error!, where: 'عرض الجلسات المباشرة');
          return Container(
            margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: Colors.orange.shade50, borderRadius: BorderRadius.circular(14), border: Border.all(color: Colors.orange.shade200)),
            child: const Text('تعذر تحميل الجلسات المباشرة. تأكد أنك عضو في المجموعة وأن المجموعة غير متوقفة، ثم أعد فتح الشاشة.'),
          );
        }
        final docs = snap.data?.docs ?? [];
        if (docs.isEmpty) return const SizedBox.shrink();
        return Column(
          children: docs.map((d) {
            return Container(
              margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: Colors.green.shade50, borderRadius: BorderRadius.circular(14), border: Border.all(color: Colors.green.shade200)),
              child: Row(
                children: [
                  const Icon(Icons.sensors, color: Colors.green),
                  const SizedBox(width: 8),
                  Expanded(child: Text('جلسة مباشرة الآن: ${d.data()['title'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.bold))),
                  FilledButton(onPressed: () => context.push('/group/$groupId/session/${d.id}'), child: const Text('دخول الاجتماع')),
                ],
              ),
            );
          }).toList(),
        );
      },
    );
  }
}

class _ContentList extends StatelessWidget {
  final String groupId;
  final String kind;
  final IconData icon;
  final String empty;
  final void Function(String id, String title) onOpen;
  final String Function(Map<String, dynamic>)? subtitle;
  final bool Function(Map<String, dynamic>)? ready;
  final Widget? header;
  const _ContentList({required this.groupId, required this.kind, required this.icon, required this.empty, required this.onOpen, this.subtitle, this.ready, this.header});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: GroupsService().watchContent(groupId, kind),
      builder: (context, snap) {
        if (snap.hasError) return const Center(child: Text('تعذر تحميل المحتوى'));
        if (!snap.hasData) return const Center(child: CircularProgressIndicator());
        final docs = snap.data!.docs;
        final list = docs.isEmpty
            ? Center(child: Text(empty))
            : ListView.separated(
                padding: const EdgeInsets.all(12),
                itemCount: docs.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (context, i) {
                  final d = docs[i].data();
                  final title = (d['title'] ?? 'بدون عنوان').toString();
                  final ok = ready == null ? true : ready!(d);
                  final failed = d['status'] == 'failed';
                  final errText = (d['error'] ?? '').toString();
                  return Card(
                    child: ListTile(
                      leading: Icon(failed ? Icons.error_outline : icon, size: 30, color: failed ? const Color(0xFFB91C1C) : null),
                      title: Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
                      subtitle: subtitle == null ? null : Text(subtitle!(d), maxLines: failed ? 3 : null, overflow: failed ? TextOverflow.ellipsis : null),
                      trailing: failed
                          ? IconButton(tooltip: 'نسخ الخطأ', icon: const Icon(Icons.copy), onPressed: () => copyErrorText(context, errText.isEmpty ? 'فشل التسجيل بدون تفاصيل' : errText))
                          : (ok ? const Icon(Icons.chevron_left) : const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))),
                      onTap: failed
                          ? () => showErrorWithCopy(context, title: 'سبب فشل التسجيل', text: errText.isEmpty ? 'فشل التسجيل بدون تفاصيل' : errText)
                          : (ok ? () => onOpen(docs[i].id, title) : null),
                    ),
                  );
                },
              );
        if (header == null) return list;
        return Column(children: [header!, Expanded(child: list)]);
      },
    );
  }
}

class _TopButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _TopButton(this.icon, this.label, this.onTap);
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
        child: ElevatedButton.icon(onPressed: onTap, icon: Icon(icon), label: Text(label)),
      );
}

/// شاشة دخول الاجتماع: تفتح الاجتماع داخل التطبيق مباشرة (من زر المجموعة أو من رابط المنصة fahmny://group/..).
class GroupSessionScreen extends StatefulWidget {
  final String groupId;
  final String sessionId;
  const GroupSessionScreen({super.key, required this.groupId, required this.sessionId});

  @override
  State<GroupSessionScreen> createState() => _GroupSessionScreenState();
}

class _GroupSessionScreenState extends State<GroupSessionScreen> {
  bool _joining = false;
  String? _error;
  bool _recordHint = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _join());
  }

  Future<void> _join() async {
    if (_joining) return;
    if (GroupsService.joinBusy) {
      // صفحة مكررة (ضغطة مزدوجة أو رابط): أغلقها ولا تفتح غرفة ثانية
      if (mounted && context.canPop()) context.pop();
      return;
    }
    setState(() { _joining = true; _error = null; });
    var finished = false;
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) throw Exception('سجّل الدخول أولًا');
      final profile = await FirestoreService().getUserProfile(user.uid);
      final hint = await GroupsService().joinSession(
        context: context,
        groupId: widget.groupId,
        sessionId: widget.sessionId,
        displayName: (profile == null || profile.name.isEmpty) ? 'مستخدم' : profile.name,
        email: profile?.email,
        avatar: profile?.photoUrl,
      );
      if (mounted) setState(() => _recordHint = hint);
      finished = true;
    } catch (e, st) {
      if (e is! FirebaseFunctionsException) ErrorCenter.instance.report(e, where: 'دخول الجلسة المباشرة', stack: st);
      if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _joining = false);
    }
    // بعد انتهاء الغرفة نرجع للمجموعة بدل البقاء على صفحة فيها زر «دخول الاجتماع» (كانت تبدو كدخول متكرر)
    if (finished && mounted) {
      if (context.canPop()) { context.pop(); } else { context.go('/group/${widget.groupId}'); }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('الجلسة المباشرة')),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.video_call, size: 80),
              const SizedBox(height: 12),
              if (_joining) const CircularProgressIndicator(),
              if (_error != null) Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.red))),
              if (_recordHint) const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: Text('هذه الجلسة مسجلة تلقائيًا: يبدأ التسجيل مع الاجتماع ويُضاف إلى «الجلسات المسجلة» بعد إنهائه للجميع.', textAlign: TextAlign.center)),
              const SizedBox(height: 12),
              FilledButton.icon(onPressed: _joining ? null : _join, icon: const Icon(Icons.play_arrow), label: const Text('دخول الاجتماع')),
              TextButton(onPressed: () => context.canPop() ? context.pop() : context.go('/home'), child: const Text('رجوع')),
            ],
          ),
        ),
      ),
    );
  }
}


/// عند فتح قسم «الجلسات المسجلة»: يطلب من السيرفر فحص التسجيلات التي بانتظار وصول الملف إلى التخزين وتحويلها إلى «جاهزة».
class _RefreshOnOpen extends StatefulWidget {
  final String groupId;
  final Widget child;
  const _RefreshOnOpen({required this.groupId, required this.child});
  @override
  State<_RefreshOnOpen> createState() => _RefreshOnOpenState();
}

class _RefreshOnOpenState extends State<_RefreshOnOpen> {
  @override
  void initState() {
    super.initState();
    FirebaseFunctions.instanceFor(region: 'us-central1').httpsCallable('refreshGroupRecordings').call<Map<String, dynamic>>({'groupId': widget.groupId}).then((_) {}, onError: (Object _) {});
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
