import 'package:cloud_firestore/cloud_firestore.dart';
import '../services/api_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../data/categories_tree.dart';
import '../hub/hub_common.dart';
import '../theme/app_theme.dart';

/// «أعمالي»: كل الأعمال اللي رفعها المفهم بأي حالة (قيد المراجعة / منشور / مرفوض)،
/// مع تعديل في أي وقت وحذف بتأكيد، وسبب الرفض ظاهر مع زر «تعديل وإعادة إرسال».
class MyWorksScreen extends StatefulWidget {
  final bool embedded;
  const MyWorksScreen({super.key, this.embedded = false});

  @override
  State<MyWorksScreen> createState() => _MyWorksScreenState();
}

class _MyWorksScreenState extends State<MyWorksScreen> {
  final _db = FirebaseFirestore.instance;

  static const _statusLabels = <String, String>{
    'approved': 'منشور',
    'pending_approval': 'قيد المراجعة',
    'rejected': 'مرفوض',
  };

  static Color _statusColor(String s) {
    switch (s) {
      case 'approved':
        return const Color(0xFF2E7D32);
      case 'rejected':
        return const Color(0xFFC62828);
      default:
        return AppColors.accent;
    }
  }

  String _statusLabel(String s) => _statusLabels[s] ?? (s.isEmpty ? 'قيد المراجعة' : s);

  /// سبب الرفض — الحقل المتفق عليه مع الويب: rejectionReason.
  String _reason(Map<String, dynamic> d) => (d['rejectionReason'] ?? '').toString().trim();

  String _date(dynamic v) {
    final dt = parseDate(v);
    return dt == null ? '' : DateFormat('d/M/yyyy').format(dt.toLocal());
  }

  Future<void> _confirmDelete(String id, String title) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تأكيد الحذف'),
        content: Text('هل أنت متأكد أنك تريد حذف العمل «${title.isEmpty ? 'بدون عنوان' : title}» نهائيًا؟'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFC62828), foregroundColor: Colors.white),
            child: const Text('تأكيد'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final doc = _db.collection('portfolio').doc(id);
    try {
      // نمسح ملفات R2 الأول (deletePortfolioMedia) وبعدها المستند،
      // وإلا الملفات تفضل معلّقة في التخزين من غير أي مرجع.
      final snap = await doc.get();
      final d = snap.data() ?? const <String, dynamic>{};
      final keys = <String>[
        (d['mediaKey'] ?? '').toString().trim(),
        (d['thumbKey'] ?? '').toString().trim(),
      ].where((k) => k.isNotEmpty).toSet().toList();
      final urls = keys.isEmpty
          ? <String>[
              (d['mediaUrl'] ?? '').toString().trim(),
              (d['thumbnailUrl'] ?? '').toString().trim(),
            ].where((u) => u.isNotEmpty).toSet().toList()
          : <String>[];
      if (keys.isNotEmpty || urls.isNotEmpty) {
        try {
          await FirebaseFunctions.instanceFor(region: 'us-central1').httpsCallable('deletePortfolioMedia').call<Map<String, dynamic>>({
            if (keys.isNotEmpty) 'keys': keys.take(10).toList(),
            if (urls.isNotEmpty) 'urls': urls.take(10).toList(),
          }).timeout(const Duration(seconds: 20));
        } catch (_) {
          // فشل تنضيف الميديا ميمنعش حذف العمل نفسه.
        }
      }
      await doc.delete();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم حذف العمل نهائيًا')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر حذف العمل: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    final body = uid == null
        ? const EmptyHint(icon: Icons.lock_outline, text: 'سجّل الدخول أولًا')
        : StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: _db.collection('portfolio').where('mufhemId', isEqualTo: uid).snapshots(),
            builder: (context, snap) {
              if (snap.hasError) return const EmptyHint(icon: Icons.error_outline, text: 'تعذر تحميل أعمالك، حاول مرة أخرى');
              if (!snap.hasData) return const Center(child: CircularProgressIndicator());
              final docs = snap.data!.docs.toList()
                ..sort((a, b) => (parseDate(b.data()['createdAt']) ?? DateTime(2000)).compareTo(parseDate(a.data()['createdAt']) ?? DateTime(2000)));
              if (docs.isEmpty) {
                return const EmptyHint(icon: Icons.video_library_outlined, text: 'لا توجد أعمال في معرضك بعد.\nأضف أول عمل وسيظهر هنا بعد المراجعة.');
              }
              return ListView.separated(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
                itemCount: docs.length,
                separatorBuilder: (_, __) => const SizedBox(height: 10),
                itemBuilder: (_, i) => _card(docs[i]),
              );
            },
          );

    if (widget.embedded) {
      return Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
          child: Row(children: [
            const Expanded(child: Text('أعمالي', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900))),
            ElevatedButton.icon(onPressed: () => context.push('/portfolio/new'), icon: const Icon(Icons.add, size: 18), label: const Text('إضافة عمل')),
          ]),
        ),
        Expanded(child: body),
      ]);
    }
    return Scaffold(
      appBar: AppBar(title: const Text('أعمالي')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => context.push('/portfolio/new'),
        icon: const Icon(Icons.add),
        label: const Text('إضافة عمل'),
      ),
      body: body,
    );
  }

  Widget _card(QueryDocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data();
    final status = (d['status'] ?? '').toString();
    final rejected = status == 'rejected';
    final reason = _reason(d);
    final title = (d['title'] ?? '').toString().trim();
    final thumb = (d['thumbnailUrl'] ?? '').toString();
    final category = CategoryChoice.fromMap(d).label;
    final when = _date(d['createdAt']);
    final color = _statusColor(status);

    return Container(
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.line),
      ),
      padding: const EdgeInsets.all(10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              width: 104,
              height: 78,
              child: thumb.isEmpty
                  ? Container(color: AppColors.paperDim, child: const Icon(Icons.image_outlined, color: AppColors.muted))
                  : Image.network(thumb, fit: BoxFit.cover, errorBuilder: (_, __, ___) => Container(color: AppColors.paperDim, child: const Icon(Icons.broken_image_outlined, color: AppColors.muted))),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title.isEmpty ? 'بدون عنوان' : title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
              const SizedBox(height: 4),
              if (category.isNotEmpty) Text(category, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: AppColors.muted, fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Row(children: [
                if (when.isNotEmpty) ...[
                  const Icon(Icons.event_outlined, size: 13, color: AppColors.muted),
                  const SizedBox(width: 4),
                  Text(when, style: const TextStyle(fontSize: 11.5, color: AppColors.muted)),
                  const SizedBox(width: 8),
                ],
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(color: color.withOpacity(.12), borderRadius: BorderRadius.circular(20)),
                  child: Text(_statusLabel(status), style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 11.5)),
                ),
              ]),
            ]),
          ),
        ]),
        if (rejected && reason.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(top: 10),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: const Color(0xFFFDECEC), borderRadius: BorderRadius.circular(12), border: Border.all(color: const Color(0xFFF5C2C2))),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.report_gmailerrorred, size: 18, color: Color(0xFFC62828)),
              const SizedBox(width: 8),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('سبب الرفض: $reason', style: const TextStyle(fontSize: 12.5, height: 1.5, color: Color(0xFF8E1F1F), fontWeight: FontWeight.w700)),
                  if ((d['reviewedByName'] ?? '').toString().trim().isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        'راجعه: ${(d['reviewedByName'] ?? '').toString().trim()}${_date(d['reviewedAt']).isEmpty ? '' : ' — ${_date(d['reviewedAt'])}'}',
                        style: const TextStyle(fontSize: 11.5, color: Color(0xFF8E1F1F)),
                      ),
                    ),
                ]),
              ),
            ]),
          ),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () => context.push('/portfolio/${doc.id}/edit'),
              icon: const Icon(Icons.edit_outlined, size: 18),
              label: Text(rejected ? 'تعديل وإعادة إرسال' : 'تعديل'),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () => _confirmDelete(doc.id, title),
              icon: const Icon(Icons.delete_outline, size: 18),
              label: const Text('حذف'),
              style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFFC62828), side: const BorderSide(color: Color(0xFFF0B4B4))),
            ),
          ),
        ]),
      ]),
    );
  }
}
