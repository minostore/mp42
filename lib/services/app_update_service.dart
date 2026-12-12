import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:flutter/foundation.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'api_functions.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// تحديث متاح للتطبيق (من مجموعة appUpdates في Firestore).
class AppUpdateInfo {
  final String id;
  final String versionName;
  final int versionCode;
  final String title;
  final String description;
  final bool mandatory;
  final int apkSize;
  final String imageUrl;
  /// رابط تنزيل مباشر (من GitHub Releases). لو فاضي يُطلب الرابط من دالة المنصة.
  final String directUrl;

  const AppUpdateInfo({
    required this.id,
    required this.versionName,
    required this.versionCode,
    required this.title,
    required this.description,
    required this.mandatory,
    required this.apkSize,
    this.imageUrl = '',
    this.directUrl = '',
  });
}

class AppUpdateService {
  AppUpdateService._();
  static final AppUpdateService instance = AppUpdateService._();

  /// يرجّع التحديث المتاح (أو null). إذا فاتك تحديث إجباري وسيط يُعامل التحديث كإجباري.
  /// فحص يدوي من زر «تحقق من التحديث»: بيصفّر سبب الفشل ويرجّع نفس نتيجة check().
  Future<AppUpdateInfo?> checkNow() async {
    lastError = null;
    return check();
  }

  /// فحص مجموعة appUpdates بس (من غير GitHub) — يُستخدم بعد جاهزية Firebase
  /// لو الفحص الأول ما لقاش تحديث.
  Future<AppUpdateInfo?> checkAppUpdatesOnly() async {
    try {
      return await _checkFirestore().timeout(const Duration(seconds: 8), onTimeout: () => null);
    } catch (_) {
      return null;
    }
  }

  Future<AppUpdateInfo?> check() async {
    // الفحصان بالتوازي وكل واحد له مهلة: لو Firestore علّق أو فشل لا يمنع فحص GitHub.
    final results = await Future.wait<AppUpdateInfo?>([
      _checkFirestore().timeout(const Duration(seconds: 8), onTimeout: () => null),
      _checkGithub().timeout(const Duration(seconds: 15), onTimeout: () => null),
    ]);
    final fs = results[0];
    final gh = results[1];
    if (fs == null) return gh;
    if (gh == null) return fs;
    // الأعلى رقم إصدار هو اللي يظهر؛ تحديث قديم «إجباري» في Firestore مينفعش يغطي على
    // بناء أحدث منشور على GitHub (ده اللي كان بيخلي الأجهزة تشوف نسخة قديمة).
    if (fs.versionCode > gh.versionCode) return fs;
    if (fs.versionCode == gh.versionCode) return fs.mandatory ? fs : gh;
    return gh;
  }

  /// الترقيم الحالي في الـ CI: versionCode = 3000 + رقم التشغيل (3067 مثلًا).
  /// الأرقام الأقدم كانت بإزاحة split (1000/2000/3000 + رقم البناء) فنحوّلها لرقم البناء.
  static int normalizeVersionCode(int code) {
    if (code >= 3000) return code;
    if (code >= 1000 && code ~/ 1000 <= 4) return code % 1000;
    return code;
  }

  /// كل نسخنا تُنشر Pre-release لحد ما المستخدم يأكد التثبيت، فلو اعتمدنا على
  /// /releases/latest مش هنشوف أي بناء جديد. نقرأ قائمة الـ releases ونختار
  /// أعلى build-N فيه ملف APK، ونحسب versionCode = 3000 + N.
  static const bool kIncludePrereleases = true;

  /// آخر سبب فشل في الفحص (بيتعرض في «تحقق من التحديث» بدل ما الفشل يضيع في اللوج).
  static String? lastError;
  /// الأسماء الجديدة للأصول: fahemt-<abi>-release.apk.
  /// بنجرّب القديمة app-<abi>-release.apk كاحتياطي عشان أي إصدار قديم يفضل يلاقي التحديث.
  static const String kUniversalAsset = 'fahemt-universal-release.apk';
  static const String kLegacyUniversalAsset = 'app-universal-release.apk';

  /// كل إصداراتنا ليها نفس created_at (الـ workflow بيثبتها)، فترتيب الـ API بيحط الأحدث
  /// في آخر الصفحة. بـ per_page=15 كان البناء الجديد يقع برّه الصفحة بعد 15 إصدار
  /// فيختار التطبيق بناءً أقدم. بنقرأ 100 إصدار ونختار الأعلى رقمًا، فمفيش سقف عملي.
  static const _ghReleases =
      'https://api.github.com/repos/minostore/mp42/releases?per_page=100';

  /// فحص نسخ GitHub: أعلى build-N فيه ملف APK. رقم الإصدار = 3000 + N (نفس قاعدة الـ CI).
  Future<AppUpdateInfo?> _checkGithub() async {
    try {
      final info = await PackageInfo.fromPlatform();
      final current = normalizeVersionCode(int.tryParse(info.buildNumber) ?? 0);
      final res = await http
          .get(Uri.parse(_ghReleases), headers: {'Accept': 'application/vnd.github+json'})
          .timeout(const Duration(seconds: 12));
      if (res.statusCode != 200) {
        lastError = 'GitHub رد ${res.statusCode}';
        return null;
      }
      final list = jsonDecode(res.body);
      if (list is! List) return null;

      final abis = await _abis();
      // الأفضلية لملف معمارية الجهاز (app-arm64-v8a-release.apk مثلًا)، ولو مش موجود
      // نرجع لملف universal اللي بيشتغل على كل الأجهزة.
      final wanted = <String>[
        for (final a in abis) 'fahemt-$a-release.apk',
        kUniversalAsset,
        for (final a in abis) 'app-$a-release.apk',
        kLegacyUniversalAsset,
      ];

      Map? bestAsset;
      Map? bestRel;
      var bestN = 0;
      for (final raw in list.whereType<Map>()) {
        if (raw['draft'] == true) continue;
        if (raw['prerelease'] == true && !kIncludePrereleases) continue;
        final tag = (raw['tag_name'] ?? '').toString();
        final m = RegExp(r'^build-(\d+)$').firstMatch(tag);
        if (m == null) continue;
        final n = int.parse(m.group(1)!);
        if (n <= bestN) continue;
        final assets = (raw['assets'] as List? ?? const []).whereType<Map>().toList();
        Map? pick;
        for (final name in wanted) {
          for (final a in assets) {
            if ((a['name'] ?? '').toString() == name) {
              pick = a;
              break;
            }
          }
          if (pick != null) break;
        }
        if (pick == null) continue;
        bestN = n;
        bestAsset = pick;
        bestRel = raw;
      }
      if (bestAsset == null || bestRel == null) return null;

      final code = 3000 + bestN;
      if (code <= current) return null;
      final url = (bestAsset['browser_download_url'] ?? '').toString();
      if (url.isEmpty) return null;
      final name = (bestRel['name'] ?? '').toString().trim();
      return AppUpdateInfo(
        id: 'gh-build-$bestN',
        versionName: '1.1.$bestN',
        versionCode: code,
        title: 'تحديث جديد',
        description: name.isNotEmpty
            ? name
            : 'نسخة جديدة من التطبيق جاهزة. اضغط تحديث لتنزيلها وتثبيتها.',
        mandatory: false,
        apkSize: (bestAsset['size'] as num?)?.toInt() ?? 0,
        directUrl: url,
      );
    } catch (e) {
      lastError = 'تعذر الوصول لـGitHub: $e';
      debugPrint('AppUpdateService._checkGithub failed: $e');
      return null;
    }
  }

  Future<AppUpdateInfo?> _checkFirestore() async {
    try {
      final info = await PackageInfo.fromPlatform();
      final current = normalizeVersionCode(int.tryParse(info.buildNumber) ?? 0);
      // بدون where+orderBy معًا حتى لا نحتاج فهرسًا مركبًا
      final snap = await FirebaseFirestore.instance
          .collection('appUpdates')
          .orderBy('versionCode', descending: true)
          .limit(15)
          .get();
      // رقم الإصدار قد يُخزَّن كنص أو رقم من لوحة التحكم — نقبل الاثنين بدل أن يفشل الفحص بصمت
      int codeOf(Map<String, dynamic> m) =>
          normalizeVersionCode(int.tryParse((m['versionCode'] ?? '0').toString().trim()) ?? 0);
      bool isActive(Map<String, dynamic> m) => m['active'] != false && m['active']?.toString() != 'false';
      final newer = snap.docs.where((d) => isActive(d.data())).where((d) => codeOf(d.data()) > current).toList();
      if (newer.isEmpty) return null;
      final top = newer.first.data();
      // حجم النسخة المناسبة لمعمارية هذا الجهاز (لو الأدمن رفع نسخة لكل معمارية)
      var size = int.tryParse((top['apkSize'] ?? '0').toString()) ?? 0;
      final apks = top['apks'];
      if (apks is Map) {
        for (final abi in [...await _abis(), 'universal']) {
          final a = apks[abi];
          if (a is Map && a['size'] is num) { size = (a['size'] as num).toInt(); break; }
        }
      }
      final anyMandatory = newer.any((d) => d.data()['mandatory'] == true);
      return AppUpdateInfo(
        id: newer.first.id,
        versionName: (top['versionName'] ?? '').toString(),
        versionCode: codeOf(top),
        title: (top['title'] ?? 'تحديث جديد').toString(),
        description: (top['description'] ?? '').toString(),
        mandatory: anyMandatory,
        apkSize: size,
        imageUrl: (top['imageUrl'] ?? '').toString().trim(),
      );
    } catch (e) {
      // فشل الفحص (لا إنترنت…): لا نمنع المستخدم من فتح التطبيق، لكن نسجّل السبب بدل ابتلاعه
      debugPrint('AppUpdateService.check failed: $e');
      return null;
    }
  }

  /// معماريات الجهاز بترتيب الأفضلية (مثل arm64-v8a ثم armeabi-v7a).
  Future<List<String>> _abis() async {
    try {
      final a = await DeviceInfoPlugin().androidInfo;
      return a.supportedAbis.map((e) => e.toString()).toList();
    } catch (_) {
      return const [];
    }
  }

  /// رابط تنزيل مؤقت للـ APK من السيرفر.
  /// ملاحظة: لو تطبيقك يستدعي الدوال عبر مسار Vercel /api/fn/<name> (كباقي الدوال)
  /// استبدل هذا السطر بنفس دالة الاستدعاء المستخدمة في services/api_functions.dart.
  Future<String> downloadUrl(String updateId) async {
    final res = await FirebaseFunctions.instance
        .httpsCallable('getAppUpdateDownloadUrl')
        .call({'id': updateId, 'abis': await _abis()});
    return (res.data as Map)['url'].toString();
  }
}
