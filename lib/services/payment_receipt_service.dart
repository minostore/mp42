import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'api_functions.dart';

/// إيصال دفع مختار (صورة أو PDF حتى 8MB) قبل رفعه.
class PickedReceipt {
  final String name;
  final String contentType;
  final Uint8List bytes;
  const PickedReceipt({required this.name, required this.contentType, required this.bytes});
  bool get isPdf => contentType == 'application/pdf';
}

class PaymentReceiptService {
  PaymentReceiptService._();
  static final PaymentReceiptService instance = PaymentReceiptService._();

  static const maxBytes = 8 * 1024 * 1024;

  static String _mime(String name) {
    final e = name.toLowerCase().split('.').last;
    switch (e) {
      case 'pdf':
        return 'application/pdf';
      case 'png':
        return 'image/png';
      case 'webp':
        return 'image/webp';
      case 'heic':
        return 'image/heic';
      default:
        return 'image/jpeg';
    }
  }

  /// يفتح منتقي الملفات (صورة/PDF). يرمي Exception برسالة عربية لو الملف كبير.
  Future<PickedReceipt?> pick() async {
    final r = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: const ['jpg', 'jpeg', 'png', 'webp', 'pdf'], withData: false);
    if (r == null || r.files.isEmpty) return null;
    final f = r.files.first;
    final path = f.path;
    if (path == null) return null;
    final bytes = await File(path).readAsBytes();
    if (bytes.length > maxBytes) throw Exception('حجم الإيصال أكبر من 8 ميجا');
    return PickedReceipt(name: f.name, contentType: _mime(f.name), bytes: bytes);
  }

  /// يرفع الإيصال ويربطه بالدفعة: رابط رفع مؤقت → PUT → attachPaymentReceipt.
  /// يرجع true عند النجاح. (الإيصال اختياري: أي فشل لا يلغي الدفع.)
  Future<bool> upload(String paymentId, PickedReceipt r) async {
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
      if (url.isEmpty || key.isEmpty) return false;
      final put = await http.put(Uri.parse(url), headers: {'Content-Type': ct}, body: r.bytes).timeout(const Duration(minutes: 2));
      if (put.statusCode < 200 || put.statusCode >= 300) return false;
      await fn.httpsCallable('attachPaymentReceipt').call<Map<String, dynamic>>({
        'paymentId': paymentId,
        'key': key,
        'fileName': r.name,
        'contentType': ct,
        'size': r.bytes.length,
      });
      return true;
    } catch (_) {
      return false;
    }
  }
}

/// حقل اختياري لإرفاق إيصال الدفع.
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
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.value;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: v == null
          ? OutlinedButton.icon(onPressed: _pick, icon: const Icon(Icons.attach_file), label: const Text('إرفاق إيصال الدفع (اختياري)'))
          : Card(
              margin: EdgeInsets.zero,
              child: ListTile(
                dense: true,
                leading: v.isPdf ? const Icon(Icons.picture_as_pdf) : ClipRRect(borderRadius: BorderRadius.circular(6), child: Image.memory(v.bytes, width: 40, height: 40, fit: BoxFit.cover)),
                title: Text(v.name, overflow: TextOverflow.ellipsis),
                subtitle: Text('${(v.bytes.length / 1024).round()} ك.ب'),
                trailing: IconButton(icon: const Icon(Icons.close), onPressed: () => widget.onChanged(null)),
              ),
            ),
    );
  }
}
