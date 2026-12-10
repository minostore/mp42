import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';

import '../services/api_functions.dart';
import '../services/identity_service.dart';
import '../services/support_contact.dart';
import '../theme/app_theme.dart';

/// توثيق الهوية: رفع صورة البطاقة (وجه وضهر) + سيلفي، مع تعليمات تصوير واضحة قبل الرفع،
/// والحالة بتاعة الطلب (غير موثّق / قيد المراجعة / موثّق / مرفوض بسببه) من السيرفر.
class IdentityVerificationScreen extends StatefulWidget {
  /// حالة جاهزة للعرض (للاختبارات/المعاينة) — لو موجودة مفيش استدعاء للسيرفر.
  final IdentityStatus? initialStatus;
  const IdentityVerificationScreen({super.key, this.initialStatus});

  @override
  State<IdentityVerificationScreen> createState() => _IdentityVerificationScreenState();
}

enum _Slot { front, back, selfie }

class _IdentityVerificationScreenState extends State<IdentityVerificationScreen> {
  final ImagePicker _picker = ImagePicker();
  final Map<_Slot, File> _files = <_Slot, File>{};
  String _docType = 'national_id';
  IdentityStatus _status = const IdentityStatus();
  bool _loading = true;
  bool _submitting = false;
  String _loadError = '';
  String _submitError = '';

  bool get _canUpload => _status.status == 'none' || _status.status == 'rejected';

  @override
  void initState() {
    super.initState();
    final initial = widget.initialStatus;
    if (initial != null) {
      _status = initial;
      _loading = false;
    } else {
      _load();
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = '';
    });
    try {
      final s = await IdentityService.fetch();
      if (!mounted) return;
      setState(() {
        _status = s;
        _loading = false;
      });
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = (e.message ?? 'تعذر تحميل حالة التوثيق.').trim();
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = 'تعذر تحميل حالة التوثيق.';
      });
    }
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _pick(_Slot slot) async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: const Text('تصوير بالكاميرا'),
            onTap: () => Navigator.pop(ctx, ImageSource.camera),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('اختيار من المعرض'),
            onTap: () => Navigator.pop(ctx, ImageSource.gallery),
          ),
        ]),
      ),
    );
    if (source == null) return;
    if (source == ImageSource.camera) {
      final granted = await Permission.camera.request();
      if (!granted.isGranted) {
        _snack('لازم تسمح بالكاميرا عشان تصوّر الوثيقة.');
        return;
      }
    }
    XFile? picked;
    try {
      picked = await _picker.pickImage(
        source: source,
        maxWidth: 1280,
        imageQuality: 55,
        preferredCameraDevice: slot == _Slot.selfie ? CameraDevice.front : CameraDevice.rear,
      );
    } catch (_) {
      _snack('تعذر فتح الكاميرا أو المعرض.');
      return;
    }
    if (picked == null) return;
    final size = await picked.length();
    if (size > IdentityService.maxImageBytes) {
      _snack('الصورة كبيرة (${(size / 1024).round()} كيلوبايت). صوّرها تاني أو اختار صورة أصغر.');
      return;
    }
    if (!mounted) return;
    setState(() {
      _files[slot] = File(picked!.path);
      _submitError = '';
    });
  }

  Future<void> _submit() async {
    final missing = <String>[
      if (_files[_Slot.front] == null) 'صورة وجه البطاقة',
      if (_docType != 'passport' && _files[_Slot.back] == null) 'صورة ضهر البطاقة',
      if (_files[_Slot.selfie] == null) 'صورة السيلفي',
    ];
    if (missing.isNotEmpty) {
      _snack('ناقص: ${missing.join('، ')}.');
      return;
    }
    setState(() {
      _submitting = true;
      _submitError = '';
    });
    try {
      final status = await IdentityService.submit(
        docType: _docType,
        front: _files[_Slot.front]!,
        back: _docType == 'passport' ? null : _files[_Slot.back],
        selfie: _files[_Slot.selfie],
      );
      if (!mounted) return;
      setState(() {
        _status = IdentityStatus(status: status, verified: status == 'verified');
        _files.clear();
      });
      _snack('تم إرسال الوثائق. طلبك قيد المراجعة من فريق المنصة.');
    } on FirebaseFunctionsException catch (e) {
      if (!mounted) return;
      setState(() => _submitError = (e.message ?? 'تعذر إرسال الوثائق.').trim());
    } catch (_) {
      if (!mounted) return;
      setState(() => _submitError = 'تعذر إرسال الوثائق.');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('توثيق الهوية')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  _statusCard(),
                  if (_loadError.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Card(
                      color: AppColors.accentLight,
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          Text(_loadError, style: const TextStyle(height: 1.7)),
                          const SizedBox(height: 8),
                          OutlinedButton(onPressed: _load, child: const Text('إعادة المحاولة')),
                        ]),
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  if (_canUpload) ...[
                    _instructionsCard(),
                    const SizedBox(height: 14),
                    _docTypeCard(),
                    const SizedBox(height: 14),
                    _uploadTile(_Slot.front, 'وجه البطاقة', 'الصفحة اللي فيها صورتك وبياناتك.'),
                    const SizedBox(height: 10),
                    if (_docType != 'passport') ...[
                      _uploadTile(_Slot.back, 'ضهر البطاقة', 'الصفحة التانية كاملة.'),
                      const SizedBox(height: 10),
                    ],
                    _uploadTile(_Slot.selfie, 'صورة سيلفي', 'وجهك واضح لوحده من غير فلتر.'),
                    if (_submitError.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Text(_submitError, style: const TextStyle(color: AppColors.coral, height: 1.7)),
                    ],
                    const SizedBox(height: 16),
                    ElevatedButton(
                      onPressed: _submitting ? null : _submit,
                      child: _submitting
                          ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Text('إرسال الوثائق للمراجعة'),
                    ),
                  ] else
                    _lockedNote(),
                  const SizedBox(height: 18),
                  const Text(
                    'بيانات الهوية بتتراجع من فريق المنصة، ومش بتظهر لأي مستخدم تاني.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: AppColors.muted, height: 1.7),
                  ),
                  const SizedBox(height: 10),
                  const SupportWhatsAppButton(
                    label: 'كلّم خدمة العملاء على واتساب',
                    message: 'مرحبًا، محتاج مساعدة في توثيق الهوية في حسابي على فهمت.',
                  ),
                ],
              ),
            ),
    );
  }

  Widget _statusCard() {
    late final Color bg;
    late final Color fg;
    late final IconData icon;
    switch (_status.status) {
      case 'verified':
        bg = AppColors.primaryLight;
        fg = AppColors.primaryDark;
        icon = Icons.verified_outlined;
        break;
      case 'pending':
        bg = AppColors.goldLight;
        fg = AppColors.accent;
        icon = Icons.hourglass_top_outlined;
        break;
      case 'rejected':
        bg = AppColors.accentLight;
        fg = AppColors.coral;
        icon = Icons.report_gmailerrorred_outlined;
        break;
      default:
        bg = AppColors.paperDim;
        fg = AppColors.muted;
        icon = Icons.badge_outlined;
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(icon, color: fg),
          const SizedBox(width: 10),
          Expanded(child: Text('حالة التوثيق: ${_status.label}', style: TextStyle(fontWeight: FontWeight.w800, color: fg, fontSize: 15))),
        ]),
        const SizedBox(height: 8),
        Text(
          _status.status == 'verified'
              ? 'هويتك موثّقة. الاسم ورقم الهاتف والسن مقفولين ومش بيتغيروا من التطبيق.'
              : _status.status == 'pending'
                  ? 'طلبك وصل وبيراجعه فريق المنصة. مش محتاج ترفع حاجة تانية دلوقتي.'
                  : _status.status == 'rejected'
                      ? 'الطلب اترفض. اقرأ سبب الرفض فوق وارفع الوثائق من جديد.'
                      : 'لسه موثقتش هويتك. التوثيق مطلوب للخدمات اللي بتخص حسابك.',
          style: const TextStyle(height: 1.7, fontSize: 13),
        ),
        if (_status.isRejected && _status.rejectReason.isNotEmpty) ...[
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: AppColors.white, borderRadius: BorderRadius.circular(10), border: Border.all(color: AppColors.line)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('سبب الرفض', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AppColors.muted)),
              const SizedBox(height: 4),
              Text(_status.rejectReason, style: const TextStyle(height: 1.7)),
            ]),
          ),
        ],
      ]),
    );
  }

  Widget _instructionsCard() {
    const items = <String>[
      'صوّر البطاقة على سطح مستوي وإضاءة كويسة، من غير انعكاس ضوء أو ظل.',
      'خلي الأربع حواف ظاهرة، وما تحطش صوابعك على البيانات.',
      'صورة السيلفي: وشك واضح لوحده، من غير نضارة أو كاب، وخلفية بسيطة.',
      'لازم الصورة تكون حقيقية وحديثة، مش صورة شاشة ولا صورة قديمة.',
    ];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: const [
            Icon(Icons.info_outline, size: 18, color: AppColors.primaryDark),
            SizedBox(width: 8),
            Text('قبل ما تصوّر', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
          ]),
          const SizedBox(height: 8),
          ...items.map((t) => Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('•  ', style: TextStyle(height: 1.7)),
                  Expanded(child: Text(t, style: const TextStyle(height: 1.7, fontSize: 13))),
                ]),
              )),
        ]),
      ),
    );
  }

  Widget _docTypeCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String>(
            value: _docType,
            isExpanded: true,
            items: IdentityService.docTypes
                .map((t) => DropdownMenuItem<String>(value: t, child: Text('نوع الوثيقة: ${IdentityService.docTypeLabels[t] ?? t}')))
                .toList(),
            onChanged: _submitting
                ? null
                : (v) {
                    if (v == null) return;
                    setState(() {
                      _docType = v;
                      if (v == 'passport') _files.remove(_Slot.back);
                    });
                  },
          ),
        ),
      ),
    );
  }

  Widget _uploadTile(_Slot slot, String title, String hint) {
    final file = _files[slot];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Container(
              width: 64,
              height: 64,
              color: AppColors.paperDim,
              child: file == null
                  ? const Icon(Icons.image_outlined, color: AppColors.muted)
                  : Image.file(file, fit: BoxFit.cover),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
              const SizedBox(height: 2),
              Text(hint, style: const TextStyle(fontSize: 12, color: AppColors.muted, height: 1.5)),
            ]),
          ),
          const SizedBox(width: 8),
          TextButton(
            onPressed: _submitting ? null : () => _pick(slot),
            child: Text(file == null ? 'تصوير' : 'تغيير'),
          ),
        ]),
      ),
    );
  }

  Widget _lockedNote() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(children: [
          const Icon(Icons.lock_outline, size: 18, color: AppColors.muted),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _status.status == 'verified'
                  ? 'هويتك موثّقة بالفعل، مفيش حاجة ترفعها.'
                  : 'مش متاح ترفع وثائق تانية أثناء المراجعة. لو البيانات اتغيّرت كلّم خدمة العملاء على واتساب.',
              style: const TextStyle(height: 1.7, fontSize: 13),
            ),
          ),
        ]),
      ),
    );
  }
}
