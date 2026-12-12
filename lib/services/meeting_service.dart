import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'api_functions.dart';
import 'agora_token_service.dart';
import 'firestore_service.dart';
import '../models/meeting.dart';
import 'istifham_session_service.dart';
import 'error_center.dart';
import '../screens/agora_meeting_room.dart';

class MeetingService {
  final FirebaseFirestore _db = FirebaseFirestore.instance;

  Stream<List<Meeting>> watchUserMeetings(String uid) {
    final a = _db.collection('istifhams').where('mustafhemId', isEqualTo: uid).where('status', whereIn: ['paid','completed']).snapshots();
    // Merge is handled in the UI from the two streams; this method is kept for future aggregation.
    return a.map((s) => s.docs.map((d) => Meeting.fromMap(d.id, d.data())).toList());
  }

  Stream<QuerySnapshot<Map<String,dynamic>>> watchStudent(String uid) => _db.collection('istifhams').where('mustafhemId', isEqualTo: uid).where('status', whereIn: ['paid','completed']).snapshots();
  Stream<QuerySnapshot<Map<String,dynamic>>> watchTeacher(String uid) => _db.collection('istifhams').where('mufhemId', isEqualTo: uid).where('status', whereIn: ['paid','completed']).snapshots();

  static bool _busy = false;
  static DateTime _busySince = DateTime.fromMillisecondsSinceEpoch(0);
  static const String _where = 'دخول المحاضرة';

  // ───────────────────────── أدوات مساعدة ─────────────────────────

  /// يشيل بطاقات ErrorCenter التي ظهرت أثناء هذه العملية، لأن نافذة الخطأ تعرض نفس السبب.
  static void _dropCardsSince(Set<String> before) {
    final c = ErrorCenter.instance;
    c.errors.value = c.errors.value.where((e) => before.contains(e.id)).toList();
  }

  Future<void> _present(BuildContext context, AppError err, {Set<String> cardsBefore = const {}}) async {
    debugPrint('[دخول المحاضرة] ${err.toReport()}');
    _dropCardsSince(cardsBefore);
    if (!context.mounted) {
      // الشاشة اتقفلت: نعرضه في البطاقة الحمراء العامة بدل ما يضيع.
      ErrorCenter.instance.push(err);
      return;
    }
    try {
      await showDialog<void>(
        context: context,
        useRootNavigator: true,
        builder: (_) => _MeetingErrorDialog(error: err),
      );
    } catch (_) {
      ErrorCenter.instance.push(err);
    }
  }

  // ───────────────────────── نقطة الدخول الوحيدة ─────────────────────────

  /// تتحقق خطوة بخطوة، ولو فشل أي شيء تعرض نافذة فيها السبب الحقيقي والمطلوب للحل.
  Future<void> joinFlow(BuildContext context, Meeting meeting) async {
    if (_busy && DateTime.now().difference(_busySince) < const Duration(seconds: 90)) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('جارٍ تجهيز الدخول... انتظر لحظة')));
      return;
    }
    _busy = true;
    _busySince = DateTime.now();

    final cardsBefore = ErrorCenter.instance.errors.value.map((e) => e.id).toSet();
    final status = ValueNotifier<String>('جارٍ التحقق من الحساب...');
    final nav = Navigator.of(context, rootNavigator: true);
    var open = true;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      useRootNavigator: true,
      builder: (_) => PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(children: [
            const SizedBox(width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 3)),
            const SizedBox(width: 16),
            Expanded(child: ValueListenableBuilder<String>(valueListenable: status, builder: (_, v, __) => Text(v))),
          ]),
        ),
      ),
    );
    void close() {
      if (open) {
        open = false;
        if (nav.canPop()) nav.pop();
      }
    }

    AppError? err;
    try {
      err = await _run(
        context,
        meeting,
        status,
        // أخطاء تحدث متأخرًا (بعد فتح شاشة Agora): تظهر عند رجوع المستخدم للتطبيق
        (late) => _present(context, late, cardsBefore: cardsBefore),
      );
    } catch (e, st) {
      err = ErrorCenter.explain(e, where: _where, stack: st);
    } finally {
      close();
      _busy = false;
    }
    if (err != null) await _present(context, err, cardsBefore: cardsBefore);
  }

  // ───────────────────────── خطوات التحقق ─────────────────────────

  /// دخول الجلسة: لو السيرفر طلب إقرار التسجيل بنعرض النص الجاهز ونبعت الموافقة
  /// (consentIstifhamSession) وبعدها نعيد المحاولة مرة واحدة.
  Future<SessionJoin?> _joinWithConsent(BuildContext context, String requestId) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        return await IstifhamSessionService.instance.joinToken(requestId);
      } on FirebaseFunctionsException catch (e) {
        final d = e.details is Map ? Map<String, dynamic>.from(e.details as Map) : const <String, dynamic>{};
        if ((d['code'] ?? '').toString() != 'session_consent_required') rethrow;
        final text = (d['consentText'] ?? '').toString().trim();
        final button = (d['consentButton'] ?? 'أوافق وأبدأ الجلسة').toString().trim();
        final agreed = await _showConsentDialog(context, text: text, button: button);
        if (agreed != true) return null;
        await IstifhamSessionService.instance.agreeConsent(requestId);
      }
    }
    throw FirebaseFunctionsException(code: 'failed-precondition', message: 'الجلسة تحتاج إقرار الطرفين قبل البدء.');
  }

  /// نافذة إقرار التسجيل: النص والزر من السيرفر بالحرف.
  Future<bool?> _showConsentDialog(BuildContext context, {required String text, required String button}) {
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('إقرار التسجيل'),
        content: SingleChildScrollView(
          child: Text(text.isEmpty ? 'تسجل هذه الجلسة تلقائيا لأغراض مراجعة الشكاوى.' : text, style: const TextStyle(height: 1.7, fontSize: 13)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(button)),
        ],
      ),
    );
  }

  AppError _err(String title, String cause, String fix, {String tech = '', String? where}) =>
      AppError(title: title, cause: cause, fix: fix, technical: tech, where: where ?? _where);

  /// يرجع null لو بدأ الاتصال فعلًا، أو AppError فيه السبب الحقيقي.
  Future<AppError?> _run(BuildContext context, Meeting listed, ValueNotifier<String> status, void Function(AppError) onLateError) async {
    // 1) تسجيل الدخول
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      return _err('لم تسجّل الدخول', 'لا يوجد مستخدم مسجّل حاليًا (انتهت الجلسة).', 'سجّل الخروج ثم الدخول من جديد.');
    }

    // 2) بيانات الحساب
    var name = (user.displayName ?? '').trim();
    String? email = user.email;
    String? avatar = user.photoURL;
    var moderator = false;
    var isAdmin = false;
    try {
      final p = await FirestoreService().getUserProfile(user.uid).timeout(const Duration(seconds: 10));
      if (p != null) {
        if (p.name.isNotEmpty) name = p.name;
        if (p.email.isNotEmpty) email = p.email;
        if (p.photoUrl.isNotEmpty) avatar = p.photoUrl;
        isAdmin = p.isAdmin;
        moderator = p.isAdmin || p.isMofahhem;
      }
    } catch (e, st) {
      return ErrorCenter.explain(e, where: '$_where — قراءة بيانات الحساب', stack: st);
    }

    // 3) المحاضرة نفسها: نقرأ أحدث نسخة من السيرفر (القائمة ممكن تكون قديمة)
    status.value = 'جارٍ التأكد من وجود المحاضرة...';
    DocumentSnapshot<Map<String, dynamic>> snap;
    try {
      snap = await _db.collection('istifhams').doc(listed.id).get().timeout(const Duration(seconds: 12));
    } catch (e, st) {
      return ErrorCenter.explain(e, where: '$_where — قراءة المحاضرة', stack: st);
    }
    final data = snap.data();
    if (!snap.exists || data == null) {
      return _err('المحاضرة غير موجودة', 'المستند istifhams/${listed.id} غير موجود (اتحذف أو الرقم غلط).',
          'حدّث قائمة المحاضرات. لو ظهرت لك رغم ذلك بلّغ الإدارة.', tech: 'istifhams/${listed.id} exists=false');
    }
    final Meeting meeting;
    try {
      meeting = Meeting.fromMap(listed.id, data);
    } catch (e, st) {
      return ErrorCenter.explain(e, where: '$_where — بيانات المحاضرة تالفة', stack: st);
    }

    final isParticipant = user.uid == meeting.mustafhemId || user.uid == meeting.mufhemId;
    if (!isParticipant && !isAdmin) {
      return _err('لست من أطراف هذه المحاضرة', 'حسابك ليس هو الطالب ولا المُفهّم المسجّل في هذه المحاضرة.',
          'تأكد أنك مسجّل بالحساب الصحيح (الذي دفع/الذي قبل الطلب).',
          tech: 'uid=${user.uid} mustafhemId=${meeting.mustafhemId} mufhemId=${meeting.mufhemId}');
    }
    if (!isAdmin && meeting.status == 'completed') {
      return _err('المحاضرة منتهية', 'حالة الطلب completed، أي أنها أُغلقت بعد انتهائها.',
          'اطلب محاضرة جديدة أو موعدًا جديدًا.', tech: 'status=completed');
    }
    if (!isAdmin && meeting.status != 'paid') {
      return _err('المحاضرة غير مفعّلة', 'حالة الطلب "${meeting.status}" وليست paid، يعني الدفع لم يكتمل أو لم يُؤكَّد.',
          'أكمل الدفع أو انتظر تأكيده، ثم أعد المحاولة.', tech: 'status=${meeting.status}');
    }

    // 4) الموعد: مفيش أي حجب من التطبيق — الجلسة تفتح في أي وقت يضغط فيه المستخدم،
    //    والسيرفر هو اللي يقرر (بقى يفتحها برضه من غير شرط وقت).

    // 5) طلب Agora RTC Token من الخادم (لا يُرسل App Certificate إلى التطبيق).
    status.value = 'جارٍ تجهيز اتصال Agora...';
    SessionJoin? join;
    try {
      join = await _joinWithConsent(context, meeting.id);
    } on FirebaseFunctionsException catch (e) {
      final d = e.details is Map ? Map<String, dynamic>.from(e.details as Map) : const <String, dynamic>{};
      final code = (d['code'] ?? '').toString();
      final msg = (e.message ?? '').trim();
      if (code == 'session_duration_ended') {
        return _err('انتهت مدة الجلسة', msg.isEmpty ? 'انتهت مدة الجلسة.' : msg, 'الجلسة بتقف عند نهاية المدة المتفق عليها. اعمل طلب جديد لو محتاج وقت إضافي.');
      }
      if (e.code == 'permission-denied') {
        return _err('هذه الجلسة لشخصين فقط', msg.isEmpty ? 'هذه الجلسة لشخصين فقط.' : msg, 'ادخل بالحساب المسجّل في الجلسة (المستفهم أو المفهم).');
      }
      return ErrorCenter.explain(e, where: 'توكن الاجتماع (Agora)');
    } catch (e, st) {
      return ErrorCenter.explain(e, where: 'توكن الاجتماع (Agora)', stack: st);
    }
    // المستخدم رفض إقرار التسجيل: مفيش رسالة خطأ، الجلسة ما بتفتحش.
    if (join == null) return null;

    final appId = join.appId;
    final channel = join.channel;
    final token = join.token;
    final int agoraUid = join.uid;

    if (appId.isEmpty || channel.isEmpty || token.isEmpty || agoraUid <= 0) {
      return _err(
        'بيانات Agora غير مكتملة',
        'الخادم لم يُرجع appId أو channel أو token أو uid صالحًا.',
        'أضف AGORA_APP_ID وAGORA_APP_CERTIFICATE إلى بيئة Firebase Functions ثم أعد نشر الدوال.',
        tech: 'responseKeys=${join.raw.keys.toList()}',
        where: 'توكن الاجتماع (Agora)',
      );
    }

    // 6) فتح غرفة Agora داخل التطبيق.
    status.value = 'جارٍ فتح غرفة المحاضرة...';
    try {
      await Navigator.of(context, rootNavigator: true).push<void>(
        MaterialPageRoute(
          builder: (_) => AgoraMeetingRoom(
            appId: appId,
            channel: channel,
            token: token,
            uid: agoraUid,
            displayName: name.isEmpty ? 'مستخدم' : name,
            moderator: moderator,
            requestId: meeting.id,
            sessionEndsAtMs: join!.sessionEndsAtMs,
            serverNowMs: join.serverNowMs,
          ),
        ),
      );
      return null;
    } catch (e, st) {
      return ErrorCenter.explain(e, where: 'تشغيل Agora RTC', stack: st);
    }
  }

}

/// نافذة تعرض السبب الحقيقي والمطلوب للحل، مع نسخ التفاصيل.
class _MeetingErrorDialog extends StatefulWidget {
  final AppError error;
  const _MeetingErrorDialog({required this.error});
  @override
  State<_MeetingErrorDialog> createState() => _MeetingErrorDialogState();
}

class _MeetingErrorDialogState extends State<_MeetingErrorDialog> {
  bool _copied = false;

  @override
  Widget build(BuildContext context) {
    final e = widget.error;
    return AlertDialog(
      icon: const Icon(Icons.error_outline, color: Color(0xFFB91C1C), size: 36),
      title: Text(e.title, textAlign: TextAlign.center, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Color(0xFFB91C1C))),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if ((e.cause ?? '').isNotEmpty)
              Text.rich(TextSpan(children: [
                const TextSpan(text: 'السبب: ', style: TextStyle(fontWeight: FontWeight.w800)),
                TextSpan(text: e.cause),
              ])),
            if ((e.fix ?? '').isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: const Color(0xFFECFDF5), borderRadius: BorderRadius.circular(10), border: Border.all(color: const Color(0xFFA7F3D0))),
                child: Text.rich(TextSpan(children: [
                  const TextSpan(text: 'المطلوب: ', style: TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF065F46))),
                  TextSpan(text: e.fix, style: const TextStyle(color: Color(0xFF064E3B))),
                ])),
              ),
            ],
            if (e.technical.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(color: const Color(0xFFF1F5F9), borderRadius: BorderRadius.circular(8)),
                child: SelectableText(e.technical, textDirection: TextDirection.ltr, style: const TextStyle(fontSize: 10.5, fontFamily: 'monospace')),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: e.toReport()));
            if (mounted) setState(() => _copied = true);
          },
          icon: Icon(_copied ? Icons.check : Icons.copy, size: 16),
          label: Text(_copied ? 'تم النسخ' : 'نسخ التفاصيل'),
        ),
        FilledButton(onPressed: () => Navigator.of(context).pop(), child: const Text('حسنًا')),
      ],
    );
  }
}
