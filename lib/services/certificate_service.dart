import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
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

  String get verifyUrl => 'https://www.fahemt.online/verify-certificate?c=${Uri.encodeQueryComponent(certNo)}';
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

  // ------------------------------ الرسم (يطابق تصميم الموقع بالضبط) ------------------------------

  static const _brand = Color(0xFF1E9BD7);
  static const _brandDark = Color(0xFF0E5E86);
  static const _inkC = Color(0xFF1F2A33);
  static const _mutedC = Color(0xFF5B6770);

  TextStyle _ar(double px, FontWeight w, Color c) => TextStyle(fontFamily: 'CairoCert', fontSize: px, fontWeight: w, color: c, height: 1.15);
  TextStyle _en(double px, FontWeight w, Color c) => TextStyle(fontFamily: 'PlayfairCert', fontSize: px, fontWeight: w, color: c, height: 1.15);

  Future<ui.Image?> _loadAssetImage(String path) async {
    try {
      final data = await rootBundle.load(path);
      final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
      return (await codec.getNextFrame()).image;
    } catch (_) {
      return null;
    }
  }

  /// يرسم الشهادة (A4 أفقي 3508×2480) كصورة PNG — نفس تصميم شهادة الموقع حرفيًا:
  /// نفس المقاسات والألوان والخطوط (Cairo + Playfair Display) والتخطيط.
  Future<Uint8List> renderPng(Certificate c) async {
    const w = 3508.0, h = 2480.0;
    const cx = w / 2;
    final results = await Future.wait([_loadAssetImage('assets/images/logo_cert.png'), _loadImage(c.signatureUrl), _loadImage(c.sealUrl)]);
    final logo = results[0], sig = results[1], seal = results[2];
    final rec = ui.PictureRecorder();
    final canvas = Canvas(rec, const Rect.fromLTWH(0, 0, w, h));

    // الخلفية
    canvas.drawRect(const Rect.fromLTWH(0, 0, w, h), Paint()..color = const Color(0xFFFBF7EE));
    // العلامة المائية
    if (logo != null) {
      final s = 1500 / logo.width;
      canvas.save();
      canvas.drawImageRect(
        logo,
        Rect.fromLTWH(0, 0, logo.width.toDouble(), logo.height.toDouble()),
        Rect.fromLTWH((w - 1500) / 2, (h - logo.height * s) / 2, 1500, logo.height * s),
        Paint()
          ..colorFilter = const ColorFilter.mode(Color.fromRGBO(255, 255, 255, 0.05), BlendMode.modulate) // علامة مائية 5% مثل الموقع
          ..filterQuality = FilterQuality.high,
      );
      canvas.restore();
    }
    // الإطار
    canvas.drawRect(const Rect.fromLTWH(90, 90, w - 180, h - 180), Paint()..color = _brand..style = PaintingStyle.stroke..strokeWidth = 8);
    canvas.drawRect(const Rect.fromLTWH(122, 122, w - 244, h - 244), Paint()..color = _brand.withOpacity(0.6)..style = PaintingStyle.stroke..strokeWidth = 2);
    _corner(canvas, 122, 122, 1, 1);
    _corner(canvas, w - 122, 122, -1, 1);
    _corner(canvas, 122, h - 122, 1, -1);
    _corner(canvas, w - 122, h - 122, -1, -1);

    // نصوص: y هو خط الأساس (مثل canvas.fillText على الويب)، والنص متمركز دائمًا
    void text(String s, double y, TextStyle style, {TextDirection dir = TextDirection.rtl, double maxW = w}) {
      final tp = TextPainter(text: TextSpan(text: s, style: style), textDirection: dir, textAlign: TextAlign.center, maxLines: 3, ellipsis: '…')
        ..layout(minWidth: maxW, maxWidth: maxW);
      tp.paint(canvas, Offset((w - maxW) / 2, y - tp.height * 0.82));
    }

    // الشعار + اسم المنصة
    if (logo != null) {
      const lh = 210.0;
      final lw = (logo.width / logo.height) * lh;
      canvas.drawImageRect(
        logo,
        Rect.fromLTWH(0, 0, logo.width.toDouble(), logo.height.toDouble()),
        Rect.fromLTWH(cx - lw / 2, 175, lw, lh),
        Paint()..filterQuality = FilterQuality.high,
      );
    }
    text('منصة فهمت', 500, _ar(96, FontWeight.w900, _brandDark));
    text('FAHEMT PLATFORM', 562, _en(40, FontWeight.w500, _mutedC), dir: TextDirection.ltr);

    // العنوان
    text('شهادة إتمام', 745, _ar(170, FontWeight.w900, _inkC));
    text('Certificate of Completion', 835, _en(74, FontWeight.w700, _brandDark), dir: TextDirection.ltr);

    text('تشهد منصة فهمت بأن', 960, _ar(62, FontWeight.w600, _mutedC));
    text('This is to certify that', 1018, _en(38, FontWeight.w500, _mutedC), dir: TextDirection.ltr);

    // اسم المتعلم (الأكبر)
    // أسماء لاتينية كلها حروف صغيرة/كبيرة: نكتب أول حرف من كل كلمة كبير
    final learner = RegExp(r'^[A-Za-z\s.\-]+$').hasMatch(c.learnerName) ? c.learnerName.split(RegExp(r'\s+')).map((x) => x.isEmpty ? x : x[0].toUpperCase() + x.substring(1).toLowerCase()).join(' ') : c.learnerName;
    final namePx = _fit(learner, 210, 110, 2700, (px) => _ar(px, FontWeight.w900, _inkC));
    text(learner, 1205, _ar(namePx, FontWeight.w900, _inkC));
    canvas.drawLine(const Offset(cx - 1000, 1290), const Offset(cx + 1000, 1290), Paint()..color = _brand.withOpacity(0.6)..strokeWidth = 4);

    text('قد أتمّ بنجاح كورس', 1385, _ar(62, FontWeight.w600, _mutedC));
    text('has successfully completed the course', 1442, _en(38, FontWeight.w500, _mutedC), dir: TextDirection.ltr);

    // اسم الكورس
    final coursePx = _fit(c.courseTitle, 130, 70, 2800, (px) => _ar(px, FontWeight.w700, _brandDark));
    text(c.courseTitle, 1575, _ar(coursePx, FontWeight.w700, _brandDark));

    // نتيجة الاختبار النهائي (شارة تحت اسم الكورس)
    if (c.examPercent != null) {
      final att = c.examAttempt != null ? ' · المحاولة ${c.examAttempt}' : '';
      final label = 'نتيجة الاختبار النهائي: ${c.examPercent}%$att';
      final style = _ar(40, FontWeight.w700, _brandDark);
      final tp = TextPainter(text: TextSpan(text: label, style: style), textDirection: TextDirection.rtl)..layout();
      final pw2 = math.min(2200.0, tp.width + 110), ph = 64.0, bx = cx - pw2 / 2, by = 1594.0;
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(bx, by, pw2, ph), const Radius.circular(18)),
        Paint()..color = _brand.withOpacity(0.10),
      );
      tp.paint(canvas, Offset(cx - tp.width / 2, by + (ph - tp.height) / 2));
    }

    var y = 1660.0;
    if (c.instructorName.isNotEmpty) {
      text('تقديم: ${c.instructorName}', y + 20, _ar(54, FontWeight.w600, _inkC));
      y += 60;
      text('Presented by the course instructor', y + 24, _en(34, FontWeight.w500, _mutedC), dir: TextDirection.ltr);
      y += 20;
    }
    if (c.description.isNotEmpty) {
      final lines = _wrap(c.description, _ar(42, FontWeight.w400, _mutedC), 2300, 3);
      for (var i = 0; i < lines.length; i++) {
        text(lines[i], y + 80 + i * 62, _ar(42, FontWeight.w400, _mutedC));
      }
    }

    // المدة
    final days = _numStr(c.days), hours = _numStr(c.hours);
    text('مدة الإنجاز: $days ${c.days == 1 ? 'يوم' : 'يومًا'} (إجمالي المحتوى $hours ساعات)', 1925, _ar(48, FontWeight.w600, _inkC));
    text('Completion time: $days day${c.days == 1 ? '' : 's'} (total content $hours hours)', 1977, _en(34, FontWeight.w500, _mutedC), dir: TextDirection.ltr);

    // الأسفل: QR (يسار) | الختم (وسط) | التوقيع (يمين)
    _drawQr(canvas, c.verifyUrl, 330, 2010, 270);
    final scanStyle = _en(26, FontWeight.w500, _mutedC);
    final scanTp = TextPainter(text: TextSpan(text: 'Scan to verify', style: scanStyle), textDirection: TextDirection.ltr)..layout();
    scanTp.paint(canvas, Offset(465 - scanTp.width / 2, 2318 - scanTp.height * 0.8));

    // ختم المنصة
    if (seal != null) {
      const ss = 240.0;
      final r = math.min(ss / seal.width, ss / seal.height);
      final sw2 = seal.width * r, sh2 = seal.height * r;
      canvas.drawImageRect(
        seal,
        Rect.fromLTWH(0, 0, seal.width.toDouble(), seal.height.toDouble()),
        Rect.fromLTWH(cx - sw2 / 2, 2118 - sh2 / 2, sw2, sh2),
        Paint()..filterQuality = FilterQuality.high,
      );
    } else {
      canvas.drawCircle(const Offset(cx, 2118), 105, Paint()..color = _brand.withOpacity(0.85)..style = PaintingStyle.stroke..strokeWidth = 6);
      canvas.drawCircle(const Offset(cx, 2118), 92, Paint()..color = _brand.withOpacity(0.85)..style = PaintingStyle.stroke..strokeWidth = 2);
      text('فهمت', 2118 + 6, _ar(54, FontWeight.w900, _brandDark));
      text('ختم المنصة', 2118 + 50, _ar(24, FontWeight.w600, _brandDark));
    }

    // توقيع المفهم
    const sx = w - 360 - 300;
    if (sig != null) {
      const sh = 130.0;
      final sw = math.min(420.0, (sig.width / sig.height) * sh);
      canvas.drawImageRect(
        sig,
        Rect.fromLTWH(0, 0, sig.width.toDouble(), sig.height.toDouble()),
        Rect.fromLTWH(sx + 150 - sw / 2, 2150 - sh, sw, sh),
        Paint()..filterQuality = FilterQuality.high,
      );
    }
    else if (c.instructorName.trim().isNotEmpty) {
      // لا توجد صورة توقيع: نكتب اسم المفهم بخط توقيع (Dancing Script للإنجليزي، Aref Ruqaa للعربي)
      final name = c.instructorName.trim();
      final isAr = RegExp(r'[\u0600-\u06FF]').hasMatch(name);
      final fam = isAr ? 'ArefRuqaaCert' : 'DancingCert';
      var px = isAr ? 84.0 : 100.0;
      while (px > 40) {
        final tp = TextPainter(text: TextSpan(text: name, style: TextStyle(fontFamily: fam, fontSize: px)), textDirection: isAr ? TextDirection.rtl : TextDirection.ltr)..layout();
        if (tp.width <= 380) break;
        px -= 4;
      }
      _centeredAt(canvas, name, sx + 150, 2150, TextStyle(fontFamily: fam, fontSize: px, color: _brandDark, height: 1.15), dir: isAr ? TextDirection.rtl : TextDirection.ltr);
    }
    canvas.drawLine(const Offset(sx - 20, 2160), const Offset(sx + 320, 2160), Paint()..color = _mutedC..strokeWidth = 2);
    _centeredAt(canvas, 'توقيع المفهم', sx + 150, 2210, _ar(34, FontWeight.w600, _mutedC));
    _centeredAt(canvas, 'Instructor signature', sx + 150, 2250, _en(26, FontWeight.w500, _mutedC), dir: TextDirection.ltr);

    // التذييل
    text('تاريخ الإصدار: ${_date(c.issuedAtMs)}  ·  Issued: ${_date(c.issuedAtMs)}', 2272, _ar(38, FontWeight.w600, _inkC));
    text('Learner ID: ${c.learnerId.isEmpty ? '-' : c.learnerId}   |   Certificate ID: ${c.certNo}', 2314, TextStyle(fontFamily: 'monospace', fontSize: 34, fontWeight: FontWeight.w500, color: _brandDark, height: 1.15), dir: TextDirection.ltr);
    text('هذه شهادة إتمام كورس على منصة فهمت. للتحقق: امسح الرمز أو ادخل fahemt.online/verify-certificate', 2346, _ar(26, FontWeight.w400, _mutedC));

    final pic = rec.endRecording();
    final img = await pic.toImage(w.toInt(), h.toInt());
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    return bytes!.buffer.asUint8List();
  }

  /// زخرفة الزوايا الأربع (نفس دالة corner في نسخة الموقع)
  void _corner(Canvas canvas, double x, double y, double sgnX, double sgnY) {
    canvas.save();
    canvas.translate(x, y);
    canvas.scale(sgnX.toDouble(), sgnY.toDouble());
    for (var i = 0; i < 4; i++) {
      final o = 30 + i * 34.0;
      final p = Paint()
        ..color = _brand.withOpacity(0.55 - i * 0.1)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4;
      final path = Path()
        ..moveTo(o, 20)
        ..lineTo(o, o)
        ..lineTo(20, o);
      canvas.drawPath(path, p);
    }
    canvas.save();
    canvas.translate(40, 40);
    canvas.rotate(math.pi / 4);
    canvas.drawRect(const Rect.fromLTWH(-14, -14, 28, 28), Paint()..color = _brand.withOpacity(0.5));
    canvas.restore();
    canvas.restore();
  }

  void _centeredAt(Canvas canvas, String s, double x, double yBaseline, TextStyle style, {TextDirection dir = TextDirection.rtl}) {
    final tp = TextPainter(text: TextSpan(text: s, style: style), textDirection: dir, textAlign: TextAlign.center)..layout();
    tp.paint(canvas, Offset(x - tp.width / 2, yBaseline - tp.height * 0.82));
  }

  double _fit(String s, double start, double min, double maxW, TextStyle Function(double) font) {
    var px = start;
    while (px > min) {
      final tp = TextPainter(text: TextSpan(text: s, style: font(px)), textDirection: TextDirection.rtl)..layout();
      if (tp.width <= maxW) break;
      px -= 4;
    }
    return px;
  }

  List<String> _wrap(String text, TextStyle style, double maxW, int maxLines) {
    double widthOf(String s) => (TextPainter(text: TextSpan(text: s, style: style), textDirection: TextDirection.rtl)..layout()).width;
    final words = text.split(RegExp(r'\s+')).where((x) => x.isNotEmpty).toList();
    final lines = <String>[];
    var cur = '';
    for (final word in words) {
      final t = cur.isEmpty ? word : '$cur $word';
      if (widthOf(t) > maxW && cur.isNotEmpty) {
        lines.add(cur);
        cur = word;
      } else {
        cur = t;
      }
    }
    if (cur.isNotEmpty) lines.add(cur);
    if (lines.length > maxLines) {
      final kept = lines.sublist(0, maxLines);
      kept[maxLines - 1] = kept[maxLines - 1].replaceFirst(RegExp(r'\s+\S*$'), '') + '…';
      return kept;
    }
    return lines;
  }

  void _drawQr(Canvas canvas, String data, double x, double y, double size) {
    final qr = QrImage(QrCode.fromData(data: data, errorCorrectLevel: QrErrorCorrectLevel.M));
    final cell = size / qr.moduleCount;
    canvas.drawRect(Rect.fromLTWH(x - 8, y - 8, size + 16, size + 16), Paint()..color = Colors.white);
    final dark = Paint()..color = _brandDark;
    for (var r = 0; r < qr.moduleCount; r++) {
      for (var col = 0; col < qr.moduleCount; col++) {
        if (qr.isDark(r, col)) canvas.drawRect(Rect.fromLTWH(x + col * cell, y + r * cell, cell + 0.5, cell + 0.5), dark);
      }
    }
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
