import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:pdfx/pdfx.dart';
import 'package:share_plus/share_plus.dart';

import '../services/api_functions.dart' show FirebaseFunctionsException;
import '../services/course_extras_service.dart';
import '../services/screen_protection_service.dart';
import '../theme/app_theme.dart';
import '../widgets/server_watermark.dart';

/// عارض ملف كورس (PDF) — بند 12: رابط مؤقت من getCourseFileUrl يُفتح فورًا،
/// مع العلامة المائية الخادمية، وزر مشاركة فقط لو canDownload.
class CourseFileScreen extends StatefulWidget {
  final String courseId;
  final String fileId;
  final String title;
  final bool canDownload;
  const CourseFileScreen({super.key, required this.courseId, required this.fileId, required this.title, this.canDownload = false});

  @override
  State<CourseFileScreen> createState() => _CourseFileScreenState();
}

class _CourseFileScreenState extends State<CourseFileScreen> {
  final _protection = ScreenProtectionService();
  PdfDocument? _doc;
  CourseFileMedia? _media;
  String? _error;
  Uint8List? _bytes;

  @override
  void initState() {
    super.initState();
    _protection.enable();
    _load();
  }

  Future<void> _load() async {
    try {
      final m = await CourseExtrasService.instance.getCourseFileUrl(courseId: widget.courseId, fileId: widget.fileId);
      final res = await http.get(Uri.parse(m.url)).timeout(const Duration(seconds: 60));
      if (res.statusCode != 200) throw Exception('download ${res.statusCode}');
      final doc = await PdfDocument.openData(Uint8List.fromList(res.bodyBytes));
      if (!mounted) {
        await doc.close();
        return;
      }
      setState(() {
        _media = m;
        _bytes = res.bodyBytes;
        _doc = doc;
      });
    } on FirebaseFunctionsException catch (e) {
      if (mounted) setState(() => _error = e.message ?? 'تعذر فتح الملف');
    } catch (_) {
      if (mounted) setState(() => _error = 'تعذر فتح الملف. تحقق من اتصال الإنترنت وحاول مرة أخرى.');
    }
  }

  Future<void> _share() async {
    final b = _bytes;
    if (b == null) return;
    try {
      final dir = await getTemporaryDirectory();
      final f = File('${dir.path}/${widget.title.isEmpty ? 'file' : widget.title}.pdf');
      await f.writeAsBytes(b, flush: true);
      await Share.shareXFiles([XFile(f.path, mimeType: 'application/pdf')]);
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تعذرت مشاركة الملف')));
    }
  }

  @override
  void dispose() {
    _doc?.close();
    _protection.disable();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final doc = _doc;
    return Scaffold(
      backgroundColor: AppColors.ink,
      appBar: AppBar(
        title: Text(_media?.title.isNotEmpty == true ? _media!.title : widget.title, overflow: TextOverflow.ellipsis),
        backgroundColor: AppColors.ink,
        foregroundColor: Colors.white,
        actions: [
          if (widget.canDownload && _bytes != null) IconButton(icon: const Icon(Icons.share), tooltip: 'تنزيل / مشاركة', onPressed: _share),
        ],
      ),
      body: _error != null
          ? Center(child: Padding(padding: const EdgeInsets.all(20), child: Text(_error!, style: const TextStyle(color: Colors.white), textAlign: TextAlign.center)))
          : doc == null
              ? const Center(child: CircularProgressIndicator(color: AppColors.gold))
              : Stack(children: [
                  PdfView(
                    controller: PdfController(document: Future.value(doc)),
                    scrollDirection: Axis.vertical,
                  ),
                  Positioned.fill(child: ServerWatermark(name: _media?.wmName ?? '', publicId: _media?.wmPublicId ?? '')),
                ]),
    );
  }
}
