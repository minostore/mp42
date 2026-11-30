import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../services/api_functions.dart';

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
