import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../services/download_service.dart';
import '../theme/app_theme.dart';

/// شاشة «التحميلات»: الفيديوهات المحفوظة على الجهاز للتشغيل أوفلاين (بند 7).
class DownloadsScreen extends StatefulWidget {
  const DownloadsScreen({super.key});

  @override
  State<DownloadsScreen> createState() => _DownloadsScreenState();
}

class _DownloadsScreenState extends State<DownloadsScreen> {
  late Future<List<DownloadItem>> _f = _load();

  String get _uid => FirebaseAuth.instance.currentUser?.uid ?? '';

  Future<List<DownloadItem>> _load() => DownloadService.instance.list(_uid);

  Future<void> _refresh() async {
    setState(() => _f = _load());
    await _f.catchError((_) => <DownloadItem>[]);
  }

  Future<void> _delete(DownloadItem item) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف التنزيل'),
        content: Text('حذف «${item.title}» من الجهاز؟ ستبقى متاحة للمشاهدة أونلاين.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حذف')),
        ],
      ),
    );
    if (ok != true) return;
    await DownloadService.instance.delete(_uid, item.key);
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('التحميلات')),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: FutureBuilder<List<DownloadItem>>(
          future: _f,
          builder: (context, s) {
            if (s.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
            final items = s.data ?? const <DownloadItem>[];
            if (items.isEmpty) {
              return ListView(children: const [
                Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(
                    child: Text(
                      'لا توجد تنزيلات بعد.\nنزّل أي فيديو من شاشة الدرس أو فيديوهات المجموعة بزر التنزيل لمشاهدته بدون إنترنت.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppColors.muted),
                    ),
                  ),
                ),
              ]);
            }
            return ListView.separated(
              padding: const EdgeInsets.all(12),
              itemCount: items.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (context, i) {
                final it = items[i];
                return Card(
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: AppColors.primaryLight,
                      child: Icon(it.kind == 'course' ? Icons.play_lesson : Icons.groups, color: AppColors.primaryDark),
                    ),
                    title: Text(it.title, style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text('${it.kind == 'course' ? 'كورس' : 'مجموعة'}${it.sizeLabel.isEmpty ? '' : ' • ${it.sizeLabel}'}'),
                    trailing: IconButton(icon: const Icon(Icons.delete_outline, color: Colors.redAccent), onPressed: () => _delete(it)),
                    onTap: () => context.push('/downloads/play?title=${Uri.encodeComponent(it.title)}&path=${Uri.encodeComponent(it.filePath)}'),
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
