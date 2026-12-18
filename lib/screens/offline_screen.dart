import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/connectivity_service.dart';
import '../services/download_service.dart';
import '../theme/app_theme.dart';

/// وضع الأوفلاين: لا إنترنت إطلاقًا — التطبيق يفتح هنا بدل تسجيل الدخول،
/// ويعرض الكورسات/الفيديوهات المُنزَّلة فقط ويشغّلها من الجهاز مباشرة.
class OfflineScreen extends StatefulWidget {
  const OfflineScreen({super.key});

  @override
  State<OfflineScreen> createState() => _OfflineScreenState();
}

class _OfflineScreenState extends State<OfflineScreen> {
  List<DownloadItem>? _items;
  VoidCallback? _connListener;

  @override
  void initState() {
    super.initState();
    _load();
    // أول ما يرجع الإنترنت نرجع للتطبيق الطبيعي تلقائيًا.
    _connListener = () {
      if (!ConnectivityService.instance.offline.value && mounted) {
        context.go('/');
      }
    };
    ConnectivityService.instance.offline.addListener(_connListener!);
  }

  Future<void> _load() async {
    String uid = '';
    try {
      final prefs = await SharedPreferences.getInstance();
      uid = prefs.getString('last_uid') ?? '';
    } catch (_) {}
    List<DownloadItem> items = const [];
    if (uid.isNotEmpty) {
      try {
        items = await DownloadService.instance.list(uid);
      } catch (_) {}
    }
    if (mounted) setState(() => _items = items);
  }

  @override
  void dispose() {
    if (_connListener != null) {
      ConnectivityService.instance.offline.removeListener(_connListener!);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              color: AppColors.ink,
              child: Row(
                children: [
                  const Icon(Icons.wifi_off_rounded, color: AppColors.gold, size: 18),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text('بدون إنترنت · المحتوى المُنزَّل على جهازك', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700)),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(foregroundColor: AppColors.gold, visualDensity: VisualDensity.compact),
                    onPressed: () async {
                      final ok = await ConnectivityService.instance.recheck();
                      if (!context.mounted) return;
                      if (ok) {
                        context.go('/');
                      } else {
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('لا يوجد اتصال بعد')));
                      }
                    },
                    child: const Text('إعادة المحاولة'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: items == null
                  ? const Center(child: CircularProgressIndicator())
                  : items.isEmpty
                      ? const Center(
                          child: Padding(
                            padding: EdgeInsets.all(32),
                            child: Text(
                              'لا يوجد محتوى مُنزَّل بعد.\nنزّل الدروس من داخل الكورس وأنت متصل لتشاهدها هنا بدون إنترنت.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: AppColors.muted, height: 1.7),
                            ),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.all(14),
                          itemCount: items.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (context, i) {
                            final item = items[i];
                            return Card(
                              child: ListTile(
                                leading: CircleAvatar(
                                  backgroundColor: AppColors.primaryLight,
                                  child: Icon(
                                    item.kind == 'group' ? Icons.groups_outlined : Icons.play_lesson_outlined,
                                    color: AppColors.primaryDark,
                                  ),
                                ),
                                title: Text(item.title, style: const TextStyle(fontWeight: FontWeight.w800)),
                                subtitle: Text(item.sizeLabel.isEmpty ? 'مُنزَّل على الجهاز' : 'مُنزَّل • ${item.sizeLabel}'),
                                trailing: const Icon(Icons.play_circle_fill, color: AppColors.primaryDark, size: 30),
                                onTap: () => context.push('/downloads/play?title=${Uri.encodeQueryComponent(item.title)}&path=${Uri.encodeQueryComponent(item.filePath)}'),
                              ),
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }
}
