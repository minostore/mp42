import 'dart:io';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../models/user_profile.dart';
import '../services/admin_view_mode.dart';
import '../services/firestore_service.dart';
import '../services/media_upload.dart';
import '../services/owner_profile_service.dart';
import '../services/support_contact.dart';
import '../theme/app_theme.dart';
import '../widgets/user_avatar.dart';

class EditProfileScreen extends StatefulWidget {
  final UserProfile profile;
  const EditProfileScreen({super.key, required this.profile});

  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends State<EditProfileScreen> {
  late final TextEditingController _name;
  XFile? _picked;
  bool _saving = false;

  /// الهوية متوثقة؟ والاسم بيتقفل بعد التوثيق إلا للمالك.
  bool _verified = false;
  /// المستخدم الحالي مالك المنصة؟ (بييجي من السيرفر)
  bool _isOwner = false;

  /// بريد الحساب للعرض فقط: من ملف المستخدم، ولو فاضي من حساب الدخول.
  String get _email {
    final fromProfile = widget.profile.email.trim();
    if (fromProfile.isNotEmpty) return fromProfile;
    return FirebaseAuth.instance.currentUser?.email ?? '';
  }

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.profile.name);
    _loadLocks();
  }

  Future<void> _loadLocks() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    try {
      final snap = await FirebaseFirestore.instance.collection('users').doc(user.uid).get();
      final verified = (snap.data()?['verificationStatus'] ?? '').toString() == 'verified';
      if (mounted) setState(() => _verified = verified);
    } catch (_) {
      // مشكلة شبكة: نسيب الحالة على إنها غير موثقة، والسيرفر هو المرجع في الحفظ.
    }
    final owner = await OwnerProfileService.isOwner();
    if (mounted) setState(() => _isOwner = owner);
  }

  /// الاسم بيتعدل من التطبيق لو الهوية لسه مش موثقة، أو لو المستخدم هو المالك بعد كلمة المرور.
  bool get _canEditName => !_verified || _isOwner;

  /// تأكيد كلمة المرور قبل تغيير اسم المالك (زي تسجيل الخروج من كل الأجهزة).
  Future<bool> _confirmOwnerPassword() async {
    final user = FirebaseAuth.instance.currentUser;
    final email = (user?.email ?? _email).trim();
    if (user == null || email.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('الحساب غير مربوط ببريد إلكتروني، فلا يمكن تأكيد كلمة المرور.')));
      }
      return false;
    }
    final pass = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تأكيد كلمة المرور'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('تغيير الاسم بيتطلب كلمة المرور. اكتبها لتأكيد الطلب.'),
          const SizedBox(height: 12),
          TextField(
            controller: pass,
            obscureText: true,
            autofocus: true,
            textDirection: TextDirection.ltr,
            decoration: const InputDecoration(labelText: 'كلمة المرور'),
            onSubmitted: (_) => Navigator.pop(ctx, true),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('تأكيد')),
        ],
      ),
    );
    final password = pass.text;
    pass.dispose();
    if (confirmed != true) return false;
    if (password.isEmpty) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('اكتب كلمة المرور أولاً.')));
      return false;
    }
    try {
      await user.reauthenticateWithCredential(EmailAuthProvider.credential(email: email, password: password));
      return true;
    } on FirebaseAuthException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message ?? 'تعذر تأكيد كلمة المرور.')));
      return false;
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تعذر تأكيد كلمة المرور.')));
      return false;
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _pickImage() async {
    final image = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 82, maxWidth: 900);
    if (image != null && mounted) setState(() => _picked = image);
  }

  Future<void> _save() async {
    // وضع رؤية الإدارة: مفيش حفظ تعديلات على الحساب.
    if (!await AdminViewModeService.instance.guard(context)) return;
    if (!mounted) return;
    final name = _name.text.trim();
    setState(() => _saving = true);
    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user == null) { if (mounted) setState(() => _saving = false); return; }
      // الاسم مقفول بعد توثيق الهوية: التغيير عن طريق خدمة العملاء على واتساب.
      final snap = await FirebaseFirestore.instance.collection('users').doc(user.uid).get();
      final verified = (snap.data()?['verificationStatus'] ?? '').toString() == 'verified';
      if (!verified && name.isEmpty) {
        if (mounted) setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('الاسم مطلوب')));
        return;
      }
      if (!verified) {
        await FirestoreService().updateUserProfile(uid: user.uid, name: name);
      } else if (_isOwner && name.isNotEmpty && name != widget.profile.name.trim()) {
        // المالك بس: الاسم بيتغير بعد تأكيد كلمة المرور، والحفظ على السيرفر.
        final ok = await _confirmOwnerPassword();
        if (!ok) {
          if (mounted) setState(() => _saving = false);
          return;
        }
        await OwnerProfileService.updateName(name);
      } else if (name != widget.profile.name.trim()) {
        if (mounted) {
          setState(() => _saving = false);
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('الاسم مقفول بعد توثيق الهوية. التغيير عن طريق خدمة العملاء.')));
        }
        return;
      }
      if (_picked != null) {
        // الصورة لا تُنشر مباشرة: تُحفظ كطلب مراجعة، وتبقى الصورة الحالية/الافتراضية حتى تقبلها الإدارة
        final pendingUrl = await MediaUpload.uploadFile(kind: 'profile', file: File(_picked!.path), fileName: 'profile.jpg', contentType: 'image/jpeg');
        await FirebaseFirestore.instance.collection('users').doc(user.uid).set({
          'pendingProfilePictureUrl': pendingUrl,
          'profilePicturePending': true,
          'profilePictureRejectReason': FieldValue.delete(),
        }, SetOptions(merge: true));
      }
      await user.updateDisplayName(name);
      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_picked != null ? 'تم حفظ بياناتك. صورتك الجديدة قيد المراجعة وستظهر بعد الموافقة عليها.' : 'تم تحديث الملف الشخصي')));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر حفظ الملف: $e')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentPhoto = widget.profile.photoUrl;
    return Scaffold(
      appBar: AppBar(title: const Text('تعديل الملف الشخصي')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Center(
            child: GestureDetector(
              onTap: _pickImage,
              child: Stack(
                alignment: Alignment.bottomRight,
                children: [
                  _picked != null
                      ? CircleAvatar(radius: 52, backgroundImage: FileImage(File(_picked!.path)))
                      : UserAvatar(photoUrl: currentPhoto, gender: widget.profile.gender, radius: 52),
                  const CircleAvatar(radius: 17, child: Icon(Icons.camera_alt, size: 18)),
                ],
              ),
            ),
          ),
          StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
            stream: FirebaseFirestore.instance.collection('users').doc(FirebaseAuth.instance.currentUser?.uid ?? '_').snapshots(),
            builder: (_, s) => PhotoStatusBanner(user: s.data?.data()),
          ),
          const SizedBox(height: 26),
          if (_canEditName)
            TextField(
              controller: _name,
              decoration: InputDecoration(
                labelText: 'الاسم',
                helperText: _isOwner ? 'تغيير الاسم بيتطلب كلمة المرور.' : null,
              ),
            )
          else
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: AppColors.paperDim,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.line),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('الاسم', style: TextStyle(fontSize: 12, color: AppColors.muted, fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text(widget.profile.name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
              ]),
            ),
          const SizedBox(height: 6),
          Text(
            _isOwner
                ? 'أنت مالك المنصة: تغيير اسمك متاح من هنا بعد تأكيد كلمة المرور.'
                : 'بعد توثيق الهوية، الاسم مقفول ومش بيتغير من التطبيق. التغيير عن طريق خدمة العملاء على واتساب.',
            style: const TextStyle(fontSize: 11.5, color: AppColors.muted, height: 1.6),
          ),
          const SizedBox(height: 6),
          const SupportWhatsAppButton(
            message: 'مرحبًا، عايز أغيّر الاسم في حسابي على فهمت.',
          ),
          const SizedBox(height: 12),
          // البريد الإلكتروني: للعرض فقط. مفيش تعديل ولا حذف ومفيش أي طلب تغيير بريد.
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: AppColors.paperDim,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.line),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                const Icon(Icons.mail_outline, size: 18, color: AppColors.muted),
                const SizedBox(width: 8),
                const Text('البريد الإلكتروني', style: TextStyle(fontSize: 12, color: AppColors.muted, fontWeight: FontWeight.w700)),
                const Spacer(),
                const Icon(Icons.lock_outline, size: 16, color: AppColors.muted),
              ]),
              const SizedBox(height: 6),
              Text(
                _email.isEmpty ? 'لا يوجد بريد مسجّل' : _email,
                textDirection: TextDirection.ltr,
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
              ),
              const SizedBox(height: 4),
              const Text('لا يمكن تعديل البريد الإلكتروني من التطبيق.', style: TextStyle(fontSize: 11.5, color: AppColors.muted)),
            ]),
          ),
          const SizedBox(height: 22),
          ElevatedButton(
            onPressed: _saving ? null : _save,
            child: _saving ? const CircularProgressIndicator(strokeWidth: 2) : const Text('حفظ التغييرات'),
          ),
        ],
      ),
    );
  }
}
