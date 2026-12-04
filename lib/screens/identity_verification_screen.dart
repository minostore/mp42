import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../services/api_functions.dart';
import '../theme/app_theme.dart';

/// توثيق الهوية: يرسل صور الهوية إلى الخادم ليراجعها فريق فهمت (لا تُعرض لأي مستخدم).
class IdentityVerificationScreen extends StatefulWidget {
  const IdentityVerificationScreen({super.key});
  @override
  State<IdentityVerificationScreen> createState() => _IdentityVerificationScreenState();
}

class _IdentityVerificationScreenState extends State<IdentityVerificationScreen> {
  static const int _maxBytes = 480 * 1024;
  bool _loading = true;
  bool _sending = false;
  String _status = 'none';
  String _reason = '';
  String? _error;
  String _docType = 'national_id';
  String? _front;
  String? _back;
  String? _selfie;

  static const _docLabels = <String, String>{
    'national_id': 'بطاقة الرقم القومي',
    'passport': 'جواز السفر',
    'driver_license': 'رخصة القيادة',
  };

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final r = await FirebaseFunctions.instanceFor(region: 'us-central1').httpsCallable('getIdentityStatus').call<Map<String, dynamic>>({});
      final d = r.data;
      _status = (d['identityStatus'] ?? (d['verified'] == true ? 'verified' : 'none')).toString();
      _reason = (d['rejectReason'] ?? '').toString();
    } catch (e) {
      _error = 'تعذر تحميل حالة التوثيق: ${e is FirebaseFunctionsException ? (e.message ?? e.code) : e}';
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<String?> _pick(ImageSource source, {bool front = false}) async {
    try {
      final x = await ImagePicker().pickImage(
        source: source,
        maxWidth: 1000,
        maxHeight: 1000,
        imageQuality: 55,
        preferredCameraDevice: front ? CameraDevice.front : CameraDevice.rear,
      );
      if (x == null) return null;
      final bytes = await x.readAsBytes();
      if (bytes.length > _maxBytes) {
        if (mounted) setState(() => _error = 'الصورة كبيرة، التقط صورة أخرى أو اختر صورة أصغر.');
        return null;
      }
      final lower = x.path.toLowerCase();
      final mime = lower.endsWith('.png') ? 'image/png' : (lower.endsWith('.webp') ? 'image/webp' : 'image/jpeg');
      if (mounted) setState(() => _error = null);
      return 'data:$mime;base64,${base64Encode(bytes)}';
    } catch (e) {
      if (mounted) setState(() => _error = 'تعذر اختيار الصورة: $e');
      return null;
    }
  }

  Future<void> _choose(void Function(String) set, {bool front = false}) async {
    final src = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(leading: const Icon(Icons.photo_camera_outlined), title: const Text('التقاط بالكاميرا'), onTap: () => Navigator.pop(ctx, ImageSource.camera)),
          ListTile(leading: const Icon(Icons.photo_library_outlined), title: const Text('اختيار من المعرض'), onTap: () => Navigator.pop(ctx, ImageSource.gallery)),
        ]),
      ),
    );
    if (src == null) return;
    final data = await _pick(src, front: front);
    if (data != null && mounted) setState(() => set(data));
  }

  Future<void> _submit() async {
    if (_front == null) { setState(() => _error = 'أضف صورة الوجه الأمامي للوثيقة'); return; }
    if (_docType != 'passport' && _back == null) { setState(() => _error = 'أضف صورة الوجه الخلفي للوثيقة'); return; }
    if (_selfie == null) { setState(() => _error = 'أضف صورة وجهك (سيلفي) عشان نقدر نطابقها مع الوثيقة'); return; }
    setState(() { _sending = true; _error = null; });
    try {
      await FirebaseFunctions.instanceFor(region: 'us-central1').httpsCallable('submitIdentityVerification').call<Map<String, dynamic>>({
        'docType': _docType,
        'front': _front,
        if (_docType != 'passport' && _back != null) 'back': _back,
        if (_selfie != null) 'selfie': _selfie,
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم إرسال طلب التوثيق وسيراجعه الفريق')));
      }
      _front = null; _back = null; _selfie = null;
      await _load();
    } catch (e) {
      if (mounted) setState(() => _error = 'تعذر إرسال الطلب: ${e is FirebaseFunctionsException ? (e.message ?? e.code) : e}');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Widget _slot(String title, String? data, VoidCallback onTap) {
    return Card(
      child: ListTile(
        leading: data == null ? const Icon(Icons.add_a_photo_outlined) : const Icon(Icons.check_circle, color: Colors.green),
        title: Text(title),
        subtitle: Text(data == null ? 'اضغط لإضافة صورة' : 'تمت إضافة الصورة (اضغط للتغيير)'),
        onTap: _sending ? null : onTap,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('توثيق الهوية')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.all(16), children: [
              _statusCard(),
              if (_status == 'none' || _status == 'rejected') ...[
                const SizedBox(height: 14),
                const Card(
                  child: Padding(
                    padding: EdgeInsets.all(14),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('وثّق هويتك في 3 خطوات', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
                      SizedBox(height: 8),
                      Text('١. اختار نوع الوثيقة (بطاقة الرقم القومي أو جواز السفر أو رخصة القيادة).', style: TextStyle(height: 1.7, fontSize: 13)),
                      Text('٢. ارفع صورة واضحة للوجه الأمامي والخلفي للبطاقة، وصورة وجهك (سيلفي).', style: TextStyle(height: 1.7, fontSize: 13)),
                      Text('٣. فريق فهمت بيراجع الطلب ويأكد التوثيق، وبتوصلك النتيجة في الإشعارات.', style: TextStyle(height: 1.7, fontSize: 13)),
                      SizedBox(height: 6),
                      Text('التوثيق مطلوب لإنشاء أول مجموعة أو رفع أول كورس أو تقديم أول عرض تفهيم.', style: TextStyle(height: 1.7, fontSize: 12.5, fontWeight: FontWeight.w700)),
                    ]),
                  ),
                ),
                const SizedBox(height: 16),
                const Text('نوع الوثيقة', style: TextStyle(fontWeight: FontWeight.w900)),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  value: _docType,
                  items: [for (final e in _docLabels.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                  onChanged: _sending ? null : (v) => setState(() => _docType = v ?? _docType),
                ),
                const SizedBox(height: 12),
                _slot('الوجه الأمامي', _front, () => _choose((d) => _front = d)),
                if (_docType != 'passport') _slot('الوجه الخلفي', _back, () => _choose((d) => _back = d)),
                _slot('صورة وجهك (سيلفي)', _selfie, () => _choose((d) => _selfie = d, front: true)),
                const SizedBox(height: 6),
                const Text('الصور تُرسل بشكل مشفّر ويراجعها فريق فهمت فقط، ولا تظهر لأي مستخدم.', style: TextStyle(color: AppColors.muted, height: 1.6)),
                if (_error != null)
                  Container(
                    margin: const EdgeInsets.only(top: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: const Color(0xFFFEF2F2), borderRadius: BorderRadius.circular(12)),
                    child: Text(_error!, style: const TextStyle(color: Color(0xFFB91C1C), fontWeight: FontWeight.w700)),
                  ),
                const SizedBox(height: 14),
                ElevatedButton(
                  onPressed: _sending ? null : _submit,
                  child: _sending ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Text('إرسال للمراجعة'),
                ),
              ] else if (_error != null)
                Padding(padding: const EdgeInsets.only(top: 12), child: Text(_error!, style: const TextStyle(color: Color(0xFFB91C1C)))),
            ]),
    );
  }

  Widget _statusCard() {
    late final IconData icon;
    late final Color color;
    late final String title;
    late final String body;
    switch (_status) {
      case 'verified':
        icon = Icons.verified; color = const Color(0xFF2563EB); title = 'حسابك موثّق'; body = 'تمت مراجعة هويتك. تظهر علامة التوثيق بجانب اسمك.';
        break;
      case 'pending':
        icon = Icons.hourglass_top; color = Colors.orange; title = 'قيد المراجعة'; body = 'استلمنا طلبك وسيراجعه الفريق قريبًا.';
        break;
      case 'rejected':
        icon = Icons.error_outline; color = Colors.red; title = 'تم رفض الطلب'; body = _reason.isEmpty ? 'يمكنك إرسال طلب جديد بصور أوضح.' : 'السبب: $_reason';
        break;
      default:
        icon = Icons.badge_outlined; color = AppColors.muted; title = 'الهوية غير موثّقة'; body = 'وثّق هويتك لتتمكن من إنشاء المجموعات وتقديم العروض ورفع الكورسات وطلب السحب.';
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(children: [
          Icon(icon, size: 40, color: color),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
            const SizedBox(height: 4),
            Text(body, style: const TextStyle(height: 1.6)),
          ])),
        ]),
      ),
    );
  }
}
