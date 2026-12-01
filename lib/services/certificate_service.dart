import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:qr/qr.dart';
import 'package:share_plus/share_plus.dart';

import 'api_functions.dart';

/// شهادة إتمام كورس (من certificates/{uid}_{courseId} عبر getMyCertificates).
class Certificate {
  final String certNo;
  final String courseId;
  final String learnerName;
  final String learnerId; // = publicId الحقيقي للمتعلم
  final String courseTitle;
  final String instructorName;
  final String description;
  final num days;
  final num hours;
  final int issuedAtMs;
  final int startedAtMs;
  final int completedAtMs;
  final String signatureUrl;
  final String sealUrl;
  /// نتيجة الاختبار النهائي (الشهادات القديمة قبل الاختبارات: null).
  final int? examPercent;
  final int? examAttempt;
  final int? examPassPercent;

  const Certificate({
    required this.certNo,
    required this.courseId,
    required this.learnerName,
    required this.learnerId,
    required this.courseTitle,
    required this.instructorName,
    required this.description,
    required this.days,
    required this.hours,
    required this.issuedAtMs,
    required this.startedAtMs,
    required this.completedAtMs,
    required this.signatureUrl,
    required this.sealUrl,
    this.examPercent,
    this.examAttempt,
    this.examPassPercent,
  });

  static num _n(dynamic v) => v is num ? v : (num.tryParse('$v') ?? 0);
  static String _s(dynamic v) => (v ?? '').toString();

  factory Certificate.fromMap(Map m) => Certificate(
        certNo: _s(m['certNo']),
        courseId: _s(m['courseId']),
        learnerName: _s(m['learnerName']),
        learnerId: _s(m['learnerId']),
        courseTitle: _s(m['courseTitle']),
        instructorName: _s(m['instructorName']),
        description: _s(m['description']),
        days: _n(m['days']),
        hours: _n(m['hours']),
        issuedAtMs: _n(m['issuedAtMs']).toInt(),
        startedAtMs: _n(m['startedAtMs']).toInt(),
        completedAtMs: _n(m['completedAtMs']).toInt(),
        signatureUrl: _s(m['signatureUrl']),
        sealUrl: _s(m['sealUrl']),
        examPercent: m['examPercent'] is num ? (m['examPercent'] as num).toInt() : null,
        examAttempt: m['examAttempt'] is num ? (m['examAttempt'] as num).toInt() : null,
        examPassPercent: m['examPassPercent'] is num ? (m['examPassPercent'] as num).toInt() : null,
      );

  String get verifyUrl => 'https://www.fahemt.online/verify-certificate?certNo=${Uri.encodeQueryComponent(certNo)}';
}

class CertificateService {
  CertificateService._();
  static final CertificateService instance = CertificateService._();

  static const _site = 'https://www.fahemt.online';

  /// يسجّل إتمام درس. يرجع بيانات الرد كاملة:
  /// {certificateId?} عند إصدار الشهادة تلقائيًا، أو {finalExamRequired:true, finalQuizId, finalExamPassPercent}
  /// عند اكتمال الدروس وبقاء الاختبار النهائي. أي فشل شبكة يُتجاهل بهدوء (null)،
  /// لكن رفض السيرفر (failed-precondition مثل اختبار نصفي غير مُجتاز) يُرمى ليُعرَض للمستخدم.
  Future<Map<String, dynamic>?> reportLessonProgress({required String courseId, required String lessonId}) async {
    try {
      final res = await FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('reportLessonProgress')
          .call<Map<String, dynamic>>({'courseId': courseId, 'lessonId': lessonId, 'completed': true});
      return res.data;
    } on FirebaseFunctionsException {
      rethrow;
    } catch (_) {
      return null;
    }
  }

  Future<List<Certificate>> myCertificates() async {
    final res = await FirebaseFunctions.instanceFor(region: 'us-central1').httpsCallable('getMyCertificates').call<Map<String, dynamic>>({});
    final items = res.data['items'];
    if (items is! List) return const [];
    return items.whereType<Map>().map(Certificate.fromMap).where((c) => c.certNo.isNotEmpty).toList();
  }

  /// طلب الشهادة يدويًا (يفشل failed-precondition لو الكورس أقل من 100%).
  Future<Certificate?> claim(String courseId) async {
    final res = await FirebaseFunctions.instanceFor(region: 'us-central1').httpsCallable('claimCertificate').call<Map<String, dynamic>>({'courseId': courseId});
    final c = res.data['certificate'];
    return c is Map ? Certificate.fromMap(c) : null;
  }

  // ------------------------------ الرسم ------------------------------

  Future<ui.Image?> _loadImage(String url) async {
    if (url.isEmpty) return null;
    try {
      final u = url.startsWith('/') ? '$_site$url' : url;
      final r = await http.get(Uri.parse(u)).timeout(const Duration(seconds: 15));
      if (r.statusCode != 200 || r.bodyBytes.isEmpty) return null;
      final codec = await ui.instantiateImageCodec(r.bodyBytes);
      return (await codec.getNextFrame()).image;
    } catch (_) {
      return null;
    }
  }

  static String _date(int ms) {
    if (ms <= 0) return '-';
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${d.year}/${d.month.toString().padLeft(2, '0')}/${d.day.toString().padLeft(2, '0')}';
  }

  static String _numStr(num n) => n % 1 == 0 ? n.toInt().toString() : n.toStringAsFixed(1);

  /// يرسم الشهادة (A4 أفقي) كصورة PNG: الرسم بمحرك Flutter يضمن اتصال الحروف العربية واتجاهها.
  Future<Uint8List> renderPng(Certificate c) async {
    const w = 2480.0, h = 1754.0;
    final sig = await _loadImage(c.signatureUrl);
    final seal = await _loadImage(c.sealUrl);
    final rec = ui.PictureRecorder();
    final canvas = Canvas(rec, const Rect.fromLTWH(0, 0, w, h));

    const gold = Color(0xFFB8860B);
    const ink = Color(0xFF1B2A41);

    canvas.drawRect(const Rect.fromLTWH(0, 0, w, h), Paint()..color = const Color(0xFFFFFDF7));
    canvas.drawRect(const Rect.fromLTWH(50, 50, w - 100, h - 100), Paint()..color = gold..style = PaintingStyle.stroke..strokeWidth = 14);
    canvas.drawRect(const Rect.fromLTWH(85, 85, w - 170, h - 170), Paint()..color = gold..style = PaintingStyle.stroke..strokeWidth = 4);

    double text(String s, double y, double size, {Color color = ink, FontWeight weight = FontWeight.w600, double left = 160, double width = w - 320, TextDirection dir = TextDirection.rtl}) {
      final tp = TextPainter(
        text: TextSpan(text: s, style: TextStyle(color: color, fontSize: size, fontWeight: weight, height: 1.25)),
        textDirection: dir,
        textAlign: TextAlign.center,
        maxLines: 3,
        ellipsis: '…',
      )..layout(maxWidth: width);
      tp.paint(canvas, Offset(left + (width - tp.width) / 2, y));
      return tp.height;
    }

    text('شهادة إتمام', 150, 120, color: gold, weight: FontWeight.w900);
    text('منصة فهمت التعليمية', 300, 56, color: const Color(0xFF6B7280));
    text('تشهد المنصة بأن', 400, 60);
    text(c.learnerName, 480, 130, weight: FontWeight.w900);
    text('قد أتمّ بنجاح جميع دروس ومحتوى كورس', 650, 60);
    final th = text(c.courseTitle, 740, 100, color: gold, weight: FontWeight.w900);
    var y = 740 + th + 40;
    final dur = 'مدة الكورس ${_numStr(c.days)} أيام / ${_numStr(c.hours)} ساعة';
    text(dur, y, 56);
    y += 90;
    text('تاريخ الإصدار: ${_date(c.issuedAtMs)}', y, 56);
    if (c.examPercent != null) {
      y += 90;
      final att = c.examAttempt != null ? ' · المحاولة ${c.examAttempt}' : '';
      text('نتيجة الاختبار النهائي: ${c.examPercent}%$att', y, 56);
    }
    if (c.instructorName.isNotEmpty) {
      y += 90;
      text('المُفهم: ${c.instructorName}', y, 56);
    }

    // التوقيع (يمين) والختم (يسار)
    if (sig != null) {
      final r = math.min(420 / sig.width, 220 / sig.height);
      final dw = sig.width * r, dh = sig.height * r;
      canvas.drawImageRect(sig, Rect.fromLTWH(0, 0, sig.width.toDouble(), sig.height.toDouble()), Rect.fromLTWH(w - 200 - dw, 1280, dw, dh), Paint()..filterQuality = FilterQuality.high);
    }
    canvas.drawLine(const Offset(w - 640, 1520), const Offset(w - 200, 1520), Paint()..color = ink..strokeWidth = 3);
    text('المُفهم', 1530, 44, left: w - 640, width: 440, color: const Color(0xFF6B7280));
    if (seal != null) {
      final r = math.min(300 / seal.width, 300 / seal.height);
      final dw = seal.width * r, dh = seal.height * r;
      canvas.drawImageRect(seal, Rect.fromLTWH(0, 0, seal.width.toDouble(), seal.height.toDouble()), Rect.fromLTWH(200, 1200, dw, dh), Paint()..filterQuality = FilterQuality.high);
    }

    // QR للتحقق (وسط أسفل)
    final qr = QrImage(QrCode.fromData(data: c.verifyUrl, errorCorrectLevel: QrErrorCorrectLevel.M));
    const qrSize = 260.0;
    final cell = qrSize / qr.moduleCount;
    const qx = (w - qrSize) / 2, qy = 1190.0;
    canvas.drawRect(const Rect.fromLTWH(qx - 14, qy - 14, qrSize + 28, qrSize + 28), Paint()..color = Colors.white);
    final dark = Paint()..color = Colors.black;
    for (var r = 0; r < qr.moduleCount; r++) {
      for (var col = 0; col < qr.moduleCount; col++) {
        if (qr.isDark(r, col)) canvas.drawRect(Rect.fromLTWH(qx + col * cell, qy + r * cell, cell + 0.5, cell + 0.5), dark);
      }
    }
    text('امسح للتحقق من الشهادة', qy + qrSize + 24, 36, color: const Color(0xFF6B7280), left: qx - 200, width: qrSize + 400);

    // التذييل
    text('Learner ID: ${c.learnerId}   |   Certification ID: ${c.certNo}', 1610, 46, dir: TextDirection.ltr, weight: FontWeight.w700);

    final pic = rec.endRecording();
    final img = await pic.toImage(w.toInt(), h.toInt());
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    return bytes!.buffer.asUint8List();
  }

  /// يبني ملف PDF (A4 أفقي) ويحفظه في ملفات التطبيق المؤقتة ويرجع مساره.
  Future<File> buildPdf(Certificate c, {Uint8List? png}) async {
    final bytes = png ?? await renderPng(c);
    final doc = pw.Document(title: 'Certificate ${c.certNo}', author: 'Fahemt');
    final image = pw.MemoryImage(bytes);
    doc.addPage(pw.Page(
      pageFormat: PdfPageFormat.a4.landscape,
      margin: pw.EdgeInsets.zero,
      build: (_) => pw.Image(image, fit: pw.BoxFit.fill),
    ));
    final dir = await getTemporaryDirectory();
    final f = File('${dir.path}/Certificate-${c.certNo}.pdf');
    await f.writeAsBytes(await doc.save(), flush: true);
    return f;
  }

  /// مشاركة/حفظ الشهادة كـ PDF عبر قائمة المشاركة (واتساب، Drive، الملفات…).
  Future<void> sharePdf(Certificate c, {Uint8List? png}) async {
    final f = await buildPdf(c, png: png);
    await Share.shareXFiles([XFile(f.path, mimeType: 'application/pdf', name: 'Certificate-${c.certNo}.pdf')], subject: 'شهادة ${c.courseTitle}', text: 'شهادتي من فهمت: ${c.verifyUrl}');
  }
}
