import '../widgets/post_session_prompt.dart';
import '../services/api_functions.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../data/categories_tree.dart';
import '../services/gender_rules.dart';
import '../services/offer_rules.dart';
import '../services/offers_service.dart';
import '../services/pricing_service.dart';
import '../widgets/session_choice_fields.dart';
import '../theme/app_theme.dart';
import '../widgets/category_picker.dart';
import '../widgets/user_avatar.dart';
import '../widgets/rating_prompt_card.dart';
import '../widgets/identity_gate.dart';
import 'hub_common.dart';

CollectionReference<Map<String, dynamic>> get _istifhams => FirebaseFirestore.instance.collection('istifhams');

const Map<String, String> _offerStatusLabels = {
  'pending': 'بانتظار القبول',
  'accepted': 'مقبول',
  'rejected': 'مرفوض',
  'declined': 'مرفوض',
  'expired': 'منتهي',
};

/// شارة حالة العرض (تظهر لصاحب الاستفهام وفي «عروضي»).
Widget _offerBadge(String s) {
  final label = _offerStatusLabels[s] ?? (s.isEmpty ? 'غير محدد' : s);
  Color bg = const Color(0xFFFFF4E5);
  Color fg = const Color(0xFFB26A00);
  if (s == 'accepted') {
    bg = const Color(0xFFDCFCE7);
    fg = const Color(0xFF15803D);
  } else if (s == 'rejected' || s == 'declined' || s == 'expired') {
    bg = const Color(0xFFFEE2E2);
    fg = const Color(0xFFB91C1C);
  }
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
    child: Text(label, style: TextStyle(color: fg, fontWeight: FontWeight.w800, fontSize: 11.5)),
  );
}

// ======================= تصفح الاستفهامات =======================
class BrowseRequestsScreen extends StatefulWidget {
  final bool embedded; // داخل تبويب «الاستفهامات» بدون شريط علوي
  const BrowseRequestsScreen({super.key, this.embedded = false});
  @override
  State<BrowseRequestsScreen> createState() => _BrowseRequestsScreenState();
}

class _BrowseRequestsScreenState extends State<BrowseRequestsScreen> {
  String _q = '';
  CategoryChoice _cat = const CategoryChoice();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: widget.embedded ? null : AppBar(title: const Text('تصفح الاستفهامات')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => context.push('/requests/new'),
        icon: const Icon(Icons.add),
        label: const Text('طرح استفهام جديد'),
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
          child: TextField(
            onChanged: (v) => setState(() => _q = v.trim()),
            decoration: const InputDecoration(hintText: 'ابحث في الاستفهامات...', prefixIcon: Icon(Icons.search)),
          ),
        ),
        CategoryFilterButton(value: _cat, onChanged: (c) => setState(() => _cat = c)),
        Expanded(
          child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: _istifhams.where('status', isEqualTo: 'active').limit(100).snapshots(),
            builder: (context, snap) {
              if (snap.hasError) return EmptyHint(icon: Icons.error_outline, text: 'تعذر تحميل الاستفهامات\n${snap.error}');
              if (!snap.hasData) return const Center(child: CircularProgressIndicator());
              final docs = snap.data!.docs.where((d) {
                final m = d.data();
                if (!_cat.matches(m)) return false;
                if (_q.isEmpty) return true;
                return '${m['title']} ${m['description']} ${m['category']} ${m['categorySub']} ${m['categoryOpt']} ${m['categoryCustom']}'.contains(_q);
              }).toList()
                ..sort((a, b) => (parseDate(b['createdAt']) ?? DateTime(2000)).compareTo(parseDate(a['createdAt']) ?? DateTime(2000)));
              if (docs.isEmpty) return const EmptyHint(icon: Icons.help_outline, text: 'لا توجد استفهامات مفتوحة حاليًا');
              return ListView.separated(
                padding: const EdgeInsets.fromLTRB(14, 6, 14, 90),
                itemCount: docs.length,
                separatorBuilder: (_, __) => const SizedBox(height: 10),
                itemBuilder: (_, i) => RequestCard(id: docs[i].id, data: docs[i].data()),
              );
            },
          ),
        ),
      ]),
    );
  }
}

class RequestCard extends StatelessWidget {
  final String id;
  final Map<String, dynamic> data;
  final String? me;
  const RequestCard({super.key, required this.id, required this.data, this.me});

  @override
  Widget build(BuildContext context) {
    final status = (data['status'] ?? '').toString();
    final who = me != null && data['mustafhemId'] == me ? (data['mufhemName'] ?? 'بانتظار مفهم') : (data['mustafhemName'] ?? '');
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => context.push('/requests/$id'),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text((data['title'] ?? '').toString(), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppColors.primaryDark))),
              StatusChip(status),
            ]),
            const SizedBox(height: 6),
            Text((data['description'] ?? '').toString(), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppColors.muted, height: 1.5)),
            const SizedBox(height: 8),
            Wrap(spacing: 14, runSpacing: 4, children: [
              _meta(Icons.person_outline, who.toString()),
              _meta(Icons.access_time, 'منذ ${timeAgo(data['createdAt'])}'),
              if ((data['category'] ?? '').toString().isNotEmpty) _meta(Icons.category_outlined, CategoryChoice.fromMap(data).leaf),
            ]),
          ]),
        ),
      ),
    );
  }

  Widget _meta(IconData i, String t) => Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(i, size: 14, color: AppColors.muted),
        const SizedBox(width: 4),
        Text(t, style: const TextStyle(fontSize: 12, color: AppColors.muted)),
      ]);
}

// ======================= استفهاماتي =======================
class MyRequestsScreen extends StatelessWidget {
  final bool embedded;
  const MyRequestsScreen({super.key, this.embedded = false});

  static const _tabs = <(String, String)>[
    ('pending_approval', 'المراجعة'),
    ('active', 'الانتظار'),
    ('accepted', 'المقبولة'),
    ('paid', 'المدفوعة'),
    ('completed', 'المكتملة'),
    ('canceled', 'الملغية'),
  ];

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return const Scaffold(body: Center(child: Text('سجّل الدخول أولًا')));
    return DefaultTabController(
      length: _tabs.length,
      child: Scaffold(
        appBar: embedded
            ? PreferredSize(
                preferredSize: const Size.fromHeight(48),
                child: Material(color: Colors.white, child: TabBar(isScrollable: true, tabs: [for (final t in _tabs) Tab(text: t.$2)])),
              )
            : AppBar(
                title: const Text('استفهاماتي'),
                bottom: TabBar(isScrollable: true, tabs: [for (final t in _tabs) Tab(text: t.$2)]),
              ),
        floatingActionButton: embedded
            ? null
            : FloatingActionButton.extended(
                onPressed: () => context.push('/requests/new'),
                icon: const Icon(Icons.add),
                label: const Text('طرح استفهام'),
              ),
        body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: _istifhams.where('mustafhemId', isEqualTo: uid).limit(50).snapshots(),
          builder: (context, a) => StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: _istifhams.where('mufhemId', isEqualTo: uid).limit(50).snapshots(),
            builder: (context, b) {
              if (!a.hasData && !b.hasData) return const Center(child: CircularProgressIndicator());
              final map = <String, Map<String, dynamic>>{};
              for (final d in [...?a.data?.docs, ...?b.data?.docs]) {
                map[d.id] = d.data();
              }
              final all = map.entries.toList()
                ..sort((x, y) => (parseDate(y.value['createdAt']) ?? DateTime(2000)).compareTo(parseDate(x.value['createdAt']) ?? DateTime(2000)));
              return TabBarView(children: [
                for (final t in _tabs)
                  Builder(builder: (_) {
                    final items = all.where((e) => e.value['status'] == t.$1).toList();
                    if (items.isEmpty) return const EmptyHint(icon: Icons.assignment_outlined, text: 'لا توجد استفهامات في هذا القسم حاليًا');
                    return ListView.separated(
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 90),
                      itemCount: items.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 10),
                      itemBuilder: (_, i) => RequestCard(id: items[i].key, data: items[i].value, me: uid),
                    );
                  }),
              ]);
            },
          ),
        ),
      ),
    );
  }
}

// ======================= تفاصيل الاستفهام =======================
class RequestDetailScreen extends StatelessWidget {
  final String requestId;
  const RequestDetailScreen({super.key, required this.requestId});

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    return Scaffold(
      appBar: AppBar(title: const Text('تفاصيل الاستفهام')),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: _istifhams.doc(requestId).snapshots(),
        builder: (context, snap) {
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final r = snap.data!.data();
          if (r == null) return const EmptyHint(icon: Icons.search_off, text: 'الاستفهام غير موجود');
          final status = (r['status'] ?? '').toString();
          final isOwner = uid != null && r['mustafhemId'] == uid;
          return StreamBuilder<String>(
            stream: uid == null ? const Stream.empty() : watchWebRole(uid),
            builder: (context, roleSnap) {
              final isMufhem = roleSnap.data == 'mufhem';
              return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                // الترتيب على createdAt بيتم هنا بعد تحويل القيمة لتاريخ فعلي، لأن القيم
                // القديمة محفوظة محليًا بدون منطقة زمنية والقيم الجديدة UTC بـZ.
                stream: _istifhams.doc(requestId).collection('offers').snapshots(),
                builder: (context, offersSnap) {
                  final offers = [...?offersSnap.data?.docs]..sort((a, b) {
                    final da = parseDate(a.data()['createdAt']) ?? DateTime.fromMillisecondsSinceEpoch(0);
                    final db = parseDate(b.data()['createdAt']) ?? DateTime.fromMillisecondsSinceEpoch(0);
                    return db.compareTo(da);
                  });
                  QueryDocumentSnapshot<Map<String, dynamic>>? mine;
                  for (final o in offers) {
                    if (o.data()['mufhemId'] == uid) mine = o;
                  }
                  return ListView(padding: const EdgeInsets.all(16), children: [
                    Row(children: [
                      if ((r['category'] ?? '').toString().isNotEmpty)
                        Flexible(child: Chip(label: Text(CategoryChoice.fromMap(r).label, overflow: TextOverflow.ellipsis), backgroundColor: AppColors.primaryLight)),
                      const Spacer(),
                      StatusChip(status),
                    ]),
                    Text((r['title'] ?? '').toString(), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, height: 1.4)),
                    const SizedBox(height: 4),
                    Text('${r['mustafhemName'] ?? ''} • منذ ${timeAgo(r['createdAt'])}', style: const TextStyle(color: AppColors.muted, fontSize: 12)),
                    const SizedBox(height: 16),
                    _section('تفاصيل الاستفهام', Icons.description_outlined, (r['description'] ?? '').toString()),
                    if ((r['goal'] ?? '').toString().isNotEmpty) _section('الهدف المرجو تحقيقه', Icons.flag_outlined, (r['goal'] ?? '').toString()),
                    if (r['meetingTime'] != null) _section('الموعد المقترح', Icons.event, prettyDateTime(r['meetingTime'])),
                    const SizedBox(height: 8),
                    // المفهم: تقديم عرض
                    if (!isOwner && isMufhem && status == 'active' && uid != null)
                      FutureBuilder<String?>(
                        future: GenderRules.offerBlockReason(mufhemUid: uid, mustafhemUid: (r['mustafhemId'] ?? '').toString()),
                        builder: (context, g) {
                          if (g.connectionState != ConnectionState.done) return const LinearProgressIndicator();
                          final reason = g.data;
                          if (reason != null) {
                            // زر غير قابل للضغط، لونه باهت، وتحته سبب المنع
                            return Column(children: [
                              Opacity(
                                opacity: .45,
                                child: ElevatedButton.icon(onPressed: null, icon: const Icon(Icons.bolt), label: const Text('قدّم عرضك الآن')),
                              ),
                              const SizedBox(height: 6),
                              Text(reason, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFB91C1C), fontWeight: FontWeight.w700)),
                            ]);
                          }
                          return ElevatedButton.icon(
                            onPressed: () async {
                              if (!await ensureIdentityVerified(context, what: 'تقدّم عرض تفهيم')) return;
                              if (context.mounted) context.push('/requests/$requestId/offer');
                            },
                            icon: const Icon(Icons.bolt),
                            label: Text(mine == null ? 'قدّم عرضك الآن' : 'تعديل عرضي'),
                          );
                        },
                      ),
                    if ((isOwner || (uid != null && r['mufhemId'] == uid)) && (status == 'paid' || status == 'completed'))
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          onPressed: () => showSessionComplaintDialog(context, requestId),
                          icon: const Icon(Icons.report_gmailerrorred_outlined),
                          label: const Text('تقديم شكوى على الجلسة'),
                        ),
                      ),
                    if (isOwner && status == 'paid')
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: OutlinedButton.icon(
                          onPressed: () async {
                            try {
                              await FirebaseFunctions.instanceFor(region: 'us-central1').httpsCallable('completeIstifham').call<Map<String, dynamic>>({'requestId': requestId});
                              if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم تأكيد اكتمال الجلسة وتحويل أرباح المفهم')));
                            } on FirebaseFunctionsException catch (e) {
                              if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message ?? 'تعذر التأكيد')));
                            }
                          },
                          icon: const Icon(Icons.check_circle_outline),
                          label: const Text('تأكيد اكتمال الجلسة'),
                        ),
                      ),
                    if (mine != null && !isOwner)
                      Card(
                        color: const Color(0xFFEFF6FF),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            const Text('لقد قدّمت عرضًا بالفعل', style: TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF1D4ED8))),
                            const SizedBox(height: 4),
                            Text((mine.data()['details'] ?? '').toString()),
                            Text('الموعد: ${prettyDateTime(mine.data()['readyAt'])}', style: const TextStyle(color: AppColors.muted, fontSize: 12)),
                          ]),
                        ),
                      ),
                    // دخول المحاضرة بعد الدفع
                    if (status == 'paid' && uid != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: ElevatedButton.icon(
                          onPressed: () => context.push('/meeting/$requestId'),
                          icon: const Icon(Icons.video_call),
                          label: const Text('دخول المحاضرة'),
                        ),
                      ),
                    // صاحب الاستفهام: تقييم الجلسة بعد انتهائها (اختياري، بنود 45-48)
                    if (isOwner && status == 'completed')
                      RatingPromptCard(
                        kind: 'session',
                        istifhamId: requestId,
                        mufhemId: (r['mufhemId'] ?? '').toString(),
                        mufhemName: (r['mufhemName'] ?? '').toString(),
                      ),
                    // صاحب الاستفهام: العروض المقدمة (بتفضل ظاهرة بعد القبول والدفع والاكتمال)
                    if (isOwner && const ['active', 'accepted', 'paid', 'completed'].contains(status)) ...[
                      const SizedBox(height: 18),
                      Text('العروض المقدمة (${offers.length})', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
                      const SizedBox(height: 8),
                      if (offers.isEmpty) const EmptyHint(icon: Icons.hourglass_empty, text: 'لم يصلك أي عرض بعد'),
                      for (final o in offers) _offerCard(context, o.id, o.data(), requestStatus: status),
                    ],
                  ]);
                },
              );
            },
          );
        },
      ),
    );
  }

  Widget _section(String title, IconData icon, String body) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [Icon(icon, size: 18, color: AppColors.primary), const SizedBox(width: 6), Text(title, style: const TextStyle(fontWeight: FontWeight.w800))]),
          const SizedBox(height: 6),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: AppColors.paperDim, borderRadius: BorderRadius.circular(14)),
            child: Text(body, style: const TextStyle(height: 1.7)),
          ),
        ]),
      );

  Future<Map<String, num>> _commission() async {
    try {
      final r = await FirebaseFunctions.instanceFor(region: 'us-central1').httpsCallable('getPlatformCommission').call<dynamic>();
      final d = Map<String, dynamic>.from(r.data as Map);
      return {'teacherPct': (d['teacherPct'] as num?) ?? 10, 'studentPct': (d['studentPct'] as num?) ?? 10};
    } catch (_) {
      return {'teacherPct': 10, 'studentPct': 10};
    }
  }

  String _n(num v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);

  Future<void> _payOffer(BuildContext context, String offerId, Map<String, dynamic> o) async {
    final price = (o['amount'] is num) ? (o['amount'] as num) : 0;
    final c = await _commission();
    if (!context.mounted) return;
    final studentPct = c['studentPct']!;
    final fee = price * studentPct / 100;
    final total = price + fee;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تأكيد الدفع'),
        content: price > 0
            ? Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('سعر الاستفهام: ${_n(price)} ج.م'),
                const SizedBox(height: 4),
                Text('رسوم المنصة (${_n(studentPct)}%): ${_n(fee)} ج.م'),
                const Divider(),
                Text('الإجمالي: ${_n(total)} ج.م', style: const TextStyle(fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                const Text('سيتم خصم الإجمالي من محفظتك. هل تريد المتابعة؟'),
              ])
            : const Text('سيتم خصم سعر الاستفهام ورسوم المنصة من محفظتك. هل تريد المتابعة؟'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('ادفع الآن')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    Future<Map<String, dynamic>> pay({bool approvedSession = false}) async {
      final res = await FirebaseFunctions.instanceFor(region: 'us-central1').httpsCallable('payIstifham').call<Map<String, dynamic>>({
        'requestId': requestId,
        'offerId': offerId,
        if (approvedSession) 'approvedSession': true,
      });
      return Map<String, dynamic>.from(res.data);
    }

    try {
      Map<String, dynamic> data;
      try {
        data = await pay();
      } on FirebaseFunctionsException catch (e) {
        final d = e.details is Map ? Map<String, dynamic>.from(e.details as Map) : const <String, dynamic>{};
        if ((d['code'] ?? '').toString() != 'asker_approval_required' || !context.mounted) rethrow;
        // نوع الجلسة أو مدتها في العرض مختلف عن الطلب: موافقة صريحة قبل الدفع.
        String text = 'نوع الجلسة أو مدتها في هذا العرض يختلف عن طلبك. راجعهما ووافق عليهما قبل الدفع.';
        try {
          final p = await PricingService.instance.sessionPricing();
          final t = p.text('approvalRequired');
          if (t.isNotEmpty) text = t;
        } catch (_) {}
        if (!context.mounted) return;
        final agree = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('تأكيد اختلاف نوع الجلسة أو مدتها'),
            content: Text(text, style: const TextStyle(height: 1.7)),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('أوافق وأكمل الدفع')),
            ],
          ),
        );
        if (agree != true) return;
        data = await pay(approvedSession: true);
      }
      final charged = data['totalCharged'];
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(charged is num ? 'تم الدفع وتأكيد الجلسة. المبلغ المخصوم: ${_n(charged)} ج.م (شامل رسوم المنصة)' : 'تم الدفع وتأكيد الجلسة')));
      }
    } on FirebaseFunctionsException catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message ?? 'تعذر الدفع'), action: SnackBarAction(label: 'شحن المحفظة', onPressed: () => openWebPage(context, '/wallet', inApp: false))));
      }
    }
  }

  Widget _offerCard(BuildContext context, String offerId, Map<String, dynamic> o, {required String requestStatus}) {
    final avatar = (o['mufhemAvatar'] ?? '').toString();
    final offerStatus = (o['status'] ?? '').toString();
    // الدفع متاح على العرض المقبول فقط، ولما يكون الاستفهام في حالة accepted
    final canPay = requestStatus == 'accepted' && offerStatus == 'accepted';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            (o['mufhemId'] ?? '').toString().isEmpty ? UserAvatar(photoUrl: avatar) : UserAvatar.fromUid(o['mufhemId'].toString()),
            const SizedBox(width: 10),
            Expanded(child: InkWell(onTap: () => context.push('/mufhems/${o['mufhemId']}'), child: Text((o['mufhemName'] ?? '').toString(), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)))),
            _offerBadge(offerStatus),
          ]),
          const SizedBox(height: 8),
          Text((o['details'] ?? '').toString(), style: const TextStyle(height: 1.6)),
          const SizedBox(height: 6),
          Text('موعد الجاهزية: ${prettyDateTime(o['readyAt'])}', style: const TextStyle(color: AppColors.muted, fontSize: 12)),
          if (canPay) ...[
            const SizedBox(height: 10),
            ElevatedButton(
              onPressed: () => _payOffer(context, offerId, o),
              child: Text('دفع العرض من المحفظة${(o['amount'] is num && (o['amount'] as num) > 0) ? ' (${o['amount']} ج.م + رسوم)' : ''}'),
            ),
          ],
        ]),
      ),
    );
  }
}

// ======================= تقديم عرض =======================
class MakeOfferScreen extends StatefulWidget {
  final String requestId;
  /// جدول أسعار جاهز للقطات/الاختبارات بدون شبكة.
  final SessionPricing? previewPricing;
  /// مستند الاستفهام جاهز للقطات/الاختبارات بدل الاشتراك على Firestore.
  final Map<String, dynamic>? previewRequest;
  const MakeOfferScreen({super.key, required this.requestId, this.previewPricing, this.previewRequest});
  @override
  State<MakeOfferScreen> createState() => _MakeOfferScreenState();
}

class _MakeOfferScreenState extends State<MakeOfferScreen> {
  final _details = TextEditingController();
  final _price = TextEditingController();
  DateTime? _readyAt;
  bool _saving = false;
  String? _existingId;
  bool _loaded = false;
  /// جدول الأسعار من السيرفر: النوع والمدة والأرضية.
  SessionPricing? _pricing;
  bool _pricingLoading = true;
  String _type = '';
  int? _duration;

  static String _money(num v) => moneyText(v);

  @override
  void initState() {
    super.initState();
    _loadExisting();
    final preview = widget.previewPricing;
    if (preview != null) {
      _pricing = preview;
      _pricingLoading = false;
    } else {
      _loadPricing();
    }
  }

  Future<void> _loadPricing() async {
    try {
      final p = await PricingService.instance.sessionPricing();
      if (!mounted) return;
      setState(() {
        _pricing = p;
        _pricingLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _pricingLoading = false);
    }
  }

  /// النوع والمدة الفعليين: اختيار المفهم، وإلا ما في الطلب، وإلا أول اختيار متاح.
  String _effectiveType(Map<String, dynamic> req) {
    if (_type.isNotEmpty) return _type;
    final t = (req['sessionType'] ?? '').toString();
    if (t.isNotEmpty) return t;
    return _pricing?.types.isNotEmpty == true ? _pricing!.types.first.id : '';
  }

  int? _effectiveDuration(Map<String, dynamic> req) {
    if (_duration != null) return _duration;
    final raw = req['sessionDuration'];
    if (raw is num) return raw.toInt();
    final parsed = int.tryParse('$raw');
    if (parsed != null) return parsed;
    return _pricing?.durations.isNotEmpty == true ? _pricing!.durations.first.minutes : null;
  }

  /// أقل سعر مسموح لهذا العرض كما يرجّعه السيرفر مع الطلب.
  /// ده أعلى من أرضية الجدول لما يكون سعر الطلب نفسه أعلى، فمينفعش يتحسب هنا.
  int? _serverMinOffer(Map<String, dynamic> req) {
    for (final key in const ['minOffer', 'minAllowed', 'sessionMinOffer', 'offerMin']) {
      final v = req[key];
      if (v is num) return v.toInt();
      final parsed = int.tryParse('$v');
      if (parsed != null) return parsed;
    }
    return null;
  }

  @override
  void dispose() {
    _details.dispose();
    _price.dispose();
    super.dispose();
  }

  Future<void> _loadExisting() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid != null) {
      final q = await _istifhams.doc(widget.requestId).collection('offers').where('mufhemId', isEqualTo: uid).limit(1).get();
      if (q.docs.isNotEmpty) {
        _existingId = q.docs.first.id;
        _details.text = (q.docs.first.data()['details'] ?? '').toString();
        _readyAt = parseDate(q.docs.first.data()['readyAt']);
        final a = q.docs.first.data()['amount'];
        if (a is num) _price.text = _money(a);
      }
    }
    if (mounted) setState(() => _loaded = true);
  }

  void _snack(String m) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  Future<void> _submit() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    if (!await ensureIdentityVerified(context, what: 'تقدّم عرض تفهيم')) return;
    if (!mounted) return;
    if (_readyAt == null) {
      _snack('حدّد موعد جاهزيتك للجلسة');
      return;
    }
    final price = double.tryParse(_price.text.trim().replaceAll(',', '.'));
    if (price == null || price <= 0) {
      _snack('اكتب سعر عرضك');
      return;
    }
    final pricing = _pricing;
    if (pricing == null) {
      _snack('جدول الأسعار لم يتحمل بعد. جرّب تاني.');
      return;
    }
    setState(() => _saving = true);
    try {
      final reqSnap = await _istifhams.doc(widget.requestId).get();
      final req = reqSnap.data() ?? const <String, dynamic>{};
      // بنقرا الميزانية من مستند الاستفهام وقت الإرسال كمان، لو اتغيرت بعد ما الشاشة اتفتحت.
      final sessionType = _effectiveType(req);
      final sessionDuration = _effectiveDuration(req);
      if (sessionType.isEmpty || sessionDuration == null) {
        _snack(pricing.chooseBoth);
        if (mounted) setState(() => _saving = false);
        return;
      }
      final reason = await GenderRules.offerBlockReason(
        mufhemUid: user.uid,
        mustafhemUid: (req['mustafhemId'] ?? '').toString(),
      );
      if (reason != null) {
        _snack(reason);
        return;
      }
      // الكتابة كلها على السيرفر: هو اللي بيحدد الحالة والعدّاد والتاريخ،
      // والاسم والصورة بياخدهم من حساب المفهم. مفيش كتابة مباشرة على Firestore.
      final res = await OffersService.instance.submit(
        requestId: widget.requestId,
        amount: price,
        sessionType: sessionType,
        sessionDuration: sessionDuration,
        readyAt: webDateTime(_readyAt!),
        details: _details.text.trim(),
      );
      if (!mounted) return;
      _snack(res.updated ? 'تم تحديث عرضك بنجاح' : 'تم إرسال عرضك بنجاح');
      // بعد ما المفهم يقدّم عرضه (يقبل الاستفهام) نفتح صفحة الاستفهام نفسها، مش صفحة عامة
      context.replace('/requests/${widget.requestId}');
    } catch (e) {
      if (mounted && await showIdentityRequiredIfNeeded(context, e, deniedCounts: true)) return;
      // رسالة السيرفر زي ما هي لو رجع خطأ (مثلاً رفض سعر أقل من ميزانية المستفهم).
      final blocked = GenderRules.serverBlockMessage(e);
      String msg;
      if (blocked != null) {
        msg = blocked;
      } else if (e is FirebaseFunctionsException && (e.message ?? '').trim().isNotEmpty) {
        msg = e.message!.trim();
      } else {
        msg = 'فشل إرسال العرض: $e';
      }
      _snack(msg);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('تقديم عرض تفهيم')),
      body: widget.previewRequest != null
          ? _offerBody(widget.previewRequest!)
          : (!_loaded
              ? const Center(child: CircularProgressIndicator())
              : StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                  stream: _istifhams.doc(widget.requestId).snapshots(),
                  builder: (context, s) {
                    final r = s.data?.data();
                    if (r == null) return const Center(child: CircularProgressIndicator());
                    return _offerBody(r);
                  },
                )),
    );
  }

  Widget _offerBody(Map<String, dynamic> r) {
    // ميزانية المستفهم: القيمة المحفوظة في الاستفهام (قيمة السيرفر) مش قيمة محسوبة في التطبيق.
                final rawBudget = r['amount'] ?? r['originalAmount'];
                final budget = rawBudget is num ? rawBudget.toDouble() : null;
                final pricing = _pricing;
                final reqDuration = _effectiveDuration(r);
                final minOffer = _serverMinOffer(r);
                return ListView(padding: const EdgeInsets.all(16), children: [
                  Card(
                    color: AppColors.primaryDark,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        const Text('أنت تقدّم عرضًا على:', style: TextStyle(color: AppColors.primary, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 6),
                        Text((r['title'] ?? '').toString(), style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800)),
                      ]),
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (_pricingLoading)
                    const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Center(child: CircularProgressIndicator(strokeWidth: 2)))
                  else if (pricing == null)
                    const Text('تعذر تحميل جدول أسعار الجلسات. ارجع وجرّب تاني.', style: TextStyle(color: Colors.red, fontSize: 12.5))
                  else
                    SessionChoiceFields(
                      pricing: pricing,
                      typeId: _effectiveType(r),
                      duration: reqDuration,
                      floorLineKey: 'offerFloorLine',
                      maxDuration: reqDuration,
                      showHints: false,
                      showFloorLine: false,
                      onTypeChanged: (id) => setState(() => _type = id),
                      onDurationChanged: (m) => setState(() => _duration = m),
                    ),
                  const SizedBox(height: 16),
                  const Text('موعد جاهزيتك للجلسة', style: TextStyle(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 6),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final d = await pickDateTime(context);
                      if (d != null) setState(() => _readyAt = d);
                    },
                    icon: const Icon(Icons.event),
                    label: Text(_readyAt == null ? 'اختر التاريخ والوقت' : prettyDateTime(_readyAt!.toIso8601String())),
                  ),
                  const SizedBox(height: 16),
                  Row(children: [
                    const Text('سعر عرضك', style: TextStyle(fontWeight: FontWeight.w800)),
                    const Spacer(),
                    Flexible(
                      child: Text(
                        budget == null ? 'ميزانية المستفهم: غير محددة' : 'ميزانية المستفهم: ${_money(budget)} ج.م',
                        textAlign: TextAlign.left,
                        style: const TextStyle(color: AppColors.primary, fontWeight: FontWeight.w800),
                      ),
                    ),
                  ]),
                  const SizedBox(height: 6),
                  TextField(
                    controller: _price,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      labelText: 'السعر (ج.م)',
                      helperText: minOffer == null
                          ? 'أقل سعر مسموح بيظهر هنا من السيرفر'
                          : pricing!.lineWithPrice('offerFloorLine', minOffer),
                    ),
                  ),
                  const SizedBox(height: 16),
                  const Text('خطة الشرح الخاصة بك', style: TextStyle(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 6),
                  TextField(controller: _details, maxLines: 6, maxLength: 1000, decoration: const InputDecoration(hintText: 'اشرح كيف ستساعد المستفهم...')),
                  const SizedBox(height: 20),
                  ElevatedButton(onPressed: _saving ? null : _submit, child: Text(_saving ? 'جارٍ الإرسال...' : (_existingId == null ? 'إرسال العرض' : 'حفظ التعديل'))),
                ]);
  }
}

// ======================= طرح استفهام جديد =======================
/// اسم دالة إنشاء الاستفهام على السيرفر. الاسم ده هو اللي بيرد 401 بدون توكن
/// (createIstihfamRequest بحرف h قبل f بيرد 404).
const String kCreateRequestFn = 'createIstifhamRequest';

class CreateRequestScreen extends StatefulWidget {
  const CreateRequestScreen({super.key, this.previewPricing});
  /// جدول أسعار جاهز للعرض في اللقطات/الاختبارات بدون شبكة.
  final SessionPricing? previewPricing;
  @override
  State<CreateRequestScreen> createState() => _CreateRequestScreenState();
}

class _CreateRequestScreenState extends State<CreateRequestScreen> {
  final _title = TextEditingController();
  final _desc = TextEditingController();
  final _goal = TextEditingController();
  CategoryChoice _choice = const CategoryChoice();
  DateTime? _when;
  bool _saving = false;
  final _price = TextEditingController();

  /// جدول الأسعار من السيرفر: النوع والمدة والأرضية كلها من هنا، مفيش رقم محلي.
  SessionPricing? _pricing;
  bool _pricingLoading = true;
  String? _pricingError;
  String _sessionType = '';
  int? _sessionDuration;

  @override
  void initState() {
    super.initState();
    final preview = widget.previewPricing;
    if (preview != null) {
      _pricing = preview;
      _pricingLoading = false;
      _sessionType = preview.types.isNotEmpty ? preview.types.first.id : '';
      _sessionDuration = preview.durations.isNotEmpty ? preview.durations.first.minutes : null;
      _syncFloorPrice();
    } else {
      _loadPricing();
    }
  }

  Future<void> _loadPricing() async {
    try {
      final p = await PricingService.instance.sessionPricing();
      if (!mounted) return;
      setState(() {
        _pricing = p;
        _pricingLoading = false;
        _pricingError = null;
      });
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      setState(() {
        _pricingLoading = false;
        _pricingError = e.message ?? 'تعذر تحميل جدول أسعار الجلسات';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _pricingLoading = false;
        _pricingError = 'تعذر تحميل جدول أسعار الجلسات';
      });
    }
  }

  /// أقل سعر مسموح للاختيار الحالي — رقم من السيرفر فقط.
  int? get _floor {
    final p = _pricing;
    final d = _sessionDuration;
    if (p == null || _sessionType.isEmpty || d == null) return null;
    return p.floorFor(_sessionType, d);
  }

  /// لو السعر الحالي أقل من الأرضية الجديدة نرفعه لأقل سعر مسموح.
  void _syncFloorPrice() {
    final floor = _floor;
    if (floor == null) return;
    final current = double.tryParse(_price.text.trim().replaceAll(',', '.'));
    if (current == null || current < floor) _price.text = '$floor';
  }

  Future<void> _submit() async {
    final pricing = _pricing;
    if (pricing == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_pricingError ?? 'جدول الأسعار لم يتحمل بعد')));
      return;
    }
    final floor = _floor;
    if (_sessionType.isEmpty || _sessionDuration == null || floor == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(pricing.chooseBoth)));
      return;
    }
    final price = double.tryParse(_price.text.trim().replaceAll(',', '.'));
    if (price == null || price <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('السعر غير صحيح')));
      return;
    }
    if (price < floor) {
      // رسالة السيرفر الجاهزة، بالرقم اللي جاي من جدول الأسعار
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(pricing.lineWithPrice('belowFloor', floor))));
      return;
    }
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    if (_title.text.trim().isEmpty || _desc.text.trim().isEmpty || _goal.text.trim().isEmpty || _choice.isEmpty || (isOtherNode(_choice.main, _choice.sub, _choice.opt) && _choice.custom.isEmpty) || _when == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('يرجى تعبئة كافة الحقول المطلوبة')));
      return;
    }
    setState(() => _saving = true);
    // الطلب بيتكتب على السيرفر بس. مفيش كتابة مباشرة على Firestore: لو الدالة رفضت
    // أو مش موجودة، الطلب ما يتعملش والرسالة بتظهر للمستخدم.
    final payload = <String, dynamic>{
        // نوع الجلسة ومدتها وأرضيتها من جدول السيرفر — الاختيار ما يتغيرش بعد الإرسال.
        'sessionType': _sessionType,
        'sessionDuration': _sessionDuration,
        'sessionFloor': floor,
        'sessionPricing': {
          'type': _sessionType,
          'duration': _sessionDuration,
          'floor': floor,
          'price': price,
          'version': pricing.version,
          'appliedAt': DateTime.now().toIso8601String(),
        },
        'title': _title.text.trim(),
        'description': _desc.text.trim(),
        'goal': _goal.text.trim(),
        ..._choice.toFields(),
        // السيرفر بيقرا القسم المخصص باسم categoryOther (والويب بيكتبه كده).
        if (_choice.custom.trim().isNotEmpty) 'categoryOther': _choice.custom.trim(),
        'meetingTime': webDateTime(_when!),
        'originalAmount': price,
        'amount': price,
        'couponApplied': null,
        'status': 'pending_approval',
        'mustafhemId': user.uid,
        'mustafhemName': user.displayName ?? 'مستخدم',
        'createdAt': DateTime.now().toIso8601String(),
    };
    try {
      final res = await HttpsCallable(kCreateRequestFn).call<Map<String, dynamic>>(payload);
      final data = Map<String, dynamic>.from(res.data);
      final requestId = (data['requestId'] ?? '').toString().trim();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم الإرسال! سيتم مراجعة طلبك ونشره خلال دقائق')));
      // السيرفر بيرجّع رقم الطلب؛ بنفتحه على طول بدل أي قراءة إضافية.
      if (requestId.isNotEmpty) {
        context.pushReplacement('/requests/$requestId');
      } else {
        context.pop();
      }
    } on FirebaseFunctionsException catch (e) {
      // رسالة السيرفر زي ما هي (رفض أرضية أو تحقق)، ومفيش أي كتابة محلية بديلة.
      final msg = (e.message ?? '').trim();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg.isEmpty ? 'فشل إرسال الطلب. جرب تاني.' : msg)));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('فشل إرسال الطلب: $e')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('طرح استفهام جديد')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        TextField(controller: _title, decoration: const InputDecoration(labelText: 'عنوان الاستفهام')),
        const SizedBox(height: 12),
        TextField(controller: _desc, maxLines: 5, decoration: const InputDecoration(labelText: 'تفاصيل الاستفهام')),
        const SizedBox(height: 12),
        TextField(controller: _goal, maxLines: 3, decoration: const InputDecoration(labelText: 'الهدف المرجو تحقيقه')),
        const SizedBox(height: 12),
        if (_pricingLoading)
          const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Center(child: CircularProgressIndicator(strokeWidth: 2)))
        else if (_pricing == null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(children: [
              Expanded(child: Text(_pricingError ?? 'تعذر تحميل جدول الأسعار', style: const TextStyle(color: Colors.red, fontSize: 12.5))),
              TextButton(onPressed: _loadPricing, child: const Text('إعادة المحاولة')),
            ]),
          )
        else ...[
          SessionChoiceFields(
            pricing: _pricing!,
            typeId: _sessionType,
            duration: _sessionDuration,
            onTypeChanged: (id) => setState(() {
              _sessionType = id;
              _syncFloorPrice();
            }),
            onDurationChanged: (m) => setState(() {
              _sessionDuration = m;
              _syncFloorPrice();
            }),
          ),
        ],
        const SizedBox(height: 12),
        TextField(
          controller: _price,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            labelText: 'السعر الذي ستدفعه (${_pricing?.currencyInTable ?? 'ج.م'})',
            helperText: _floor == null
                ? 'اختر نوع الجلسة ومدتها أولا'
                : 'تُضاف رسوم المنصة فوق هذا السعر عند الدفع',
          ),
        ),
        const SizedBox(height: 12),
        CategoryPicker(value: _choice, onChanged: (c) => setState(() => _choice = c)),
        const Text('الموعد المقترح للمحاضرة', style: TextStyle(fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        OutlinedButton.icon(
          onPressed: () async {
            final d = await pickDateTime(context);
            if (d != null) setState(() => _when = d);
          },
          icon: const Icon(Icons.event),
          label: Text(_when == null ? 'اختر التاريخ والوقت' : prettyDateTime(_when!.toIso8601String())),
        ),
        const SizedBox(height: 20),
        ElevatedButton(onPressed: _saving ? null : _submit, child: Text(_saving ? 'جارٍ الإرسال...' : 'نشر الاستفهام')),
      ]),
    );
  }
}

// ======================= عروضي (للمفهم) =======================
class MyOffersScreen extends StatefulWidget {
  const MyOffersScreen({super.key});

  @override
  State<MyOffersScreen> createState() => _MyOffersScreenState();
}

class _MyOffersScreenState extends State<MyOffersScreen> {
  List<MyOffer> _offers = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await OffersService.instance.listMine();
      if (!mounted) return;
      setState(() {
        _offers = list;
        _loading = false;
      });
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.message ?? 'تعذر تحميل عروضك';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'تعذر تحميل عروضك';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('عروضي')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFB91C1C))),
                    const SizedBox(height: 8),
                    OutlinedButton(onPressed: _load, child: const Text('إعادة المحاولة')),
                  ]),
                )
              : _offers.isEmpty
                  ? const EmptyHint(icon: Icons.bolt, text: 'لم تقدّم أي عروض بعد.\nتصفّح الاستفهامات وقدّم عرضك الأول')
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.separated(
                        padding: const EdgeInsets.all(14),
                        itemCount: _offers.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                        itemBuilder: (_, i) {
                          final o = _offers[i];
                          return Card(
                            child: InkWell(
                              onTap: () => context.push('/requests/${o.requestId}'),
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Row(children: [
                                    Expanded(child: Text(o.requestTitle.isEmpty ? 'استفهام' : o.requestTitle, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5))),
                                    _offerBadge(o.status),
                                  ]),
                                  const SizedBox(height: 6),
                                  Text('سعر عرضك: ${moneyText(o.amount)} ج.م', style: const TextStyle(fontWeight: FontWeight.w700)),
                                  const SizedBox(height: 4),
                                  Text('موعد جاهزيتك: ${prettyDateTime(o.readyAt)}', style: const TextStyle(color: AppColors.muted, fontSize: 12)),
                                  if (o.details.isNotEmpty) ...[
                                    const SizedBox(height: 4),
                                    Text(o.details, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5)),
                                  ],
                                  const SizedBox(height: 8),
                                  Row(children: [
                                    const Text('حالة الاستفهام: ', style: TextStyle(fontSize: 12, color: AppColors.muted)),
                                    StatusChip(o.requestStatus),
                                  ]),
                                ]),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
    );
  }
}
