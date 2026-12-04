import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/api_functions.dart';
import '../theme/app_theme.dart';

/// شاشة الحساب المقفول بسبب طلب حذف قائم.
/// السيرفر بيرفض كل الدوال التانية لحد ما الطلب يتلغي أو يتنفذ،
/// فالتطبيق بيعرض الشاشة دي بس (مع زر إلغاء الطلب).
class AccountLockedScreen extends StatefulWidget {
  const AccountLockedScreen({super.key});
  @override
  State<AccountLockedScreen> createState() => _AccountLockedScreenState();
}

class _AccountLockedScreenState extends State<AccountLockedScreen> {
  static const String webPage = 'https://www.fahemt.online/delete-account';

  bool _loading = true;
  String? _error;
  String _status = 'none';
  int _scheduledForMs = 0;
  bool _canCancel = true;
  List<String> _blockers = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<Map<String, dynamic>> _call(String name, [Map<String, dynamic>? data]) async {
    final r = await FirebaseFunctions.instanceFor(region: 'us-central1')
        .httpsCallable(name)
        .call<Map<String, dynamic>>(data ?? <String, dynamic>{});
    return Map<String, dynamic>.from(r.data);
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final st = await _call('getDeletionStatus');
      _status = (st['status'] ?? 'none').toString();
      _scheduledForMs = st['scheduledForMs'] is num ? (st['scheduledForMs'] as num).toInt() : 0;
      _canCancel = st['canCancel'] != false;
      final b = st['blockers'];
      _blockers = (b is List) ? b.map((e) => e is Map ? '${e['message'] ?? ''}' : e.toString()).where((s) => s.trim().isNotEmpty).toList() : const [];
      // مفيش قفل: نرجع المستخدم للتطبيق
      if (_status != 'pending' && _status != 'blocked') {
        if (mounted) context.go('/home');
        return;
      }
    } catch (e) {
      if (e is FirebaseFunctionsException) {
        if (e.code == 'unauthenticated') {
          if (mounted) context.go('/login');
          return;
        }
        _error = e.message ?? e.code;
      } else {
        _error = 'تعذر تحميل حالة الحساب. تأكد من الإنترنت وحاول تاني.';
      }
    }
    if (mounted) setState(() => _loading = false);
  }

  int get _daysLeft {
    if (_scheduledForMs <= 0) return 0;
    final diff = _scheduledForMs - DateTime.now().millisecondsSinceEpoch;
    return diff <= 0 ? 0 : (diff / Duration.millisecondsPerDay).ceil();
  }

  String _dateText(int ms) {
    if (ms <= 0) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(d.day)}/${two(d.month)}/${d.year}';
  }

  Future<void> _cancel() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('إلغاء طلب الحذف'),
        content: const Text('هيتم إلغاء طلب حذف الحساب ويرجع حسابك طبيعي زي الأول. تحب تكمل؟', textAlign: TextAlign.center, style: TextStyle(height: 1.7)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('رجوع')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('إلغاء الطلب')),
        ],
      ),
    );
    if (sure != true) return;
    setState(() => _loading = true);
    try {
      await _call('cancelDeletionRequest');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم إلغاء طلب الحذف وحسابك شغال زي ما هو')));
      if (mounted) context.go('/home');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e is FirebaseFunctionsException ? (e.message ?? e.code) : 'تعذر إلغاء الطلب. حاول تاني.';
      });
    }
  }

  Future<void> _signOut() async {
    await FirebaseAuth.instance.signOut();
    if (mounted) context.go('/login');
  }

  Future<void> _openWeb() async {
    await launchUrl(Uri.parse(webPage), mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: Scaffold(
        body: SafeArea(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                  padding: const EdgeInsets.fromLTRB(20, 36, 20, 24),
                  children: [
                    const Icon(Icons.lock_outline, size: 56, color: Color(0xFFB45309)),
                    const SizedBox(height: 12),
                    const Text('حسابك مقفول', textAlign: TextAlign.center, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
                    const SizedBox(height: 10),
                    Text(
                      _status == 'blocked'
                          ? 'في طلب حذف لحسابك متوقف لحد ما تتسوّى الموانع اللي تحت. الحساب هيفضل مقفول لحد ما تلغي الطلب أو تتحل الموانع.'
                          : (_scheduledForMs > 0
                              ? 'في طلب حذف حسابك مسجّل وهيتنفذ نهائيًا يوم ${_dateText(_scheduledForMs)} (باقي $_daysLeft يوم تقريبًا).'
                              : 'في طلب حذف حسابك مسجّل وفي انتظار التنفيذ.'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(height: 1.75, fontSize: 14),
                    ),
                    if (_blockers.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      Card(
                        color: const Color(0xFFFEF2F2),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            const Text('موانع لازم تتسوّى', style: TextStyle(fontWeight: FontWeight.w900, color: Color(0xFF7F1D1D))),
                            const SizedBox(height: 6),
                            for (final b in _blockers)
                              Padding(padding: const EdgeInsets.only(bottom: 4), child: Text('• $b', style: const TextStyle(height: 1.7, color: Color(0xFF7F1D1D)))),
                          ]),
                        ),
                      ),
                    ],
                    if (_error != null) ...[
                      const SizedBox(height: 14),
                      Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFB91C1C), fontWeight: FontWeight.w700, height: 1.6)),
                    ],
                    const SizedBox(height: 22),
                    if (_canCancel)
                      ElevatedButton.icon(onPressed: _cancel, icon: const Icon(Icons.undo), label: const Text('إلغاء طلب الحذف'))
                    else
                      const Text('مينفعش تلغي الطلب دلوقتي. تواصل مع الدعم لو محتاج.', textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted)),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(onPressed: _openWeb, icon: const Icon(Icons.open_in_browser, size: 18), label: const Text('تفاصيل الحذف على الموقع')),
                    const SizedBox(height: 10),
                    TextButton(onPressed: _signOut, child: const Text('تسجيل الخروج')),
                  ],
                ),
        ),
      ),
    );
  }
}
