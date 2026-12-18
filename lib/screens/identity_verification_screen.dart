import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';

import '../hub/hub_common.dart';
import '../services/api_functions.dart';
import '../services/identity_service.dart';
import '../services/support_contact.dart';
import '../theme/app_theme.dart';

/// توثيق الهوية خطوة بخطوة: السيلفي (ماسك الوثيقة) → الوجه الأمامي → الوجه الخلفي.
/// كل صورة بتظهر للمستخدم قبل ما تتخزن، وبيختار «إعادة» أو «حفظ»، وبعد التلاتة بيتبعت الطلب.
/// الحالة (غير موثّق / قيد المراجعة / موثّق / مرفوض بسببه) بتيجي من السيرفر.
class IdentityVerificationScreen extends StatefulWidget {
  /// حالة جاهزة للعرض (للاختبارات/المعاينة) — لو موجودة مفيش استدعاء للسيرفر.
  final IdentityStatus? initialStatus;

  /// صورة معلّقة جاهزة للمعاينة (للاختبارات بس): بتفتح شاشة «إعادة/حفظ» من غير كاميرا.
  final String? initialPendingPath;
  const IdentityVerificationScreen({super.key, this.initialStatus, this.initialPendingPath});

  @override
  State<IdentityVerificationScreen> createState() => _IdentityVerificationScreenState();
}

enum _Slot { selfie, front, back }

class _IdentityVerificationScreenState extends State<IdentityVerificationScreen> {
  final ImagePicker _picker = ImagePicker();
  final Map<_Slot, File> _files = <_Slot, File>{};
  final Set<_Slot> _skipped = <_Slot>{};
  final TextEditingController _docNumber = TextEditingController();
  String _docType = 'national_id';
  List<String> _docTypes = IdentityService.docTypes;
  IdentityStatus _status = const IdentityStatus();
  File? _pending;
  bool _loading = true;
  bool _submitting = false;
  String _loadError = '';
  String _submitError = '';
  String _docNumberError = '';

  bool get _canUpload => _status.status == 'none' || _status.status == 'rejected';

  /// الخطوة الحالية: أول خانة لسه مش محفوظة (أو متخطّاة).
  _Slot? get _currentStep {
    for (final s in const [_Slot.selfie, _Slot.front, _Slot.back]) {
      if (_files[s] != null || _skipped.contains(s)) continue;
      return s;
    }
    return null;
  }

  int get _stepNumber {
    switch (_currentStep) {
      case _Slot.selfie:
        return 1;
      case _Slot.front:
        return 2;
      case _Slot.back:
        return 3;
      default:
        return 3;
    }
  }

  @override
  void initState() {
    super.initState();
    if (widget.initialPendingPath != null) _pending = File(widget.initialPendingPath!);
    final initial = widget.initialStatus;
    if (initial != null) {
      _status = initial;
      _applyServerDocTypes(initial);
      _loading = false;
    } else {
      _load();
    }
  }

  @override
  void dispose() {
    _docNumber.dispose();
    super.dispose();
  }

  /// نوعان بس: بنعرض بس اللي السيرفر بيقبله من الاتنين (لو السيرفر لسه بيرجّع أنواع قديمة منعرضهاش).
  void _applyServerDocTypes(IdentityStatus status) {
    final fromServer = status.serverDocTypes.where(IdentityService.docTypes.contains).toList();
    _docTypes = fromServer.isEmpty ? IdentityService.docTypes : fromServer;
    if (!_docTypes.contains(_docType)) _docType = _docTypes.first;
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
        _applyServerDocTypes(s);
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
    // مش بتتخزن على طول: بتتعرض للمستخدم يختار «إعادة» أو «حفظ».
    setState(() {
      _pending = File(picked!.path);
      _submitError = '';
    });
  }

  /// «حفظ»: بتثبت الصورة الحالية وتنقل للخطوة اللي بعدها.
  void _savePending(_Slot slot) {
    final file = _pending;
    if (file == null) return;
    setState(() {
      _files[slot] = file;
      _skipped.remove(slot);
      _pending = null;
      _submitError = '';
    });
  }

  /// «إعادة»: ترمي الصورة الحالية وتفتح الكاميرا تاني لنفس الخطوة.
  Future<void> _retake(_Slot slot) async {
    setState(() => _pending = null);
    await _pick(slot);
  }

  void _changeStep(_Slot slot) {
    setState(() {
      _files.remove(slot);
      _skipped.remove(slot);
      _pending = null;
    });
  }

  Future<void> _submit() async {
    final numberError = IdentityService.validateDocNumber(_docType, _docNumber.text);
    final missing = <String>[
      if (_files[_Slot.selfie] == null) 'صورة السيلفي وأنت ماسك الوثيقة',
      if (_files[_Slot.front] == null) 'صورة الوجه الأمامي',
      if (IdentityService.backRequired(_docType) && _files[_Slot.back] == null) 'صورة الوجه الخلفي',
    ];
    if (numberError != null) setState(() => _docNumberError = numberError);
    if (numberError != null || missing.isNotEmpty) {
      if (missing.isNotEmpty) _snack('ناقص: ${missing.join('، ')}.');
      return;
    }
    setState(() {
      _submitting = true;
      _submitError = '';
      _docNumberError = '';
    });
    try {
      final status = await IdentityService.submit(
        docType: _docType,
        docNumber: _docNumber.text,
        front: _files[_Slot.front]!,
        back: _files[_Slot.back],
        selfie: _files[_Slot.selfie],
      );
      if (!mounted) return;
      setState(() {
        _status = IdentityStatus(status: status, verified: status == 'verified');
        _files.clear();
        _skipped.clear();
        _pending = null;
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
                    _docTypeCard(),
                    const SizedBox(height: 12),
                    _docNumberField(),
                    const SizedBox(height: 16),
                    _stepsCard(),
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

  // ---------- الحالة ----------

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

  // ---------- نوع الوثيقة ورقمها ----------

  Widget _docTypeCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String>(
            value: _docType,
            isExpanded: true,
            items: _docTypes
                .map((t) => DropdownMenuItem<String>(value: t, child: Text('نوع الوثيقة: ${IdentityService.docTypeLabels[t] ?? t}')))
                .toList(),
            onChanged: _submitting
                ? null
                : (v) {
                    if (v == null) return;
                    setState(() {
                      _docType = v;
                      _docNumberError = '';
                      if (!IdentityService.backRequired(v)) {
                        _files.remove(_Slot.back);
                        _skipped.remove(_Slot.back);
                      }
                    });
                  },
          ),
        ),
      ),
    );
  }

  Widget _docNumberField() {
    return TextField(
      controller: _docNumber,
      enabled: !_submitting,
      keyboardType: _docType == 'passport' ? TextInputType.text : TextInputType.number,
      textDirection: TextDirection.ltr,
      onChanged: (_) {
        if (_docNumberError.isNotEmpty) setState(() => _docNumberError = '');
      },
      decoration: InputDecoration(
        labelText: IdentityService.docNumberLabel(_docType),
        hintText: IdentityService.docNumberHint(_docType),
        errorText: _docNumberError.isEmpty ? null : _docNumberError,
        prefixIcon: const Icon(Icons.numbers_outlined),
      ),
    );
  }

  // ---------- الخطوات ----------

  Widget _stepsCard() {
    final current = _currentStep;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (current != null) ...[
        _instructionsCard(),
        const SizedBox(height: 12),
      ],
      if (_files[_Slot.selfie] != null) _savedRow(_Slot.selfie, 'صورة السيلفي (ماسك الوثيقة)'),
      if (_files[_Slot.front] != null) _savedRow(_Slot.front, 'الوجه الأمامي'),
      if (_files[_Slot.back] != null) _savedRow(_Slot.back, 'الوجه الخلفي'),
      if (current != null) ...[
        const SizedBox(height: 10),
        _stepCard(current),
      ],
      // بند 52: تحت الرسالة زر «توثيق الهوية» يفتح صفحة التوثيق على المنصة بنفس الحساب.
      const SizedBox(height: 12),
      FilledButton.icon(
        onPressed: () => openWebPage(context, '/verify-identity', inApp: false),
        icon: const Icon(Icons.verified_user_outlined, size: 18),
        label: const Text('توثيق الهوية'),
      ),
      if (current == null) ...[
        const SizedBox(height: 14),
        if (_submitError.isNotEmpty) ...[
          Text(_submitError, style: const TextStyle(color: AppColors.coral, height: 1.7)),
          const SizedBox(height: 10),
        ],
        ElevatedButton(
          onPressed: _submitting ? null : _submit,
          child: _submitting
              ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('إرسال الوثائق للمراجعة'),
        ),
      ],
    ]);
  }

  String _stepTitle(_Slot slot) {
    switch (slot) {
      case _Slot.selfie:
        return 'الخطوة 1: صورة سيلفي وأنت ماسك الوثيقة';
      case _Slot.front:
        return 'الخطوة 2: الوجه الأمامي للوثيقة';
      case _Slot.back:
        return IdentityService.backRequired(_docType)
            ? 'الخطوة 3: الوجه الخلفي للوثيقة'
            : 'الخطوة 3: الوجه الخلفي للوثيقة (اختياري)';
    }
  }

  String _stepHint(_Slot slot) {
    switch (slot) {
      case _Slot.selfie:
        return 'وشك والوثيقة ظاهرين في نفس الصورة، والوثيقة جنب وشك مش بعيد عنه.';
      case _Slot.front:
        return 'الصفحة اللي فيها صورتك وبياناتك، والأربع حواف ظاهرة.';
      case _Slot.back:
        return IdentityService.backRequired(_docType)
            ? 'الصفحة التانية كاملة، من غير انعكاس ضوء.'
            : 'صفحة البيانات في الجواز لو متاحة، وتقدر تتخطى الخطوة دي.';
    }
  }

  Widget _stepCard(_Slot slot) {
    final pending = _pending;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(color: AppColors.primaryLight, borderRadius: BorderRadius.circular(8)),
              child: Text('$_stepNumber/3', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AppColors.primaryDark)),
            ),
            const SizedBox(width: 8),
            Expanded(child: Text(_stepTitle(slot), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14))),
          ]),
          const SizedBox(height: 6),
          Text(_stepHint(slot), style: const TextStyle(fontSize: 12.5, color: AppColors.muted, height: 1.6)),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Container(
              height: 230,
              color: AppColors.paperDim,
              alignment: Alignment.center,
              child: pending == null
                  ? const Column(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.add_a_photo_outlined, size: 34, color: AppColors.muted),
                      SizedBox(height: 8),
                      Text('لسه مفيش صورة', style: TextStyle(fontSize: 12, color: AppColors.muted)),
                    ])
                  : Image.file(pending, fit: BoxFit.contain, width: double.infinity),
            ),
          ),
          const SizedBox(height: 12),
          if (pending == null)
            Row(children: [
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: _submitting ? null : () => _pick(slot),
                  icon: const Icon(Icons.photo_camera_outlined, size: 18),
                  label: const Text('تصوير'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _submitting ? null : () => _pick(slot),
                  icon: const Icon(Icons.photo_library_outlined, size: 18),
                  label: const Text('من المعرض'),
                ),
              ),
            ])
          else
            Row(children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _submitting ? null : () => _retake(slot),
                  icon: const Icon(Icons.refresh, size: 18),
                  label: const Text('إعادة'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: _submitting ? null : () => _savePending(slot),
                  icon: const Icon(Icons.check, size: 18),
                  label: const Text('حفظ'),
                ),
              ),
            ]),
          if (slot == _Slot.back && !IdentityService.backRequired(_docType))
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: TextButton(
                onPressed: _submitting
                    ? null
                    : () => setState(() {
                          _skipped.add(_Slot.back);
                          _pending = null;
                        }),
                child: const Text('تخطي الخطوة دي'),
              ),
            ),
        ]),
      ),
    );
  }

  Widget _savedRow(_Slot slot, String title) {
    final file = _files[slot];
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Row(children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(width: 46, height: 46, child: Image.file(file!, fit: BoxFit.cover)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Row(children: [
              const Icon(Icons.check_circle, size: 16, color: AppColors.primaryDark),
              const SizedBox(width: 6),
              Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13))),
            ]),
          ),
          TextButton(
            onPressed: _submitting ? null : () => _changeStep(slot),
            child: const Text('تغيير'),
          ),
        ]),
      ),
    );
  }

  Widget _instructionsCard() {
    const items = <String>[
      'صوّر على سطح مستوي وإضاءة كويسة، من غير انعكاس ضوء أو ظل.',
      'خلي الأربع حواف ظاهرة، وما تحطش صوابعك على البيانات أو الرقم.',
      'اكتب رقم الوثيقة زي ما هو مكتوب بالظبط، بدون مسافات.',
      'من غير نضارة أو كاب أو فلتر، وخلفية بسيطة، وصورة حديثة مش صورة شاشة.',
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
