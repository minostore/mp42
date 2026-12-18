import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../services/viewer_identity.dart';

/// العلامة المائية الخادمية فوق الفيديو والجلسات وعرض الـPDF (بند 11):
/// 4 نصوص مستقلة بلا خلفية — «الاسم • الرقم التعريفي»، «الرقم التعريفي»،
/// «فهمت • محمي ضد التسريب»، والبريد — بخط أبيض بحدّ أسود.
/// عنصر واحد كبير (×1.9–2.5) يحمل الوقت الحي، والباقي صغير (×0.72–1.0) وتتبادل الأدوار.
/// كل عنصر يتحرك لمكان عشوائي كل ~9 ثوانٍ ويتحجّم ببطء (~8 ثوانٍ)، شفافية 0.3–0.62،
/// دوران −8..8 درجة، ولا يعترض اللمس.
class ServerWatermark extends StatefulWidget {
  final String name;
  final String publicId;
  final String email;
  const ServerWatermark({super.key, this.name = '', this.publicId = '', this.email = ''});

  @override
  State<ServerWatermark> createState() => _ServerWatermarkState();
}

class _ServerWatermarkState extends State<ServerWatermark> {
  final _rnd = Random();
  late List<Alignment> _spots;
  late List<double> _scales;
  late List<double> _opacities;
  late List<double> _angles;
  int _large = 0;
  Timer? _moveTimer;
  Timer? _clockTimer;
  String _clock = '';
  ViewerIdentity _id = const ViewerIdentity();

  @override
  void initState() {
    super.initState();
    _reroll();
    ViewerIdentity.load().then((v) {
      if (mounted) setState(() => _id = v);
    });
    _tickClock();
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) => _tickClock());
    _moveTimer = Timer.periodic(const Duration(seconds: 9), (_) {
      if (!mounted) return;
      setState(_reroll);
    });
  }

  void _tickClock() {
    final n = DateTime.now();
    String two(int x) => x.toString().padLeft(2, '0');
    final t = '${two(n.hour)}:${two(n.minute)}:${two(n.second)}';
    if (t != _clock && mounted) setState(() => _clock = t);
  }

  void _reroll() {
    _spots = List.generate(4, (_) => Alignment(_rnd.nextDouble() * 1.7 - .85, _rnd.nextDouble() * 1.7 - .85));
    _large = _rnd.nextInt(4);
    _scales = List.generate(4, (i) => i == _large ? 1.9 + _rnd.nextDouble() * 0.6 : 0.72 + _rnd.nextDouble() * 0.28);
    _opacities = List.generate(4, (_) => 0.3 + _rnd.nextDouble() * 0.32);
    _angles = List.generate(4, (_) => (_rnd.nextDouble() * 16 - 8) * pi / 180);
  }

  @override
  void dispose() {
    _moveTimer?.cancel();
    _clockTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final email = widget.email.isNotEmpty ? widget.email : _id.email;
    final name = widget.name.isNotEmpty ? widget.name : _id.name;
    final pid = widget.publicId.isNotEmpty ? widget.publicId : _id.publicId;
    final texts = <String>[
      [name, pid].where((e) => e.isNotEmpty).join(' • '),
      pid,
      'فهمت • محمي ضد التسريب',
      email,
    ];
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          for (var i = 0; i < 4; i++)
            if (texts[i].isNotEmpty)
              AnimatedAlign(
                alignment: _spots[i],
                duration: const Duration(seconds: 8),
                curve: Curves.easeInOut,
                child: AnimatedOpacity(
                  opacity: _opacities[i],
                  duration: const Duration(seconds: 8),
                  child: AnimatedRotation(
                    turns: _angles[i] / (2 * pi),
                    duration: const Duration(seconds: 8),
                    child: AnimatedScale(
                      scale: _scales[i],
                      duration: const Duration(seconds: 8),
                      child: _OutlinedText(i == _large && _clock.isNotEmpty ? '${texts[i]}\n$_clock' : texts[i]),
                    ),
                  ),
                ),
              ),
        ],
      ),
    );
  }
}

class _OutlinedText extends StatelessWidget {
  final String text;
  const _OutlinedText(this.text);

  @override
  Widget build(BuildContext context) {
    const base = TextStyle(fontSize: 11, fontWeight: FontWeight.w700, height: 1.3);
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Stack(
        children: [
          Text(
            text,
            textAlign: TextAlign.center,
            style: base.copyWith(
              foreground: Paint()
                ..style = PaintingStyle.stroke
                ..strokeWidth = 2.2
                ..color = Colors.black87,
            ),
          ),
          Text(text, textAlign: TextAlign.center, style: base.copyWith(color: Colors.white)),
        ],
      ),
    );
  }
}
