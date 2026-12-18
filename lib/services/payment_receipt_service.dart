import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'api_functions.dart';

/// إيصال دفع مختار (صورة فقط: jpg/png/webp/heic/heif، حتى 8MB) قبل رفعه.
class PickedReceipt {
  final String name;
  final String contentType;
  final Uint8List bytes;
  const PickedReceipt({required this.name, required this.contentType, required this.bytes});
}

/// رد السيرفر بعد ربط الإيصال: {ok, receiptStatus, paymentStatus, message, receiptCount}.
class ReceiptResult {
  final bool uploaded; // اتربط الإيصال فعلًا على الدفعة
  final String receiptStatus; // ok | mismatch | unreadable | error | not_image
  final String paymentStatus; // completed | pending_verification | rejected
  final String message;
  final int receiptCount;
  final String? error; // فشل شبكة/رفع قبل ما السيرفر يرد
  const ReceiptResult({
    required this.uploaded,
    this.receiptStatus = '',
    this.paymentStatus = '',
    this.message = '',
    this.receiptCount = 0,
    this.error,
  });

  static const mismatchFallback = 'هناك خطأ في رقم المحفظة أو إيصال الدفع ... من فضلك راجع بياناتك وقم بإعادة المحاولة';
  static const unreadableText = 'تعذّرت قراءة الإيصال: الصورة غير واضحة أو ناقصة، ارفع صورة أوضح';

  String get _rs => receiptStatus.trim().toLowerCase();
  String get _ps => paymentStatus.trim().toLowerCase();

  bool get ok => _rs == 'ok' || (_rs.isEmpty && uploaded);
  bool get mismatch => _rs == 'mismatch' || _ps == 'rejected';
  bool get unreadable => _rs == 'unreadable';
  bool get notImage => _rs == 'not_image';
  bool get softError => _rs == 'error';

  bool get paymentConfirmed => _ps == 'completed' || _ps == 'paid' || _ps == 'confirmed' || _ps == 'success';
  bool get pendingVerification => _ps == 'pending_verification' || _ps == 'pending';

  /// الطلب اتقفل على السيرفر (mismatch): لازم طلب شراء جديد.
  bool get needsNewOrder => mismatch;

  /// نفس الطلب: المستخدم يرفع إيصال تاني.
  bool get needsNewReceipt => !ok && (unreadable || notImage || softError);

  bool get needsRetry => error != null || needsNewOrder || needsNewReceipt;

  /// الرسالة اللي تتعرض للمستخدم.
  String get display {
    if (error != null) return error!;
    if (mismatch) return message.trim().isNotEmpty ? message.trim() : mismatchFallback;
    if (unreadable) return message.trim().isNotEmpty ? message.trim() : unreadableText;
    if (notImage) return message.trim().isNotEmpty ? message.trim() : PaymentReceiptService.notImageText;
    if (softError) return message.trim().isNotEmpty ? message.trim() : 'تعذر التحقق من الإيصال الآن، ارفع الإيصال تاني';
    if (message.trim().isNotEmpty) return message.trim();
    return paymentConfirmed ? 'تم تأكيد الدفع' : 'تم استلام الإيصال، الدفع قيد المراجعة';
  }
}

/// نتيجة checkPaymentStatus: {ok, status, needsReceipt, receiptIssue, rejectReason, rejectNote}.
class PaymentStatusInfo {
  final String status; // completed | pending_verification | rejected ...
  final bool needsReceipt;
  final String receiptIssue;
  final String rejectReason;
  final String rejectNote;
  const PaymentStatusInfo({
    required this.status,
    this.needsReceipt = false,
    this.receiptIssue = '',
    this.rejectReason = '',
    this.rejectNote = '',
  });

  String get _s => status.trim().toLowerCase();
  bool get completed => _s == 'completed' || _s == 'paid' || _s == 'confirmed';
  bool get pending => _s.contains('pending');
  bool get mismatch => _s == 'rejected' || rejectReason.trim().toLowerCase().contains('mismatch');

  String get display {
    if (mismatch) return rejectNote.trim().isNotEmpty ? rejectNote.trim() : ReceiptResult.mismatchFallback;
    return rejectNote.trim();
  }
}

class PaymentReceiptService {
  PaymentReceiptService._();
  static final PaymentReceiptService instance = PaymentReceiptService._();

  static const maxBytes = 8 * 1024 * 1024;

  static String _mime(String name) {
    final e = name.toLowerCase().split('.').last;
    switch (e) {
      case 'png':
        return 'image/png';
      case 'webp':
        return 'image/webp';
      case 'heic':
        return 'image/heic';
      case 'heif':
        return 'image/heif';
      case 'jpg':
      case 'jpeg':
        return 'image/jpeg';
      default:
        return '';
    }
  }

  static const allowedExt = ['jpg', 'jpeg', 'png', 'webp', 'heic', 'heif'];
  static const notImageText = 'الإيصال لازم يكون صورة (JPG أو PNG أو WEBP) ولا يُقبل PDF';

  /// يفتح منتقي الملفات (صور فقط). يرمي Exception برسالة عربية لو الملف مش صورة أو كبير.
  Future<PickedReceipt?> pick() async {
    final r = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: allowedExt, withData: false);
    if (r == null || r.files.isEmpty) return null;
    final f = r.files.first;
    final path = f.path;
    if (path == null) return null;
    if (_mime(f.name).isEmpty) throw Exception(notImageText);
    final bytes = await File(path).readAsBytes();
    if (bytes.isEmpty) throw Exception('الملف المرفوع ليس صورة صالحة. ارفع صورة JPG أو PNG أو WEBP');
    if (bytes.length > maxBytes) throw Exception('الحد الأقصى لحجم الإيصال 8 ميجا');
    return PickedReceipt(name: f.name, contentType: _mime(f.name), bytes: bytes);
  }

  /// يرفع الإيصال ويربطه بالدفعة: رابط رفع مؤقت → PUT → attachPaymentReceipt، ويرجّع رد السيرفر.
  /// مفيش تأكيد للدفع من العميل: القرار كله من receiptStatus/paymentStatus اللي بيرجعه السيرفر.
  Future<ReceiptResult> upload(String paymentId, PickedReceipt r) async {
    if (!r.contentType.startsWith('image/')) {
      return const ReceiptResult(uploaded: false, error: PaymentReceiptService.notImageText);
    }
    if (r.bytes.isEmpty || r.bytes.length > maxBytes) {
      return const ReceiptResult(uploaded: false, error: 'الحد الأقصى لحجم الإيصال 8 ميجا');
    }
    try {
      final fn = FirebaseFunctions.instanceFor(region: 'us-central1');
      final u = await fn.httpsCallable('createPaymentReceiptUploadUrl').call<Map<String, dynamic>>({
        'paymentId': paymentId,
        'fileName': r.name,
        'contentType': r.contentType,
        'size': r.bytes.length,
      });
      final url = (u.data['url'] ?? '').toString();
      final key = (u.data['key'] ?? '').toString();
      final ct = (u.data['contentType'] ?? r.contentType).toString();
      if (url.isEmpty || key.isEmpty) return const ReceiptResult(uploaded: false, error: 'تعذر تجهيز رفع الإيصال، حاول مرة أخرى');
      final put = await http
          .put(Uri.parse(url), headers: {'Content-Type': ct}, body: r.bytes)
          .timeout(const Duration(minutes: 2));
      if (put.statusCode < 200 || put.statusCode >= 300) {
        return const ReceiptResult(uploaded: false, error: 'تعذر رفع صورة الإيصال، حاول مرة أخرى');
      }
      final res = await fn.httpsCallable('attachPaymentReceipt').call<Map<String, dynamic>>({
        'paymentId': paymentId,
        'key': key,
        'fileName': r.name,
        'contentType': ct,
        'size': r.bytes.length,
      });
      final d = res.data;
      final count = d['receiptCount'];
      return ReceiptResult(
        uploaded: true,
        receiptStatus: (d['receiptStatus'] ?? '').toString(),
        paymentStatus: (d['paymentStatus'] ?? '').toString(),
        message: (d['message'] ?? '').toString(),
        receiptCount: count is num ? count.toInt() : 0,
      );
    } on FirebaseFunctionsException catch (e) {
      return ReceiptResult(uploaded: false, error: (e.message ?? '').isNotEmpty ? e.message! : 'تعذر إرسال الإيصال، حاول مرة أخرى');
    } catch (_) {
      return const ReceiptResult(uploaded: false, error: 'تعذر إرسال الإيصال، تأكد من الاتصال وحاول مرة أخرى');
    }
  }

  /// حالة الدفع من السيرفر (مصدر الحقيقة الوحيد).
  Future<PaymentStatusInfo> checkPaymentStatus(String paymentId) async {
    final fn = FirebaseFunctions.instanceFor(region: 'us-central1');
    final res = await fn.httpsCallable('checkPaymentStatus').call<Map<String, dynamic>>({'paymentId': paymentId});
    final d = res.data;
    return PaymentStatusInfo(
      status: (d['status'] ?? '').toString(),
      needsReceipt: d['needsReceipt'] == true,
      receiptIssue: (d['receiptIssue'] ?? '').toString(),
      rejectReason: (d['rejectReason'] ?? '').toString(),
      rejectNote: (d['rejectNote'] ?? '').toString(),
    );
  }

  /// متابعة الحالة كل [every] لحد ما تتأكد أو تترفض أو ينتهي عدد المحاولات.
  Future<PaymentStatusInfo> awaitPaymentStatus(
    String paymentId, {
    int tries = 12,
    Duration every = const Duration(seconds: 8),
    void Function(int attempt)? onAttempt,
  }) async {
    var last = const PaymentStatusInfo(status: 'pending_verification');
    for (var i = 0; i < tries; i++) {
      await Future<void>.delayed(every);
      onAttempt?.call(i + 1);
      try {
        last = await checkPaymentStatus(paymentId);
      } catch (_) {
        continue;
      }
      if (last.completed || last.mismatch) return last;
    }
    return last;
  }
}

/// حقل إجباري لإرفاق صورة إيصال الدفع.
class ReceiptPickerField extends StatefulWidget {
  final PickedReceipt? value;
  final ValueChanged<PickedReceipt?> onChanged;
  const ReceiptPickerField({super.key, required this.value, required this.onChanged});
  @override
  State<ReceiptPickerField> createState() => _ReceiptPickerFieldState();
}

class _ReceiptPickerFieldState extends State<ReceiptPickerField> {
  Future<void> _pick() async {
    try {
      final r = await PaymentReceiptService.instance.pick();
      if (r != null) widget.onChanged(r);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.value;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: v == null
          ? OutlinedButton.icon(
              onPressed: _pick,
              icon: const Icon(Icons.attach_file),
              label: const Text('إرفاق صورة إيصال الدفع (إجباري)'),
            )
          : Card(
              margin: EdgeInsets.zero,
              child: ListTile(
                dense: true,
                leading: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: Image.memory(
                    v.bytes,
                    width: 40,
                    height: 40,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const Icon(Icons.image_outlined),
                  ),
                ),
                title: Text(v.name, overflow: TextOverflow.ellipsis),
                subtitle: Text('${(v.bytes.length / 1024).round()} ك.ب'),
                trailing: IconButton(icon: const Icon(Icons.close), onPressed: () => widget.onChanged(null)),
              ),
            ),
    );
  }
}
