import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:pdfx/pdfx.dart';
import 'package:share_plus/share_plus.dart';
import '../services/admin_view_mode.dart';
import '../services/api_functions.dart' show FirebaseFunctionsException;
import '../services/course_annotations_service.dart';
import '../services/course_extras_service.dart';
import '../services/groups_service.dart';
import '../services/screen_protection_service.dart';
import '../theme/app_theme.dart';
import '../services/error_center.dart';
import '../widgets/moving_watermark.dart';
import '../widgets/server_watermark.dart';

enum _Tool { browse, pen, highlight, eraser, text }

class _Stroke {
  final int color;
  final double width; // نسبة من عرض الصفحة
  final bool highlight;
  final List<Offset> points; // مُطبَّعة 0..1
  _Stroke(this.color, this.width, this.highlight, this.points);

  Map<String, dynamic> toMap() => {
        'c': color,
        'w': width,
        'h': highlight,
        'p': [for (final o in points) ...[double.parse(o.dx.toStringAsFixed(4)), double.parse(o.dy.toStringAsFixed(4))]],
      };

  static _Stroke fromMap(Map m) {
    final raw = (m['p'] as List?) ?? const [];
    final pts = <Offset>[];
    for (var i = 0; i + 1 < raw.length; i += 2) {
      pts.add(Offset((raw[i] as num).toDouble(), (raw[i + 1] as num).toDouble()));
    }
    return _Stroke((m['c'] as num?)?.toInt() ?? 0xFFE53935, (m['w'] as num?)?.toDouble() ?? 0.004, m['h'] == true, pts);
  }
}

class _Note {
  final Offset pos;
  String text;
  _Note(this.pos, this.text);
}

/// قارئ PDF داخل التطبيق مع: رسم/كتابة، تحديد (هايلايت)، تعليقات نصية، ممحاة، وحفظ تلقائي للمذاكرة لاحقًا.
/// الملاحظات تُحفظ لكل مستخدم في users/{uid}/pdfNotes ولا يراها غيره، وتعود تلقائيًا عند فتح الملف مرة أخرى.
///
/// نفس القارئ بيخدم ملفات المجموعات وملفات الكورسات: لو [courseId] مليان بيبقى ملف كورس
/// (رابط مؤقت من getCourseFileUrl + العلامة المائية الخادمية)، وإلا ملف مجموعة.
class GroupPdfScreen extends StatefulWidget {
  final String groupId;
  final String courseId;
  final String fileId;
  final String title;
  final bool canDownload;
  const GroupPdfScreen({
    super.key,
    this.groupId = '',
    this.courseId = '',
    required this.fileId,
    required this.title,
    this.canDownload = false,
  });

  bool get isCourse => courseId.isNotEmpty;

  @override
  State<GroupPdfScreen> createState() => _GroupPdfScreenState();
}

class _GroupPdfScreenState extends State<GroupPdfScreen> {
  final _protection = ScreenProtectionService();
  PdfDocument? _doc;
  GroupMedia? _media;
  CourseFileMedia? _courseMedia;
  Uint8List? _bytes; // للمشاركة فقط لو canDownload
  String? _error;

  /// تعليقات ملف الكورس: محفوظة على السيرفر لكل مستخدم (مشتركة مع الويب)،
  /// ونحتفظ بكل الصفحات هنا عشان الحفظ مايضيّعش صفحة لسه ماتفتحتش.
  final Map<int, List<_Stroke>> _courseLoaded = {};
  Timer? _courseSaveTimer;
  bool _courseDirty = false;
  _Tool _tool = _Tool.browse;
  Color _color = const Color(0xFFE53935);
  final List<Color> _colors = const [Color(0xFFE53935), Color(0xFF1E88E5), Color(0xFF43A047), Color(0xFFFFEB3B), Color(0xFF212121)];
  final Map<int, _PageState> _states = {};
  int _saving = 0;

  // التكبير/التصغير: أزرار + قرصة بإصبعين (في وضع التصفح)
  double _zoom = 1.0;
  double _pinchBaseZoom = 1.0;
  double _pinchBaseDist = 0;
  final Map<int, Offset> _pointers = {};
  void _setZoom(double z) => setState(() => _zoom = z.clamp(1.0, 4.0));
  void _pointerChanged() {
    if (_pointers.length == 2) {
      final p = _pointers.values.toList();
      final dist = (p[0] - p[1]).distance;
      if (_pinchBaseDist == 0) { _pinchBaseDist = dist; _pinchBaseZoom = _zoom; }
      else if (_tool == _Tool.browse) { _setZoom(_pinchBaseZoom * dist / _pinchBaseDist); }
    } else {
      _pinchBaseDist = 0;
    }
  }

  String get _uid => FirebaseAuth.instance.currentUser?.uid ?? '';

  @override
  void initState() {
    super.initState();
    _protection.enable();
    _load();
  }

  Future<void> _load() async {
    try {
      String url;
      if (widget.isCourse) {
        final m = await CourseExtrasService.instance.getCourseFileUrl(courseId: widget.courseId, fileId: widget.fileId);
        _courseMedia = m;
        url = m.url;
      } else {
        final m = await GroupsService().getMedia(groupId: widget.groupId, kind: 'files', id: widget.fileId);
        _media = m;
        url = m.url;
      }
      final res = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 60));
      if (res.statusCode != 200) throw Exception('download ${res.statusCode}');
      final doc = await PdfDocument.openData(Uint8List.fromList(res.bodyBytes));
      if (!mounted) {
        await doc.close();
        return;
      }
      setState(() {
        _bytes = widget.canDownload ? res.bodyBytes : null;
        _doc = doc;
      });
      if (widget.isCourse) await _loadCourseAnnotations();
    } on FirebaseFunctionsException catch (e) {
      if (mounted) setState(() => _error = e.message ?? 'تعذر فتح الملف');
    } catch (e) {
      if (mounted) {
        setState(() => _error = widget.isCourse
            ? 'تعذر فتح الملف. تحقق من اتصال الإنترنت وحاول مرة أخرى.'
            : 'تعذر فتح الملف. تأكد أنك عضو في المجموعة وحاول مرة أخرى.');
      }
    }
  }

  /// نطاق حفظ الملاحظات: ملفات الكورس منفصلة عن ملفات المجموعات، وكلها لكل مستخدم لوحده.
  String get _scope => widget.isCourse ? 'course_${widget.courseId}' : widget.groupId;

  String get _wmText => widget.isCourse ? '' : (_media?.watermarkText ?? '');
  String get _wmName => widget.isCourse ? (_courseMedia?.wmName ?? '') : (_media?.name ?? '');
  String get _wmPublicId => widget.isCourse ? (_courseMedia?.wmPublicId ?? '') : (_media?.publicId ?? '');

  CourseAnnotationStroke _toWire(int page, _Stroke s) => CourseAnnotationStroke(
        page: page,
        tool: s.highlight ? 'highlighter' : 'pen',
        color: '#${(s.color & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}',
        width: s.highlight ? 16 : 2.5,
        points: s.points,
      );

  _Stroke _fromWire(CourseAnnotationStroke s) {
    // عرض الويب بالبكسل على صفحة ~700px، والتطبيق بيستخدم نسبة من عرض الصفحة.
    final ratio = (s.width / 700).clamp(0.0015, 0.06);
    return _Stroke(_parseHex(s.color), ratio, s.tool == 'highlighter', List.of(s.points));
  }

  static int _parseHex(String hex) {
    final v = hex.replaceAll('#', '').trim();
    if (v.length == 6) {
      final n = int.tryParse(v, radix: 16);
      if (n != null) return 0xFF000000 | n;
    }
    return 0xFFE53935;
  }

  Future<void> _loadCourseAnnotations() async {
    try {
      final r = await CourseAnnotationsService.instance.load(courseId: widget.courseId, fileId: widget.fileId);
      final byPage = <int, List<_Stroke>>{};
      for (final st in r.strokes) {
        byPage.putIfAbsent(st.page, () => []).add(_fromWire(st));
      }
      _courseLoaded
        ..clear()
        ..addAll(byPage);
      if (!mounted) return;
      setState(() {
        for (final e in byPage.entries) {
          final state = _states[e.key];
          if (state != null) {
            state.strokes
              ..clear()
              ..addAll(e.value);
            state.version.value++;
          }
        }
      });
    } catch (e, st) {
      ErrorCenter.instance.report(e, where: 'تحميل تعليقات ملف الكورس', stack: st);
    }
  }

  void _onCourseStrokesChanged() {
    _courseDirty = true;
    _courseSaveTimer?.cancel();
    _courseSaveTimer = Timer(const Duration(milliseconds: 1400), _saveCourseStrokes);
  }

  Future<void> _saveCourseStrokes() async {
    if (!widget.isCourse || !_courseDirty) return;
    _courseDirty = false;
    _courseSaveTimer?.cancel();
    if (mounted) setState(() => _saving++);
    try {
      final byPage = <int, List<_Stroke>>{..._courseLoaded};
      for (final e in _states.entries) {
        byPage[e.key] = e.value.strokes;
      }
      final out = <CourseAnnotationStroke>[];
      byPage.forEach((page, list) {
        for (final st in list) {
          out.add(_toWire(page, st));
        }
      });
      await CourseAnnotationsService.instance.save(courseId: widget.courseId, fileId: widget.fileId, strokes: out);
    } catch (e, st) {
      _courseDirty = true;
      ErrorCenter.instance.report(e, where: 'حفظ تعليقات ملف الكورس', stack: st);
    } finally {
      if (mounted) setState(() => _saving--);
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
    for (final s in _states.values) { s.flushNow(); }
    _courseSaveTimer?.cancel();
    if (widget.isCourse && _courseDirty) {
      // حفظ أخير بدون انتظار (الشاشة بتتقفل).
      _courseDirty = true;
      _saveCourseStrokes();
    }
    _doc?.close();
    _protection.disable();
    super.dispose();
  }

  _PageState _stateFor(int page) => _states.putIfAbsent(page, () {
        final state = _PageState(
          uid: _uid,
          scope: _scope,
          fileId: widget.fileId,
          page: page,
          courseMode: widget.isCourse,
          onCourseChanged: _onCourseStrokesChanged,
          onSaving: (d) {
            if (mounted) setState(() => _saving += d);
          },
        );
        final pre = _courseLoaded[page];
        if (pre != null) state.strokes.addAll(pre);
        return state;
      });

  Future<void> _saveAll() async {
    for (final s in _states.values) { await s.flushNow(); }
    if (widget.isCourse) {
      _courseDirty = true;
      await _saveCourseStrokes();
    }
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم حفظ ملاحظاتك للمذاكرة')));
  }

  @override
  Widget build(BuildContext context) {
    final doc = _doc;
    final drawing = _tool == _Tool.pen || _tool == _Tool.highlight || _tool == _Tool.eraser;
    return Scaffold(
      backgroundColor: Colors.grey.shade300,
      appBar: AppBar(
        title: Text(widget.title, overflow: TextOverflow.ellipsis),
        actions: [
          if (_saving > 0) const Padding(padding: EdgeInsets.all(14), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))),
          if (widget.canDownload && _bytes != null)
            IconButton(tooltip: 'تنزيل / مشاركة', icon: const Icon(Icons.share), onPressed: _share),
          IconButton(tooltip: 'تصغير', icon: const Icon(Icons.zoom_out), onPressed: doc == null || _zoom <= 1.0 ? null : () => _setZoom(_zoom - 0.25)),
          GestureDetector(onTap: doc == null ? null : () => _setZoom(1.0), child: Center(child: Text('${(_zoom * 100).round()}%', style: const TextStyle(fontWeight: FontWeight.w800)))),
          IconButton(tooltip: 'تكبير', icon: const Icon(Icons.zoom_in), onPressed: doc == null || _zoom >= 4.0 ? null : () => _setZoom(_zoom + 0.25)),
          IconButton(tooltip: 'حفظ', icon: const Icon(Icons.save_outlined), onPressed: doc == null ? null : _saveAll),
        ],
      ),
      body: _error != null
          ? Center(child: Padding(padding: const EdgeInsets.all(20), child: Text(_error!, textAlign: TextAlign.center)))
          : doc == null
              ? const Center(child: CircularProgressIndicator())
              : LayoutBuilder(
                  builder: (context, bc) => Listener(
                    // Listener لا يشارك في ساحة الإيماءات فلا يتعارض مع التمرير والرسم
                    onPointerDown: (e) { _pointers[e.pointer] = e.position; _pointerChanged(); },
                    onPointerMove: (e) { _pointers[e.pointer] = e.position; _pointerChanged(); },
                    onPointerUp: (e) { _pointers.remove(e.pointer); _pointerChanged(); },
                    onPointerCancel: (e) { _pointers.remove(e.pointer); _pointerChanged(); },
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      physics: drawing ? const NeverScrollableScrollPhysics() : const ClampingScrollPhysics(),
                      child: SizedBox(
                        width: bc.maxWidth * _zoom,
                        height: bc.maxHeight,
                        child: ListView.builder(
                          physics: drawing ? const NeverScrollableScrollPhysics() : const ClampingScrollPhysics(),
                          padding: const EdgeInsets.all(8),
                          cacheExtent: 1500,
                          itemCount: doc.pagesCount,
                          itemBuilder: (context, i) => Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: _PdfPageView(
                              key: ValueKey('p${i + 1}'),
                              doc: doc,
                              pageNumber: i + 1,
                              state: _stateFor(i + 1),
                              tool: _tool,
                              color: _color,
                              watermark: _wmText,
                              wmName: _wmName,
                              wmPublicId: _wmPublicId,
                              zoom: _zoom,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
      bottomNavigationBar: doc == null
          ? null
          : SafeArea(
              child: Container(
                color: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _toolBtn(_Tool.browse, Icons.pan_tool_alt_outlined, 'تصفح'),
                      _toolBtn(_Tool.pen, Icons.edit, 'قلم'),
                      _toolBtn(_Tool.highlight, Icons.border_color, 'تحديد'),
                      _toolBtn(_Tool.text, Icons.text_fields, 'تعليق'),
                      _toolBtn(_Tool.eraser, Icons.cleaning_services_outlined, 'ممحاة'),
                      const SizedBox(width: 8),
                      for (final c in _colors)
                        GestureDetector(
                          onTap: () => setState(() => _color = c),
                          child: Container(
                            margin: const EdgeInsets.symmetric(horizontal: 4),
                            width: 28, height: 28,
                            decoration: BoxDecoration(color: c, shape: BoxShape.circle, border: Border.all(color: _color == c ? AppColors.ink : Colors.grey.shade400, width: _color == c ? 3 : 1)),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }

  Widget _toolBtn(_Tool t, IconData icon, String label) {
    final on = _tool == t;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: ChoiceChip(
        avatar: Icon(icon, size: 18, color: on ? Colors.white : AppColors.ink),
        label: Text(label, style: TextStyle(color: on ? Colors.white : AppColors.ink)),
        selected: on,
        selectedColor: AppColors.primaryDark,
        showCheckmark: false,
        onSelected: (_) => setState(() => _tool = t),
      ),
    );
  }
}

/// حالة تعليقات صفحة واحدة + حفظ مؤجل في Firestore.
class _PageState {
  final String uid, scope, fileId;
  final int page;
  final void Function(int delta) onSaving;
  final List<_Stroke> strokes = [];
  final List<_Note> notes = [];
  final ValueNotifier<int> version = ValueNotifier(0);
  Timer? _timer;
  bool _loaded = false;
  bool _dirty = false;

  /// ملف كورس: السطور بتتحفظ على السيرفر (CourseAnnotationsService) من الشاشة،
  /// وهنا بنحفظ الملاحظات النصية بس في Firestore.
  final bool courseMode;
  final VoidCallback? onCourseChanged;

  _PageState({
    required this.uid,
    required this.scope,
    required this.fileId,
    required this.page,
    required this.onSaving,
    this.courseMode = false,
    this.onCourseChanged,
  });

  DocumentReference<Map<String, dynamic>> get _ref =>
      FirebaseFirestore.instance.collection('users').doc(uid).collection('pdfNotes').doc('${scope}_${fileId}_$page');

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final snap = await _ref.get();
      final d = snap.data();
      if (d != null) {
        if (!courseMode) {
          strokes..clear()..addAll(((d['strokes'] as List?) ?? const []).map((e) => _Stroke.fromMap(e as Map)));
        }
        notes..clear()..addAll(((d['notes'] as List?) ?? const []).map((e) {
          final m = e as Map;
          return _Note(Offset((m['x'] as num).toDouble(), (m['y'] as num).toDouble()), (m['t'] ?? '').toString());
        }));
        version.value++;
      }
    } catch (_) {}
  }

  void changed() {
    version.value++;
    _dirty = true;
    if (courseMode) {
      // السطور بتروح للسيرفر عن طريق الشاشة (حفظ مشترك مع الويب).
      onCourseChanged?.call();
      return;
    }
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 900), flushNow);
  }

  Future<void> flushNow() async {
    _timer?.cancel();
    if (!_dirty) return;
    _dirty = false;
    onSaving(1);
    try {
      AdminViewModeService.instance.assertExecution(detail: 'group notes/save');
      if ((courseMode || strokes.isEmpty) && notes.isEmpty) {
        await _ref.delete();
      } else {
        await _ref.set({
          'scope': scope, 'fileId': fileId, 'page': page,
          if (!courseMode) 'strokes': strokes.map((s) => s.toMap()).toList(),
          'notes': notes.map((n) => {'x': n.pos.dx, 'y': n.pos.dy, 't': n.text}).toList(),
          'updatedAt': FieldValue.serverTimestamp(),
        });
      }
    } catch (e, st) {
      _dirty = true;
      // غالبًا قواعد Firestore (pdfNotes) غير منشورة: يظهر السبب والحل فورًا بدل فقدان الملاحظات بصمت
      ErrorCenter.instance.report(e, where: 'حفظ ملاحظات الـ PDF', stack: st);
    } finally {
      onSaving(-1);
    }
  }
}

class _PdfPageView extends StatefulWidget {
  final PdfDocument doc;
  final int pageNumber;
  final _PageState state;
  final _Tool tool;
  final Color color;
  final String watermark;
  final String wmName;
  final String wmPublicId;
  final double zoom;
  const _PdfPageView({super.key, required this.doc, required this.pageNumber, required this.state, required this.tool, required this.color, required this.watermark, this.wmName = '', this.wmPublicId = '', this.zoom = 1.0});

  @override
  State<_PdfPageView> createState() => _PdfPageViewState();
}

class _PdfPageViewState extends State<_PdfPageView> {
  Uint8List? _bytes;
  double _ratio = 0.707;
  List<Offset>? _current;
  int _scale = 2; // دقة العرض: تزيد عند التكبير ليبقى النص واضحًا

  static int _scaleFor(double z) => z <= 1.0 ? 2 : (z <= 2.0 ? 3 : 4);

  @override
  void didUpdateWidget(covariant _PdfPageView old) {
    super.didUpdateWidget(old);
    final s = _scaleFor(widget.zoom);
    if (s != _scale) { _scale = s; _render(); }
  }

  @override
  void initState() {
    super.initState();
    widget.state.load();
    _render();
  }

  Future<void> _render() async {
    try {
      final page = await widget.doc.getPage(widget.pageNumber);
      final img = await page.render(width: page.width * _scale, height: page.height * _scale, format: PdfPageImageFormat.jpeg, backgroundColor: '#FFFFFF', quality: 85);
      final ratio = page.height / page.width;
      await page.close();
      if (mounted && img != null) setState(() { _bytes = img.bytes; _ratio = ratio; });
    } catch (_) {}
  }

  Offset _norm(Offset local, Size size) => Offset((local.dx / size.width).clamp(0.0, 1.0), (local.dy / size.height).clamp(0.0, 1.0));

  void _eraseAt(Offset p) {
    final s = widget.state;
    final before = s.strokes.length;
    s.strokes.removeWhere((st) => st.points.any((q) => (q - p).distance < 0.025));
    if (s.strokes.length != before) s.changed();
  }

  Future<void> _editNote(_Note? existing, Offset pos) async {
    final ctrl = TextEditingController(text: existing?.text ?? '');
    final result = await showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(existing == null ? 'تعليق جديد' : 'تعديل التعليق'),
        content: TextField(controller: ctrl, maxLines: 4, autofocus: true, decoration: const InputDecoration(hintText: 'اكتب ملاحظتك...')),
        actions: [
          if (existing != null) TextButton(onPressed: () => Navigator.pop(context, '\u0000delete'), child: const Text('حذف', style: TextStyle(color: Colors.red))),
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(context, ctrl.text), child: const Text('حفظ')),
        ],
      ),
    );
    if (result == null) return;
    final s = widget.state;
    if (result == '\u0000delete') {
      s.notes.remove(existing);
    } else if (result.trim().isNotEmpty) {
      if (existing != null) { existing.text = result.trim(); } else { s.notes.add(_Note(pos, result.trim())); }
    }
    s.changed();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final size = Size(c.maxWidth, c.maxWidth * _ratio);
      final tool = widget.tool;
      final drawing = tool == _Tool.pen || tool == _Tool.highlight;
      return Container(
        width: size.width, height: size.height,
        decoration: const BoxDecoration(color: Colors.white, boxShadow: [BoxShadow(blurRadius: 4, color: Colors.black26)]),
        child: _bytes == null
            ? const Center(child: CircularProgressIndicator())
            : Stack(
                children: [
                  Positioned.fill(child: Image.memory(_bytes!, fit: BoxFit.fill, gaplessPlayback: true)),
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onPanStart: (tool == _Tool.pen || tool == _Tool.highlight || tool == _Tool.eraser)
                          ? (d) {
                              final p = _norm(d.localPosition, size);
                              if (tool == _Tool.eraser) { _eraseAt(p); } else { setState(() => _current = [p]); }
                            }
                          : null,
                      onPanUpdate: (tool == _Tool.pen || tool == _Tool.highlight || tool == _Tool.eraser)
                          ? (d) {
                              final p = _norm(d.localPosition, size);
                              if (tool == _Tool.eraser) { _eraseAt(p); return; }
                              final cur = _current;
                              if (cur != null && (cur.last - p).distance > 0.002) setState(() => cur.add(p));
                            }
                          : null,
                      onPanEnd: drawing
                          ? (_) {
                              final cur = _current;
                              if (cur != null && cur.length > 1) {
                                widget.state.strokes.add(_Stroke(widget.color.value, tool == _Tool.highlight ? 0.028 : 0.004, tool == _Tool.highlight, List.of(cur)));
                                widget.state.changed();
                              }
                              setState(() => _current = null);
                            }
                          : null,
                      onTapUp: tool == _Tool.text ? (d) => _editNote(null, _norm(d.localPosition, size)) : null,
                      child: ValueListenableBuilder<int>(
                        valueListenable: widget.state.version,
                        builder: (_, __, ___) => CustomPaint(
                          size: size,
                          painter: _InkPainter(widget.state.strokes, _current, widget.color, tool == _Tool.highlight),
                        ),
                      ),
                    ),
                  ),
                  ValueListenableBuilder<int>(
                    valueListenable: widget.state.version,
                    builder: (_, __, ___) => Stack(
                      children: [
                        for (final n in widget.state.notes)
                          Positioned(
                            left: (n.pos.dx * size.width).clamp(0.0, size.width - 28),
                            top: (n.pos.dy * size.height).clamp(0.0, size.height - 28),
                            child: GestureDetector(
                              onTap: () => _editNote(n, n.pos),
                              child: Tooltip(
                                message: n.text,
                                child: Container(
                                  constraints: BoxConstraints(maxWidth: size.width * 0.5),
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(color: const Color(0xFFFFF59D), borderRadius: BorderRadius.circular(8), boxShadow: const [BoxShadow(blurRadius: 3, color: Colors.black26)]),
                                  child: Text(n.text, style: const TextStyle(fontSize: 12, color: Colors.black87)),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  // علامة مائية ثابتة على كل صفحة: الاسم + الرقم التعريفي + الهاتف + البريد، وأيقونة فهمت أعلى الصفحة
                  // العلامة المائية الخادمية (بند 11) فوق صفحات الـPDF
                  Positioned.fill(child: ServerWatermark(name: widget.wmName, publicId: widget.wmPublicId)),
                  const Positioned(top: 8, right: 10, child: FahmtLogoBadge(size: 28)),
                ],
              ),
      );
    });
  }
}

class _InkPainter extends CustomPainter {
  final List<_Stroke> strokes;
  final List<Offset>? current;
  final Color color;
  final bool highlight;
  _InkPainter(this.strokes, this.current, this.color, this.highlight);

  void _draw(Canvas canvas, Size size, List<Offset> pts, Color c, double w, bool hl) {
    if (pts.isEmpty) return;
    final paint = Paint()
      ..color = hl ? c.withOpacity(0.35) : c
      ..strokeWidth = w * size.width
      ..strokeCap = hl ? StrokeCap.butt : StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    final path = Path()..moveTo(pts.first.dx * size.width, pts.first.dy * size.height);
    for (final p in pts.skip(1)) { path.lineTo(p.dx * size.width, p.dy * size.height); }
    canvas.drawPath(path, paint);
  }

  @override
  void paint(Canvas canvas, Size size) {
    for (final s in strokes) { _draw(canvas, size, s.points, Color(s.color), s.width, s.highlight); }
    final cur = current;
    if (cur != null) _draw(canvas, size, cur, color, highlight ? 0.028 : 0.004, highlight);
  }

  @override
  bool shouldRepaint(covariant _InkPainter old) => true;
}
