import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../services/certificate_service.dart';

/// شهاداتي: قائمة الشهادات المُصدَرة تلقائيًا، مع معاينة وتنزيل/مشاركة PDF.
class CertificatesScreen extends StatefulWidget {
  const CertificatesScreen({super.key});
  @override
  State<CertificatesScreen> createState() => _CertificatesScreenState();
}

class _CertificatesScreenState extends State<CertificatesScreen> {
  late Future<List<Certificate>> _f = CertificateService.instance.myCertificates();

  String _date(int ms) {
    if (ms <= 0) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${d.year}/${d.month.toString().padLeft(2, '0')}/${d.day.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('شهاداتي')),
      body: RefreshIndicator(
        onRefresh: () async {
          setState(() => _f = CertificateService.instance.myCertificates());
          await _f.catchError((_) => <Certificate>[]);
        },
        child: FutureBuilder<List<Certificate>>(
          future: _f,
          builder: (context, s) {
            if (s.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
            if (s.hasError) {
              return ListView(children: const [Padding(padding: EdgeInsets.all(32), child: Center(child: Text('تعذر تحميل الشهادات. اسحب للتحديث.', textAlign: TextAlign.center)))]);
            }
            final list = s.data ?? const [];
            if (list.isEmpty) {
              return ListView(children: const [Padding(padding: EdgeInsets.all(32), child: Center(child: Text('لا توجد شهادات بعد.\nتُصدَر الشهادة تلقائيًا عند إتمام الكورس وكل محتواه.', textAlign: TextAlign.center)))]);
            }
            return ListView.separated(
              padding: const EdgeInsets.all(12),
              itemCount: list.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (context, i) {
                final c = list[i];
                return Card(
                  child: ListTile(
                    leading: const Icon(Icons.workspace_premium, color: Color(0xFFB8860B), size: 34),
                    title: Text(c.courseTitle, style: const TextStyle(fontWeight: FontWeight.w800)),
                    subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      // النسبة ورقم المحاولة من السيرفر زي ما هي (الشهادات القديمة من غير اختبار: مفيش سطر).
                      if (c.examPercent != null)
                        Text(
                          'النتيجة: ${c.examPercent}%${c.examAttempt != null ? ' — المحاولة رقم ${c.examAttempt}' : ''}${c.examPassPercent != null ? ' (نسبة النجاح ${c.examPassPercent}%)' : ''}',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      Text('${c.certNo}\n${_date(c.issuedAtMs)}', textDirection: TextDirection.ltr, textAlign: TextAlign.start),
                    ]),
                    isThreeLine: true,
                    trailing: const Icon(Icons.chevron_left),
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => CertificateViewScreen(cert: c))),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class CertificateViewScreen extends StatefulWidget {
  final Certificate cert;
  const CertificateViewScreen({super.key, required this.cert});
  @override
  State<CertificateViewScreen> createState() => _CertificateViewScreenState();
}

class _CertificateViewScreenState extends State<CertificateViewScreen> {
  Uint8List? _png;
  String? _err;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    CertificateService.instance.renderPng(widget.cert).then((b) {
      if (mounted) setState(() => _png = b);
    }).catchError((e) {
      if (mounted) setState(() => _err = 'تعذر رسم الشهادة');
    });
  }

  Future<void> _share() async {
    setState(() => _busy = true);
    try {
      await CertificateService.instance.sharePdf(widget.cert, png: _png);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تعذر إنشاء ملف PDF')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.cert;
    return Scaffold(
      appBar: AppBar(title: Text(c.courseTitle, overflow: TextOverflow.ellipsis)),
      body: SafeArea(
        child: Column(children: [
          Expanded(
            child: _err != null
                ? Center(child: Text(_err!))
                : _png == null
                    ? const Center(child: CircularProgressIndicator())
                    : InteractiveViewer(minScale: 1, maxScale: 4, child: Center(child: Image.memory(_png!, fit: BoxFit.contain))),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: (_png == null || _busy) ? null : _share,
                icon: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.share),
                label: const Text('تنزيل / مشاركة PDF'),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}
