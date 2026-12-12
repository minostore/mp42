import 'package:flutter/material.dart';

import '../services/api_functions.dart';
import '../services/live_session_service.dart';
import '../theme/app_theme.dart';

/// رصيد الجلسات المباشرة: البطاقات الأربع وسجل الحركة، وحجز جلسة، وإنهاء/تراجع،
/// وتحويل الحجز لـ«قيد المراجعة». كل رقم ونص من getLiveSessionCredit وردود الحجز.
class LiveSessionCreditScreen extends StatefulWidget {
  const LiveSessionCreditScreen({super.key, required this.groupId, this.previewCredit});

  final String groupId;

  /// رصيد جاهز للقطات/الاختبارات بدون شبكة.
  final LiveSessionCredit? previewCredit;

  @override
  State<LiveSessionCreditScreen> createState() => _LiveSessionCreditScreenState();
}

class _LiveSessionCreditScreenState extends State<LiveSessionCreditScreen> {
  LiveSessionCredit? _credit;
  bool _loading = true;
  String? _error;
  bool _busy = false;

  String _type = 'audio';
  bool _recording = false;
  int _hours = 1;

  @override
  void initState() {
    super.initState();
    final preview = widget.previewCredit;
    if (preview != null) {
      _credit = preview;
      _loading = false;
    } else {
      _load();
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final c = await LiveSessionService.instance.credit();
      if (!mounted) return;
      setState(() {
        _credit = c;
        _loading = false;
      });
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = (e.message ?? '').trim().isEmpty ? 'تعذر تحميل الرصيد' : e.message!.trim();
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'تعذر تحميل الرصيد';
      });
    }
  }

  void _snack(String m) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  static String _money(num v) => v % 1 == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  Future<void> _book() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final r = await LiveSessionService.instance.book(
        groupId: widget.groupId,
        type: _type,
        recording: _recording,
        hours: _hours,
      );
      if (!mounted) return;
      if (!r.ok) {
        final parts = <String>[
          if (r.message.isNotEmpty) r.message,
          if (r.code != null) '(${r.code})',
          if (r.remainingMinutes != null) 'المتبقي في الشهر: ${r.remainingMinutes} دقيقة',
        ];
        _snack(parts.join(' — '));
        return;
      }
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('تأكيد الحجز'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (r.beforeStartText.isNotEmpty) Text(r.beforeStartText, style: const TextStyle(height: 1.7)),
              if (r.cost != null) ...[
                const SizedBox(height: 10),
                Text('التكلفة: ${_money(r.cost!)}', style: const TextStyle(fontWeight: FontWeight.w800)),
              ],
            ]),
          ),
          actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('تمام'))],
        ),
      );
      if (mounted) _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _end(Map<String, dynamic> booking) async {
    final id = (booking['id'] ?? booking['bookingId'] ?? '').toString();
    if (id.isEmpty) return;
    final attendees = TextEditingController(text: '${booking['attendees'] ?? ''}');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('إنهاء الجلسة'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('اكتب عدد الحاضرين الفعلي. لو الجلسة انتهت قبل ميعادها بيتحسب الاسترداد على السيرفر.'),
          const SizedBox(height: 10),
          TextField(controller: attendees, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'الحاضرون فعليًا')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('إنهاء الجلسة على أي حال')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final actual = int.tryParse(attendees.text.trim());
    attendees.dispose();
    if (actual == null || actual < 0) {
      _snack('عدد الحاضرين غير صحيح');
      return;
    }
    setState(() => _busy = true);
    try {
      final r = await LiveSessionService.instance.end(
        bookingId: id,
        attendeesActual: actual,
        endedEarly: true,
        fullDuration: false,
      );
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('تم إنهاء الجلسة'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (r.earlyEndText.isNotEmpty) Text(r.earlyEndText, style: const TextStyle(height: 1.7)),
              if (r.refund != null) ...[
                const SizedBox(height: 8),
                Text('المسترد: ${_money(r.refund!)}', style: const TextStyle(fontWeight: FontWeight.w800)),
              ],
            ]),
          ),
          actions: [
            if (r.undoText.isNotEmpty)
              TextButton(
                onPressed: () {
                  Navigator.pop(ctx);
                  _undo(id, actual, r.undoText);
                },
                child: Text(r.undoText),
              ),
            FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('تم')),
          ],
        ),
      );
      if (mounted) _load();
    } on FirebaseFunctionsException catch (e) {
      if (mounted) _snack((e.message ?? '').trim().isEmpty ? 'تعذر إنهاء الجلسة' : e.message!.trim());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// «تراجع»: بيرجّع الحجز لحالته الكاملة بنفس الدالة (endedEarly=false).
  Future<void> _undo(String bookingId, int attendees, String label) async {
    setState(() => _busy = true);
    try {
      await LiveSessionService.instance.end(
        bookingId: bookingId,
        attendeesActual: attendees,
        endedEarly: false,
        fullDuration: true,
      );
      if (!mounted) return;
      _snack('تم $label');
      _load();
    } on FirebaseFunctionsException catch (e) {
      if (mounted) _snack((e.message ?? '').trim().isEmpty ? 'تعذر التراجع' : e.message!.trim());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _markReview(Map<String, dynamic> booking) async {
    final id = (booking['id'] ?? booking['bookingId'] ?? '').toString();
    if (id.isEmpty) return;
    setState(() => _busy = true);
    try {
      final text = await LiveSessionService.instance.markInReview(id);
      if (!mounted) return;
      _snack(text.isEmpty ? 'تم تحويل الحجز لقيد المراجعة' : text);
      _load();
    } on FirebaseFunctionsException catch (e) {
      if (mounted) _snack((e.message ?? '').trim().isEmpty ? 'تعذر تحويل الحجز للمراجعة' : e.message!.trim());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _stateLabel(Object? v) {
    switch ('${v ?? ''}'.toLowerCase()) {
      case 'completed':
      case 'done':
        return 'مكتمل';
      case 'reserved':
      case 'booked':
      case 'active':
        return 'محجوز';
      case 'review':
      case 'in_review':
      case 'pending':
        return 'قيد المراجعة';
      default:
        return '${v ?? ''}';
    }
  }

  Widget _card(String label, String value, IconData icon, Color color) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        decoration: BoxDecoration(color: AppColors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(height: 8),
          Text(value, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: color)),
          const SizedBox(height: 2),
          Text(label, style: const TextStyle(fontSize: 11.5, color: AppColors.muted)),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = _credit;
    return Scaffold(
      appBar: AppBar(title: const Text('رصيد الجلسات المباشرة')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.red)),
                      const SizedBox(height: 12),
                      FilledButton(onPressed: _load, child: const Text('إعادة المحاولة')),
                    ]),
                  ),
                )
              : ListView(padding: const EdgeInsets.all(16), children: [
                  if (c == null) const SizedBox.shrink() else ...[
                    Row(children: [
                      _card('متاح', '${c.available}', Icons.account_balance_wallet_outlined, AppColors.primary),
                      const SizedBox(width: 10),
                      _card('محجوز', '${c.reserved}', Icons.event_available_outlined, AppColors.accent),
                    ]),
                    const SizedBox(height: 10),
                    Row(children: [
                      _card('قيد المراجعة', '${c.review}', Icons.hourglass_bottom_outlined, AppColors.coral),
                      const SizedBox(width: 10),
                      if (c.used != null)
                        _card('مستخدم', '${c.used}', Icons.trending_up, AppColors.muted)
                      else if (c.total != null)
                        _card('الإجمالي', '${c.total}', Icons.savings_outlined, AppColors.muted)
                      else
                        const Spacer(),
                    ]),
                    const SizedBox(height: 18),
                    Text(c.text('bookTitle', fallback: 'احجز جلسة مباشرة'), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                    const SizedBox(height: 8),
                    Wrap(spacing: 8, children: [
                      for (final t in const ['audio', 'video'])
                        ChoiceChip(
                          label: Text(t == 'audio' ? 'صوتية' : 'فيديو'),
                          selected: _type == t,
                          onSelected: (_) => setState(() => _type = t),
                        ),
                    ]),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      value: _recording,
                      onChanged: (v) => setState(() => _recording = v),
                      title: const Text('تسجيل الجلسة'),
                    ),
                    Wrap(spacing: 8, children: [
                      for (final h in const [1, 2, 3])
                        ChoiceChip(
                          label: Text('$h ساعة'),
                          selected: _hours == h,
                          onSelected: (_) => setState(() => _hours = h),
                        ),
                    ]),
                    const SizedBox(height: 10),
                    ElevatedButton(onPressed: _busy ? null : _book, child: Text(_busy ? 'جارٍ...' : 'احجز الجلسة')),
                    if (c.bookings.isNotEmpty) ...[
                      const SizedBox(height: 22),
                      const Text('حجوزاتي', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                      const SizedBox(height: 8),
                      for (final b in c.bookings)
                        Card(
                          child: ListTile(
                            title: Text('${b['title'] ?? b['groupName'] ?? 'جلسة مباشرة'}'),
                            subtitle: Text([
                              _stateLabel(b['status']),
                              if (b['type'] != null) b['type'] == 'audio' ? 'صوتية' : 'فيديو',
                              if (b['hours'] != null) '${b['hours']} ساعة',
                              if (b['cost'] != null) '${_money(b['cost'] as num)}',
                            ].join(' • ')),
                            trailing: PopupMenuButton<String>(
                              onSelected: (v) {
                                if (v == 'end') _end(b);
                                if (v == 'review') _markReview(b);
                              },
                              itemBuilder: (_) => const [
                                PopupMenuItem(value: 'end', child: Text('إنهاء الجلسة')),
                                PopupMenuItem(value: 'review', child: Text('قيد المراجعة')),
                              ],
                            ),
                          ),
                        ),
                    ],
                    if (c.movements.isNotEmpty) ...[
                      const SizedBox(height: 22),
                      const Text('سجل الحركة', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                      const SizedBox(height: 6),
                      for (final m in c.movements)
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.swap_vert, size: 18, color: AppColors.muted),
                          title: Text('${m['title'] ?? m['note'] ?? m['reason'] ?? ''}'),
                          trailing: Text('${m['minutes'] ?? m['amount'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.w700)),
                          subtitle: (m['at'] ?? m['date'] ?? '') == '' ? null : Text('${m['at'] ?? m['date']}'),
                        ),
                    ],
                  ],
                ]),
    );
  }
}
