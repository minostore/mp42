import 'dart:async';

import '../widgets/post_session_prompt.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../widgets/smart_image.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:video_player/video_player.dart';

import '../data/categories_tree.dart';
import '../theme/app_theme.dart';
import '../widgets/category_picker.dart';
import '../widgets/user_avatar.dart';
import '../services/api_functions.dart';
import '../services/gender_rules.dart';
import '../widgets/rating_inline.dart';
import '../widgets/ratings_section.dart';
import '../widgets/verified_badge.dart';
import 'hub_common.dart';

final _db = FirebaseFirestore.instance;

/// رسالة تحميل بتقول المجموعة (Collection) والعملية والسبب بدل رسالة عامة.
String _loadError(Object? e, {required String collection, required String operation}) {
  final t = '${e ?? ''}';
  final head = 'تعذر $operation من مجموعة $collection';
  if (t.contains('permission-denied')) {
    return '$head: لا توجد صلاحية قراءة (permission-denied).\n$t';
  }
  if (t.contains('failed-precondition') || t.contains('index')) {
    return '$head: الاستعلام محتاج فهرس في Firestore (failed-precondition).\n$t';
  }
  if (t.contains('unavailable') || t.contains('network')) {
    return '$head: تعذر الاتصال بالخدمة (unavailable).\n$t';
  }
  if (t.contains('unauthenticated')) {
    return '$head: الجلسة منتهية، سجّل الدخول من جديد (unauthenticated).\n$t';
  }
  return '$head.\n$t';
}

// ======================= تصفح المفهمين =======================
class MufhemsScreen extends StatefulWidget {
  final bool embedded;
  const MufhemsScreen({super.key, this.embedded = false});
  @override
  State<MufhemsScreen> createState() => _MufhemsScreenState();
}

class _MufhemsScreenState extends State<MufhemsScreen> {
  String _q = '';
  Viewer? _viewer;

  /// استعلامان منفصلان (role == mufhem) و(mode == mofahhem) ودمجهم في العميل:
  /// OR على حقلين في Firestore محتاج فهرس مركّب، وكل استعلام هنا على حقل واحد فمش محتاج أي فهرس.
  Stream<List<QueryDocumentSnapshot<Map<String, dynamic>>>> _mufhemsStream() {
    final col = _db.collection('users');
    final byRole = col.where('role', isEqualTo: 'mufhem').snapshots();
    final byMode = col.where('mode', isEqualTo: 'mofahhem').snapshots();
    late StreamController<List<QueryDocumentSnapshot<Map<String, dynamic>>>> ctrl;
    QuerySnapshot<Map<String, dynamic>>? latestRole;
    QuerySnapshot<Map<String, dynamic>>? latestMode;
    StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? sub1;
    StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? sub2;

    void emit() {
      final a = latestRole, b = latestMode;
      if (a == null || b == null || ctrl.isClosed) return;
      final byId = <String, QueryDocumentSnapshot<Map<String, dynamic>>>{};
      for (final snap in [a, b]) {
        for (final d in snap.docs) {
          byId[d.id] = d;
        }
      }
      ctrl.add(byId.values.toList());
    }

    ctrl = StreamController<List<QueryDocumentSnapshot<Map<String, dynamic>>>>(
      onListen: () {
        sub1 = byRole.listen((s) {
          latestRole = s;
          emit();
        }, onError: ctrl.addError);
        sub2 = byMode.listen((s) {
          latestMode = s;
          emit();
        }, onError: ctrl.addError);
      },
      onCancel: () async {
        await sub1?.cancel();
        await sub2?.cancel();
      },
    );
    return ctrl.stream;
  }

  @override
  void initState() {
    super.initState();
    // بند 50: المستفهم لا يرى المفهمين من الجنس الآخر (فلتر صامت)
    GenderRules.viewer().then((v) {
      if (mounted) setState(() => _viewer = v);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: widget.embedded ? null : AppBar(title: const Text('تصفح المفهمين')),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
          child: TextField(
            onChanged: (v) => setState(() => _q = v.trim()),
            decoration: const InputDecoration(hintText: 'ابحث بالاسم أو التخصص...', prefixIcon: Icon(Icons.search)),
          ),
        ),
        Expanded(
          child: StreamBuilder<List<QueryDocumentSnapshot<Map<String, dynamic>>>>(
            stream: _mufhemsStream(),
            builder: (context, snap) {
              if (snap.hasError) return EmptyHint(icon: Icons.error_outline, text: _loadError(snap.error, collection: 'users', operation: 'تحميل قائمة المفهمين'));
              if (!snap.hasData) return const Center(child: CircularProgressIndicator());
              final docs = (snap.data ?? const <QueryDocumentSnapshot<Map<String, dynamic>>>[]).where((d) {
                final m = d.data();
                // كل المفهمين يظهرون (اعتماد الصورة لا يخفي الحساب)؛ المحظورون فقط يُستثنون
                if (m['status'] == 'banned' || m['isBanned'] == true) return false;
                if (m['role'] == 'mustafhem') return false; // حوّل حسابه لمستفهم
                if (_viewer?.hides((m['gender'] ?? '').toString()) ?? false) return false;
                if (_q.isEmpty) return true;
                return '${m['fullName'] ?? m['name']} ${m['specialization']}'.contains(_q);
              }).toList();
              if (docs.isEmpty) return const EmptyHint(icon: Icons.people_outline, text: 'لا يوجد مفهمون مطابقون');
              return ListView.separated(
                padding: const EdgeInsets.fromLTRB(14, 6, 14, 24),
                itemCount: docs.length,
                separatorBuilder: (_, __) => const SizedBox(height: 10),
                itemBuilder: (_, i) {
                  final m = docs[i].data();
                  final pic = (m['profilePictureUrl'] ?? '').toString();
                  return Card(
                    child: ListTile(
                      onTap: () => context.push('/mufhems/${docs[i].id}'),
                      leading: UserAvatar(photoUrl: pic, gender: (m['gender'] ?? '').toString(), radius: 26),
                      title: Row(children: [
                        Flexible(child: Text((m['fullName'] ?? 'مفهم').toString(), style: const TextStyle(fontWeight: FontWeight.w800))),
                        if (isVerifiedUser(m)) const VerifiedBadge(size: 18),
                      ]),
                      subtitle: Text((m['specialization'] ?? '').toString()),
                      trailing: const Icon(Icons.chevron_left),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ]),
    );
  }
}

// ======================= ملف المفهم =======================
class MufhemProfileScreen extends StatelessWidget {
  final String mufhemId;
  const MufhemProfileScreen({super.key, required this.mufhemId});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('ملف المفهم')),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: _db.collection('users').doc(mufhemId).snapshots(),
        builder: (context, snap) {
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final m = snap.data!.data();
          if (m == null) return const EmptyHint(icon: Icons.person_off, text: 'الحساب غير موجود');
          final pic = (m['profilePictureUrl'] ?? '').toString();
          return ListView(padding: const EdgeInsets.all(16), children: [
            Center(child: UserAvatar(photoUrl: pic, gender: (m['gender'] ?? '').toString(), radius: 48)),
            const SizedBox(height: 10),
            Center(
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text((m['fullName'] ?? 'مفهم').toString(), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
                if (isVerifiedUser(m)) const VerifiedBadge(size: 22),
              ]),
            ),
            if ((m['specialization'] ?? '').toString().isNotEmpty) Center(child: Text(m['specialization'].toString(), style: const TextStyle(color: AppColors.muted))),
            const SizedBox(height: 8),
            _RatingSummary(rating: (m['rating'] is num) ? (m['rating'] as num).toDouble() : 0, count: (m['ratingCount'] is num) ? (m['ratingCount'] as num).toInt() : 0),
            if ((m['bio'] ?? '').toString().isNotEmpty) ...[
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(color: AppColors.paperDim, borderRadius: BorderRadius.circular(14)),
                child: Text(m['bio'].toString(), style: const TextStyle(height: 1.7)),
              ),
            ],
            const SizedBox(height: 20),
            const Text('أعمال المفهم', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
            const SizedBox(height: 8),
            _PublicWorksCourses(
              publicId: (m['publicId'] ?? '').toString(),
              fallback: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: _db.collection('portfolio').where('mufhemId', isEqualTo: mufhemId).where('status', isEqualTo: 'approved').snapshots(),
                builder: (context, w) {
                  final works = w.data?.docs ?? [];
                  if (works.isEmpty) return const EmptyHint(icon: Icons.video_library_outlined, text: 'لا توجد أعمال منشورة بعد');
                  return _WorksGrid(works: works);
                },
              ),
            ),
            RatingsSection(mufhemId: mufhemId),
          ]);
        },
      ),
    );
  }
}

// ======================= تصفح أعمال المفهمين =======================
class PortfolioScreen extends StatefulWidget {
  final bool embedded;
  const PortfolioScreen({super.key, this.embedded = false});
  @override
  State<PortfolioScreen> createState() => _PortfolioScreenState();
}

class _PortfolioScreenState extends State<PortfolioScreen> {
  CategoryChoice _cat = const CategoryChoice();
  Viewer? _viewer;
  Map<String, String> _genders = const {};

  @override
  void initState() {
    super.initState();
    _loadViewer();
  }

  Future<void> _loadViewer() async {
    final v = await GenderRules.viewer();
    Map<String, String> genders = const {};
    if (v != null && v.isMustafhem && v.gender.isNotEmpty) {
      try {
        genders = await GenderRules.mufhemGenders();
      } catch (_) {
        genders = const {};
      }
    }
    if (!mounted) return;
    setState(() {
      _viewer = v;
      _genders = genders;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: widget.embedded ? null : AppBar(title: const Text('أعمال المفهمين')),
      floatingActionButton: const _AddWorkFab(),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _db.collection('portfolio').where('status', isEqualTo: 'approved').snapshots(),
        builder: (context, snap) {
          if (snap.hasError) return EmptyHint(icon: Icons.error_outline, text: _loadError(snap.error, collection: 'portfolio', operation: 'تحميل أعمال المفهمين'));
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final all = snap.data!.docs.where((d) => !(_viewer?.hides(_genders[(d.data()['mufhemId'] ?? '').toString()] ?? '') ?? false)).toList()
            ..sort((a, b) => (parseDate(b['createdAt']) ?? DateTime(2000)).compareTo(parseDate(a['createdAt']) ?? DateTime(2000)));
          final shown = all.where((d) => _cat.matches(d.data())).toList();
          return Column(children: [
            const SizedBox(height: 8),
            CategoryFilterButton(value: _cat, onChanged: (c) => setState(() => _cat = c)),
            Expanded(
              child: shown.isEmpty
                  ? const EmptyHint(icon: Icons.video_library_outlined, text: 'لا توجد أعمال منشورة حاليًا')
                  : SingleChildScrollView(padding: const EdgeInsets.all(12), child: _WorksGrid(works: shown)),
            ),
          ]);
        },
      ),
    );
  }
}

class _WorksGrid extends StatelessWidget {
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> works;
  const _WorksGrid({required this.works});

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: works.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 2, mainAxisSpacing: 10, crossAxisSpacing: 10, childAspectRatio: .82),
      itemBuilder: (_, i) {
        final w = works[i].data();
        final thumb = (w['thumbnailUrl'] ?? '').toString();
        return InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => context.push('/portfolio/${works[i].id}'),
          child: Card(
            clipBehavior: Clip.antiAlias,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Stack(fit: StackFit.expand, children: [
                  thumb.isEmpty ? Container(color: AppColors.paperDim) : SmartImage(thumb, fit: BoxFit.cover),
                  if (w['mediaType'] == 'video') const Center(child: Icon(Icons.play_circle_fill, color: Colors.white, size: 40)),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.all(10),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text((w['title'] ?? '').toString(), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 2),
                  Text(CategoryChoice.fromMap(w).label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: AppColors.muted)),
                ]),
              ),
            ]),
          ),
        );
      },
    );
  }
}

// ======================= تفاصيل العمل =======================
class PortfolioDetailScreen extends StatefulWidget {
  final String workId;
  const PortfolioDetailScreen({super.key, required this.workId});
  @override
  State<PortfolioDetailScreen> createState() => _PortfolioDetailScreenState();
}

class _PortfolioDetailScreenState extends State<PortfolioDetailScreen> {
  VideoPlayerController? _video;
  String? _loadedUrl;
  bool _endShown = false;

  Future<void> _initVideo(String url) async {
    if (_loadedUrl == url) return;
    _loadedUrl = url;
    final c = VideoPlayerController.networkUrl(Uri.parse(url));
    await c.initialize();
    if (!mounted) { await c.dispose(); return; }
    c.addListener(() {
      final v = c.value;
      if (!_endShown && mounted && v.duration.inMilliseconds > 0 && !v.isPlaying && v.position.inMilliseconds >= v.duration.inMilliseconds - 500) {
        _endShown = true;
        showAskNowPrompt(context, secondLabel: 'ليس الآن').then((r) {
          if (!mounted) return;
          if (r == 'ask') context.push('/requests/new');
        });
      }
    });
    setState(() => _video = c);
  }

  @override
  void dispose() {
    _video?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('تفاصيل العمل')),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: _db.collection('portfolio').doc(widget.workId).snapshots(),
        builder: (context, snap) {
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final w = snap.data!.data();
          if (w == null) return const EmptyHint(icon: Icons.search_off, text: 'العمل غير موجود');
          final media = (w['mediaUrl'] ?? '').toString();
          final isVideo = w['mediaType'] == 'video';
          if (isVideo && media.isNotEmpty) _initVideo(media);
          final c = _video;
          return ListView(children: [
            AspectRatio(
              aspectRatio: 16 / 9,
              child: isVideo
                  ? (c != null && c.value.isInitialized
                      ? GestureDetector(
                          onTap: () => setState(() => c.value.isPlaying ? c.pause() : c.play()),
                          child: Stack(alignment: Alignment.center, children: [
                            VideoPlayer(c),
                            if (!c.value.isPlaying) const Icon(Icons.play_circle_fill, color: Colors.white, size: 64),
                            Positioned(bottom: 0, left: 0, right: 0, child: VideoProgressIndicator(c, allowScrubbing: true, colors: const VideoProgressColors(playedColor: AppColors.accent))),
                          ]),
                        )
                      : Container(color: Colors.black, child: const Center(child: CircularProgressIndicator())))
                  : (media.isEmpty ? Container(color: AppColors.paperDim) : SmartImage(media, fit: BoxFit.cover)),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text((w['title'] ?? '').toString(), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
                const SizedBox(height: 6),
                if ((w['category'] ?? '').toString().isNotEmpty) Chip(label: Text(CategoryChoice.fromMap(w).label), backgroundColor: AppColors.primaryLight),
                const SizedBox(height: 8),
                Text((w['description'] ?? '').toString(), style: const TextStyle(height: 1.7)),
                const SizedBox(height: 16),
                if ((w['mufhemId'] ?? '').toString().isNotEmpty)
                  StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                    stream: _db.collection('users').doc(w['mufhemId'].toString()).snapshots(),
                    builder: (context, u) {
                      final m = u.data?.data();
                      if (m == null) return const SizedBox.shrink();
                      final pic = (m['profilePictureUrl'] ?? '').toString();
                      return Card(
                        child: ListTile(
                          onTap: () => context.push('/mufhems/${w['mufhemId']}'),
                          leading: UserAvatar(photoUrl: pic, gender: (m['gender'] ?? '').toString(), radius: 20),
                          title: Text((m['fullName'] ?? 'مفهم').toString(), style: const TextStyle(fontWeight: FontWeight.w800)),
                          subtitle: const Text('عرض ملف المفهم'),
                          trailing: const Icon(Icons.chevron_left),
                        ),
                      );
                    },
                  ),
              ]),
            ),
          ]);
        },
      ),
    );
  }
}


/// زر «إضافة عمل» — للمُفهّم فقط.
class _AddWorkFab extends StatelessWidget {
  const _AddWorkFab();
  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return const SizedBox.shrink();
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance.collection('users').doc(uid).snapshots(),
      builder: (context, s) {
        final m = s.data?.data() ?? const <String, dynamic>{};
        if (m['role'] != 'mufhem' && m['mode'] != 'mofahhem') return const SizedBox.shrink();
        return FloatingActionButton.extended(
          onPressed: () => context.push('/portfolio/new'),
          icon: const Icon(Icons.add),
          label: const Text('إضافة عمل'),
        );
      },
    );
  }
}


/// أعمال وكورسات المفهم من الخادم (getPublicProfile)، وعند الفشل نعرض الأعمال من Firestore كما كانت.
class _PublicWorksCourses extends StatefulWidget {
  final String publicId;
  final Widget fallback;
  const _PublicWorksCourses({required this.publicId, required this.fallback});
  @override
  State<_PublicWorksCourses> createState() => _PublicWorksCoursesState();
}

class _PublicWorksCoursesState extends State<_PublicWorksCourses> {
  Future<Map<String, dynamic>>? _f;

  @override
  void initState() {
    super.initState();
    if (widget.publicId.isNotEmpty) {
      _f = FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('getPublicProfile')
          .call<Map<String, dynamic>>({'publicId': widget.publicId, 'worksLimit': 30, 'coursesLimit': 30}).then((r) => r.data);
    }
  }

  @override
  Widget build(BuildContext context) {
    final f = _f;
    if (f == null) return widget.fallback;
    return FutureBuilder<Map<String, dynamic>>(
      future: f,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) return const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()));
        if (snap.hasError || snap.data == null) return widget.fallback;
        final d = snap.data!;
        final works = (d['works'] is List) ? (d['works'] as List).whereType<Map>().toList() : <Map>[];
        final courses = (d['courses'] is List) ? (d['courses'] as List).whereType<Map>().toList() : <Map>[];
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (works.isEmpty) const EmptyHint(icon: Icons.video_library_outlined, text: 'لا توجد أعمال منشورة بعد'),
          for (final w in works)
            Card(
              clipBehavior: Clip.antiAlias,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if ((w['mediaType'] ?? '').toString() != 'video' && (w['mediaUrl'] ?? '').toString().isNotEmpty)
                  CachedNetworkImage(imageUrl: w['mediaUrl'].toString(), height: 180, width: double.infinity, fit: BoxFit.cover, errorWidget: (_, __, ___) => const SizedBox(height: 60, child: Center(child: Icon(Icons.broken_image_outlined)))),
                if ((w['mediaType'] ?? '').toString() == 'video')
                  Container(height: 70, color: AppColors.paperDim, child: const Center(child: Icon(Icons.play_circle_outline, size: 36))),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text((w['title'] ?? '').toString(), style: const TextStyle(fontWeight: FontWeight.w800)),
                    if ((w['description'] ?? '').toString().isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(w['description'].toString(), maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppColors.muted))),
                  ]),
                ),
              ]),
            ),
          const SizedBox(height: 20),
          const Text('كورسات المفهم', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
          const SizedBox(height: 8),
          if (courses.isEmpty) const EmptyHint(icon: Icons.menu_book_outlined, text: 'لا توجد كورسات منشورة بعد'),
          for (final c in courses)
            Card(
              clipBehavior: Clip.antiAlias,
              child: ListTile(
                onTap: () => context.push('/course/${c['id']}'),
                leading: (c['coverUrl'] ?? '').toString().isEmpty
                    ? const Icon(Icons.menu_book_outlined, size: 36)
                    : ClipRRect(borderRadius: BorderRadius.circular(8), child: CachedNetworkImage(imageUrl: c['coverUrl'].toString(), width: 56, height: 56, fit: BoxFit.cover, errorWidget: (_, __, ___) => const Icon(Icons.menu_book_outlined))),
                title: Text((c['title'] ?? '').toString(), style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Text('${c['promotionalPrice'] ?? c['price'] ?? 0} ج.م  •  ${c['studentsCount'] ?? 0} طالب'),
                trailing: const Icon(Icons.chevron_left),
              ),
            ),
        ]);
      },
    );
  }
}

/// ملخص التقييم بالنجوم تحت اسم المفهم.
class _RatingSummary extends StatelessWidget {
  final double rating;
  final int count;
  const _RatingSummary({required this.rating, required this.count});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 1; i <= 5; i++)
          Icon(
            rating >= i - 0.25 ? Icons.star_rounded : (rating >= i - 0.75 ? Icons.star_half_rounded : Icons.star_border_rounded),
            color: AppColors.gold,
            size: 20,
          ),
        const SizedBox(width: 6),
        Text(
          count > 0 ? '${rating.toStringAsFixed(1)} ($count تقييم)' : kNoRatingText,
          style: const TextStyle(color: AppColors.muted, fontSize: 12.5, fontWeight: FontWeight.w700),
        ),
      ],
    );
  }
}

