import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:file_picker/file_picker.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../data/categories_tree.dart';
import '../services/admin_view_mode.dart';
import '../services/media_upload.dart';
import '../theme/app_theme.dart';
import '../widgets/category_picker.dart';

/// إضافة عمل جديد إلى «أعمال المفهمين» (فيديو + صورة مصغّرة + قسم)، أو تعديل عمل موجود.
/// أي تعديل بيرجّع العمل لحالة «قيد المراجعة» ويشيل سبب الرفض القديم.
class AddWorkScreen extends StatefulWidget {
  /// لما يبقى فيه [editId] الشاشة تبقى تعديل مش إضافة.
  final String? editId;
  const AddWorkScreen({super.key, this.editId});
  @override
  State<AddWorkScreen> createState() => _AddWorkScreenState();
}

class _AddWorkScreenState extends State<AddWorkScreen> {
  final _title = TextEditingController();
  final _desc = TextEditingController();
  CategoryChoice _choice = const CategoryChoice();
  File? _video, _thumb;
  String _videoName = '', _thumbName = '';
  String _existingVideoUrl = '', _existingThumbUrl = '';
  String _existingVideoKey = '', _existingThumbKey = '';
  bool _busy = false;
  bool _loading = false;
  double _progress = 0;

  bool get _isEdit => (widget.editId ?? '').isNotEmpty;

  void _toast(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  @override
  void initState() {
    super.initState();
    if (_isEdit) _loadExisting();
  }

  @override
  void dispose() {
    _title.dispose();
    _desc.dispose();
    super.dispose();
  }

  /// تحميل بيانات العمل الموجود لتعبئة الحقول قبل التعديل.
  Future<void> _loadExisting() async {
    setState(() => _loading = true);
    try {
      final snap = await FirebaseFirestore.instance.collection('portfolio').doc(widget.editId).get();
      final d = snap.data();
      if (d == null) {
        if (mounted) _toast('العمل غير موجود');
        return;
      }
      if (!mounted) return;
      setState(() {
        _title.text = (d['title'] ?? '').toString();
        _desc.text = (d['description'] ?? '').toString();
        _choice = CategoryChoice.fromMap(d);
        _existingVideoUrl = (d['mediaUrl'] ?? '').toString();
        _existingThumbUrl = (d['thumbnailUrl'] ?? '').toString();
        _existingVideoKey = (d['mediaKey'] ?? '').toString();
        _existingThumbKey = (d['thumbKey'] ?? '').toString();
      });
    } catch (e) {
      if (mounted) _toast('تعذر تحميل بيانات العمل: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _pick(bool video) async {
    final r = await FilePicker.platform.pickFiles(type: video ? FileType.video : FileType.image);
    final f = r?.files.single;
    if (f?.path == null) return;
    setState(() {
      if (video) {
        _video = File(f!.path!);
        _videoName = f.name;
      } else {
        _thumb = File(f!.path!);
        _thumbName = f.name;
      }
    });
  }

  Future<void> _submit() async {
    // وضع رؤية الإدارة: مفيش نشر أعمال.
    if (!await AdminViewModeService.instance.guard(context)) return;
    if (!mounted) return;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;
    if (_title.text.trim().length < 3) return _toast('اكتب عنوان العمل');
    if (_choice.isEmpty || (isOtherNode(_choice.main, _choice.sub, _choice.opt) && _choice.custom.isEmpty)) return _toast('اختر قسم العمل');
    // في التعديل الوسائط القديمة تعتبر موجودة؛ الإضافة لازم فيديو وصورة.
    if (_video == null && _existingVideoUrl.isEmpty) return _toast('اختر فيديو الشرح');
    if (_thumb == null && _existingThumbUrl.isEmpty) return _toast('اختر الصورة المصغّرة');
    setState(() {
      _busy = true;
      _progress = 0;
    });
    try {
      String videoUrl = _existingVideoUrl;
      String thumbUrl = _existingThumbUrl;
      String videoKey = _existingVideoKey;
      String thumbKey = _existingThumbKey;
      // بنخزّن key كل ملف مع رابطه عشان نقدر نحذفه من R2 لما العمل يتشال أو الوسائط تتغير.
      if (_video != null) {
        final videoType = _videoName.toLowerCase().endsWith('.mov') ? 'video/quicktime' : 'video/mp4';
        final up = await MediaUpload.uploadFileWithKey(
          kind: 'portfolio', file: _video!, fileName: _videoName, contentType: videoType,
          onProgress: (p) { if (mounted) setState(() => _progress = p); },
        );
        videoUrl = up.publicUrl;
        videoKey = up.key;
      }
      if (_thumb != null) {
        final thumbType = _thumbName.toLowerCase().endsWith('.png') ? 'image/png' : 'image/jpeg';
        final up = await MediaUpload.uploadFileWithKey(kind: 'portfolio', file: _thumb!, fileName: _thumbName, contentType: thumbType);
        thumbUrl = up.publicUrl;
        thumbKey = up.key;
      }
      final now = DateTime.now().toIso8601String();
      if (_isEdit) {
        // أي تعديل (حتى للمنشور) بيرجّعه للمراجعة، وبيمسح قرار المراجعة القديم.
        await FirebaseFirestore.instance.collection('portfolio').doc(widget.editId).update({
          'title': _title.text.trim(),
          'description': _desc.text.trim(),
          ..._choice.toFields(),
          'mediaUrl': videoUrl,
          'thumbnailUrl': thumbUrl,
          'mediaKey': videoKey,
          'thumbKey': thumbKey,
          'mediaType': 'video',
          'status': 'pending_approval',
          'updatedAt': now,
          'resubmittedAt': now,
          'rejectionReason': FieldValue.delete(),
          'reviewedBy': FieldValue.delete(),
          'reviewedByName': FieldValue.delete(),
          'reviewedAt': FieldValue.delete(),
        });
        // سجل المراجعات: مصفوفة reviewLog على مستند العمل (arrayUnion)، مش subcollection.
        // لو الإضافة فشلت لأي سبب بنكمّل — إعادة الإرسال نفسها لازم تنجح.
        try {
          await FirebaseFirestore.instance.collection('portfolio').doc(widget.editId).update({
            'reviewLog': FieldValue.arrayUnion([
              {
                'reviewerId': user.uid,
                'reviewerName': user.displayName ?? '',
                'decision': 'resubmitted',
                'reviewedAt': now,
              }
            ]),
          });
        } catch (_) {}
      } else {
        await FirebaseFirestore.instance.collection('portfolio').add({
          'mufhemId': user.uid,
          'mufhemName': user.displayName ?? '',
          'title': _title.text.trim(),
          'description': _desc.text.trim(),
          ..._choice.toFields(),
          'mediaUrl': videoUrl,
          'thumbnailUrl': thumbUrl,
          'mediaKey': videoKey,
          'thumbKey': thumbKey,
          'mediaType': 'video',
          'status': 'pending_approval',
          'createdAt': now,
        });
      }
      if (!mounted) return;
      _toast(_isEdit ? 'تم حفظ التعديل وإرسال العمل للمراجعة من جديد' : 'تم الإرسال للمراجعة، وسيُنشر بعد اعتماده');
      context.pop();
    } catch (e) {
      if (mounted) _toast('فشل رفع العمل: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('إضافة عمل جديد')),
      body: _busy
          ? Center(child: Padding(padding: const EdgeInsets.all(28), child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Text('جارٍ رفع العمل...', style: TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 14),
              LinearProgressIndicator(value: _progress == 0 ? null : _progress, minHeight: 8),
              const SizedBox(height: 8),
              Text('${(_progress * 100).round()}%'),
            ])))
          : _loading
              ? const Center(child: CircularProgressIndicator())
              : ListView(padding: const EdgeInsets.all(16), children: [
                  if (_isEdit)
                    Container(
                      margin: const EdgeInsets.only(bottom: 14),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(color: AppColors.accentLight, borderRadius: BorderRadius.circular(12)),
                      child: const Text('بعد الحفظ هيرجع العمل لحالة «قيد المراجعة» لحد ما يتم اعتماده من جديد.', style: TextStyle(fontSize: 12.5, height: 1.5, fontWeight: FontWeight.w700)),
                    ),
                  TextField(controller: _title, decoration: const InputDecoration(labelText: 'عنوان العمل')),
                  const SizedBox(height: 12),
                  TextField(controller: _desc, maxLines: 3, decoration: const InputDecoration(labelText: 'وصف العمل (اختياري)')),
                  const SizedBox(height: 12),
                  CategoryPicker(value: _choice, onChanged: (c) => setState(() => _choice = c)),
                  OutlinedButton.icon(
                    onPressed: () => _pick(true),
                    icon: const Icon(Icons.video_file_outlined),
                    label: Text(_video == null ? (_existingVideoUrl.isEmpty ? 'اختيار الفيديو' : 'الفيديو الحالي محفوظ — اضغط لتغييره') : _videoName, overflow: TextOverflow.ellipsis),
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: () => _pick(false),
                    icon: const Icon(Icons.image_outlined),
                    label: Text(_thumb == null ? (_existingThumbUrl.isEmpty ? 'اختيار الصورة المصغّرة' : 'الصورة الحالية محفوظة — اضغط لتغييرها') : _thumbName, overflow: TextOverflow.ellipsis),
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                  ),
                  const SizedBox(height: 20),
                  ElevatedButton(onPressed: _submit, child: Text(_isEdit ? 'حفظ وإعادة الإرسال للمراجعة' : 'إرسال للمراجعة')),
                ]),
    );
  }
}
