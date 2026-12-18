import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:video_player/video_player.dart';

import '../services/player_service.dart';
import '../theme/app_theme.dart';

/// «المشغل المصغّر»: شريط أنيق يطفو أسفل كل الشاشات أثناء استمرار تشغيل درس
/// بعد مغادرة شاشته. التحكم: تقديم/تأخير ١٠ ثوانٍ، إيقاف/تشغيل، إغلاق،
/// والضغط على الشريط يكبّر للشاشة الكاملة.
class MiniPlayerBar extends StatelessWidget {
  const MiniPlayerBar({super.key});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: PlayerService.instance,
      builder: (context, _) {
        final svc = PlayerService.instance;
        final c = svc.controller;
        if (!svc.active || c == null) return const SizedBox.shrink();
        final bottom = MediaQuery.of(context).padding.bottom;
        return Padding(
          padding: EdgeInsets.fromLTRB(10, 0, 10, bottom + 8),
          child: Material(
            elevation: 14,
            borderRadius: BorderRadius.circular(18),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => context.push('/course/${svc.courseId}/lesson/${svc.lessonId}'),
              child: Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.centerRight,
                    end: Alignment.centerLeft,
                    colors: [AppColors.inkSoft, AppColors.ink],
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // خط التقدم أعلى الشريط
                    SizedBox(
                      height: 3,
                      child: ValueListenableBuilder<VideoPlayerValue>(
                        valueListenable: c,
                        builder: (_, v, __) => LinearProgressIndicator(
                          value: v.duration.inMilliseconds > 0
                              ? (v.position.inMilliseconds / v.duration.inMilliseconds).clamp(0.0, 1.0)
                              : 0,
                          backgroundColor: Colors.white12,
                          valueColor: const AlwaysStoppedAnimation<Color>(AppColors.accent),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                      child: Row(
                        children: [
                          // زر التكبير: يفتح شاشة الدرس كاملة
                          Container(
                            width: 42,
                            height: 42,
                            decoration: BoxDecoration(
                              color: AppColors.accent.withOpacity(0.18),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Icon(Icons.open_in_full_rounded, color: AppColors.accent, size: 20),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  svc.title.isEmpty ? 'متابعة الدرس' : svc.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w800),
                                ),
                                const SizedBox(height: 2),
                                ValueListenableBuilder<VideoPlayerValue>(
                                  valueListenable: c,
                                  builder: (_, v, __) => Text(
                                    '${_fmt(v.position)} / ${_fmt(v.duration)}',
                                    style: const TextStyle(color: Colors.white60, fontSize: 11),
                                    textDirection: TextDirection.ltr,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          _btn(Icons.replay_10, () => svc.seekBy(-10), 'تأخير 10 ثوانٍ'),
                          _btn(
                            c.value.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                            svc.togglePlay,
                            c.value.isPlaying ? 'إيقاف مؤقت' : 'تشغيل',
                            big: true,
                          ),
                          _btn(Icons.forward_10, () => svc.seekBy(10), 'تقديم 10 ثوانٍ'),
                          _btn(Icons.close_rounded, svc.close, 'إغلاق'),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _btn(IconData icon, VoidCallback onTap, String tooltip, {bool big = false}) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onTap,
      iconSize: big ? 30 : 22,
      color: Colors.white,
      visualDensity: VisualDensity.compact,
      icon: Icon(icon),
    );
  }

  static String _fmt(Duration d) {
    String two(int n) => n.toString().padLeft(2, '0');
    final h = d.inHours;
    final m = d.inMinutes.remainder(60);
    final s = d.inSeconds.remainder(60);
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
  }
}
