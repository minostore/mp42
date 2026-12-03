import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../services/api_functions.dart';

/// بوابة استباقية: قبل فتح أي إجراء محمي (إنشاء مجموعة / رفع كورس / تقديم عرض) نتأكد من حالة التوثيق.
/// ترجع true لو الحساب موثّق (أو تعذّر الفحص بسبب الشبكة، والسيرفر بيمنع الإجراء بنفسه)،
/// وترجع false لو وقفنا المستخدم عند شاشة التوثيق.
Future<bool> ensureIdentityVerified(BuildContext context, {String what = 'هذا الإجراء'}) async {
  String status = 'none';
  String reason = '';
  bool verified = false;
  try {
    final r = await FirebaseFunctions.instanceFor(region: 'us-central1')
        .httpsCallable('getIdentityStatus')
        .call<Map<String, dynamic>>({});
    final d = r.data;
    status = (d['identityStatus'] ?? (d['verified'] == true ? 'verified' : 'none')).toString();
    reason = (d['rejectReason'] ?? '').toString();
    verified = d['verified'] == true || status == 'verified';
  } catch (_) {
    // مش هنقفل المستخدم بسبب مشكلة شبكة: السيرفر بيرفض الإجراء بنفسه لو الهوية مش موثّقة.
    return true;
  }
  if (verified) return true;
  if (!context.mounted) return false;
  final body = status == 'pending'
      ? 'طلب توثيق هويتك قيد المراجعة. هتقدر تكمّل ($what) بعد اعتماده.'
      : status == 'rejected'
          ? 'تم رفض طلب توثيق الهوية${reason.isEmpty ? '' : ' (السبب: $reason)'}. ارفع الوثائق من جديد عشان تقدر تكمّل ($what).'
          : 'لازم توثّق هويتك الأول عشان تقدر تكمّل ($what). بيانات الهوية يراجعها فريق فهمت فقط ولا تظهر لأي مستخدم.';
  final go = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: const Icon(Icons.badge_outlined, size: 38),
      title: const Text('توثيق الهوية مطلوب'),
      content: Text(body, textAlign: TextAlign.center, style: const TextStyle(height: 1.7)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('لاحقًا')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(status == 'pending' ? 'متابعة الحالة' : 'توثيق الآن')),
      ],
    ),
  );
  if (go == true && context.mounted) context.push('/identity');
  return false;
}

/// لو سبب الفشل أن الهوية غير موثّقة: يعرض رسالة بزر «توثيق الآن» ويرجع true. وإلا يرجع false ليعرض المستدعي خطأه المعتاد.
/// [deniedCounts]: اعتبر permission-denied (قواعد Firestore) علامة على نقص التوثيق إن كان الحساب غير موثّق.
Future<bool> showIdentityRequiredIfNeeded(BuildContext context, Object e, {bool deniedCounts = false}) async {
  var need = false;
  if (e is FirebaseFunctionsException) {
    final d = e.details;
    if (d is Map && d['code'] == 'identity-required') need = true;
    if (e.code == 'identity-required' || (e.message ?? '').contains('identity-required')) need = true;
  }
  if (!need && deniedCounts && e.toString().contains('permission-denied')) {
    try {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid != null) {
        final m = (await FirebaseFirestore.instance.collection('users').doc(uid).get()).data() ?? {};
        final st = (m['verificationStatus'] ?? '').toString();
        if (st != 'verified' && m['isVerified'] != true) need = true;
      }
    } catch (_) {}
  }
  if (!need || !context.mounted) return false;
  final go = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: const Icon(Icons.badge_outlined, size: 38),
      title: const Text('توثيق الهوية مطلوب'),
      content: const Text('لتنفيذ هذا الإجراء تحتاج إلى توثيق هويتك أولًا. بيانات الهوية يراجعها فريق فهمت فقط ولا تظهر لأي مستخدم.', textAlign: TextAlign.center, style: TextStyle(height: 1.7)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('لاحقًا')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('توثيق الآن')),
      ],
    ),
  );
  if (go == true && context.mounted) context.push('/identity');
  return true;
}
