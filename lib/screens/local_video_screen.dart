import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

import '../services/screen_protection_service.dart';
import '../theme/app_theme.dart';
import '../widgets/moving_watermark.dart';

/// مشغل الفيديوهات المُنزَّلة (أوفلاين) من شاشة «التحميلات».
class LocalVideoScreen extends StatefulWidget {
  final String title;
  final String filePath;
  const LocalVideoScreen({super.key, required this.title, required this.filePath});

  @override
  State<LocalVideoScreen> createState() => _LocalVideoScreenState();
}

class _LocalVideoScreenState extends State<LocalVideoScreen> {
  final _protection = ScreenProtectionService();
  VideoPlayerController? _c;
  String? _error;
  bool _fullscreen = false;
  bool _showControls = true;
  double _speed = 1.0;
  Timer? _hideTimer;

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _protection.enable();
    _load();
  }

  Future<void> _load() async {
    try {
      final f = File(widget.filePath);
      if (!await f.exists()) throw Exception('الملف غير موجود على الجهاز');
      final c = VideoPlayerController.file(f);
      await c.initialize();
      await c.setPlaybackSpeed(_speed);
      await c.play();
      if (!mounted) {
        await c.dispose();
        return;
      }
      setState(() => _c = c);
    } catch (e) {
      if (mounted) setState(() => _error = 'تعذر تشغيل الملف. ($e)');
    }
  }

  void _pokeControls() {
    _hideTimer?.cancel();
    if (!_showControls) setState(() => _showControls = true);
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && (_c?.value.isPlaying ?? false)) setState(() => _showControls = false);
    });
  }

  void _onVideoTap() {
    if (_showControls) {
      _hideTimer?.cancel();
      setState(() => _showControls = false);
    } else {
      _pokeControls();
    }
  }

  void _togglePlay() {
    final c = _c;
    if (c == null) return;
    c.value.isPlaying ? c.pause() : c.play();
    setState(() {});
    _pokeControls();
  }

  Future<void> _toggleFullscreen() async {
    _fullscreen = !_fullscreen;
    if (_fullscreen) {
      await SystemChrome.setPreferredOrientations([DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    if (mounted) setState(() {});
    _pokeControls();
  }

  void _skip(int seconds) {
    final c = _c;
    if (c == null) return;
    var target = c.value.position + Duration(seconds: seconds);
    if (target < Duration.zero) target = Duration.zero;
    if (target > c.value.duration) target = c.value.duration;
    c.seekTo(target);
    _pokeControls();
  }

  static String _fmt(Duration d) {
    final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
    String two(int n) => n.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _c?.dispose();
    _protection.disable();
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  Widget _icon(IconData icon, VoidCallback onTap, {double size = 26, String? tooltip}) => IconButton(
        tooltip: tooltip,
        onPressed: () {
          onTap();
          _pokeControls();
        },
        iconSize: size,
        color: Colors.white,
        icon: Icon(icon),
      );

  Widget _videoArea(VideoPlayerController c) {
    return Stack(alignment: Alignment.center, children: [
      Container(color: Colors.black),
      GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _onVideoTap,
        child: AspectRatio(aspectRatio: c.value.aspectRatio, child: VideoPlayer(c)),
      ),
      const Positioned.fill(child: MovingWatermark()),
      AnimatedOpacity(
        opacity: _showControls ? 1 : 0,
        duration: const Duration(milliseconds: 200),
        child: IgnorePointer(
          ignoring: !_showControls,
          child: Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.black54, Colors.transparent, Colors.black54]),
            ),
            child: Column(children: [
              Row(children: [
                _icon(Icons.arrow_forward, () async {
                  if (_fullscreen) await _toggleFullscreen();
                  if (mounted) Navigator.of(context).maybePop();
                }, size: 24),
                Expanded(child: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700))),
                TextButton(
                  onPressed: () {
                    showModalBottomSheet<void>(
                      context: context,
                      backgroundColor: AppColors.ink,
                      builder: (ctx) => ListView(shrinkWrap: true, padding: const EdgeInsets.all(18), children: [
                        const Text('سرعة التشغيل', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
                        for (final s in const [0.5, 0.75, 1.0, 1.25, 1.5, 2.0])
                          ListTile(
                            title: Text('${s}x', style: const TextStyle(color: Colors.white)),
                            trailing: _speed == s ? const Icon(Icons.check, color: AppColors.gold) : null,
                            onTap: () async {
                              _speed = s;
                              await _c?.setPlaybackSpeed(s);
                              if (mounted) setState(() {});
                              if (ctx.mounted) Navigator.pop(ctx);
                            },
                          ),
                      ]),
                    );
                    _pokeControls();
                  },
                  child: Text('${_speed}x', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                ),
                const SizedBox(width: 12),
              ]),
              Expanded(
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  _icon(Icons.replay_10, () => _skip(-10), size: 38, tooltip: 'تأخير 10 ثوانٍ'),
                  const SizedBox(width: 18),
                  IconButton(onPressed: _togglePlay, iconSize: 56, color: Colors.white, icon: Icon(c.value.isPlaying ? Icons.pause_circle_filled : Icons.play_circle_filled)),
                  const SizedBox(width: 18),
                  _icon(Icons.forward_10, () => _skip(10), size: 38, tooltip: 'تقديم 10 ثوانٍ'),
                ]),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(textDirection: TextDirection.ltr, children: [
                  Text('${_fmt(c.value.position)} / ${_fmt(c.value.duration)}', style: const TextStyle(color: Colors.white, fontSize: 12)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: VideoProgressIndicator(
                      c,
                      allowScrubbing: true,
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      colors: const VideoProgressColors(playedColor: AppColors.accent, bufferedColor: Colors.white24, backgroundColor: Colors.white12),
                    ),
                  ),
                  _icon(_fullscreen ? Icons.fullscreen_exit : Icons.fullscreen, _toggleFullscreen, size: 26, tooltip: 'الشاشة بالعرض'),
                ]),
              ),
            ]),
          ),
        ),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    final ready = c != null && c.value.isInitialized;
    return Scaffold(
      backgroundColor: AppColors.ink,
      appBar: (_fullscreen || ready) ? null : AppBar(title: Text(widget.title), backgroundColor: AppColors.ink, foregroundColor: Colors.white),
      body: SafeArea(
        child: _error != null
            ? Center(child: Padding(padding: const EdgeInsets.all(20), child: Text(_error!, style: const TextStyle(color: Colors.white), textAlign: TextAlign.center)))
            : !ready
                ? const Center(child: CircularProgressIndicator(color: AppColors.gold))
                : (_fullscreen
                    ? _videoArea(c)
                    : Column(children: [
                        AspectRatio(aspectRatio: 16 / 9, child: _videoArea(c)),
                        const SizedBox(height: 14),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Align(alignment: Alignment.centerRight, child: Text(widget.title, style: const TextStyle(color: AppColors.paper, fontSize: 17, fontWeight: FontWeight.w700))),
                        ),
                      ])),
      ),
    );
  }
}
