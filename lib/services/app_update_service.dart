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
  Future<AppUpdateInfo?> check() async {
    // الفحصان بالتوازي وكل واحد له مهلة: لو Firestore علّق أو فشل لا يمنع فحص GitHub.
    final results = await Future.wait<AppUpdateInfo?>([
      _checkFirestore().timeout(const Duration(seconds: 8), onTimeout: () => null),
      _checkGithub().timeout(const Duration(seconds: 15), onTimeout: () => null),
    ]);
    final fs = results[0];
    final gh = results[1];
    if (fs != null && (gh == null || fs.mandatory || fs.versionCode >= gh.versionCode)) return fs;
    return gh ?? fs;
  }

  static const _ghLatest = 'https://api.github.com/repos/minostore/mp42/releases/latest';

  /// مع --split-per-abi يضيف Flutter إزاحة لرقم الإصدار (arm-v7a=+1000، arm64=+2000، x86=+3000...)
  /// فيُرجعه للرقم الأصلي (رقم الـ build) قبل المقارنة. يُطبَّق على رقم الجهاز وأيضًا على أي
  /// رقم منشور قد يُسجَّل بالإزاحة من لوحة التحكم حتى لا تظهر شاشة التحديث بعد تثبيته أبدًا.
  static int normalizeVersionCode(int code) =>
      (code >= 1000 && code ~/ 1000 <= 4) ? code % 1000 : code;

  /// فحص آخر Release على GitHub: الـ workflow ينشر tag بصيغة build-N وبناء رقم الـ build = 100 + N.
  /// يعمل تلقائيًا مع كل push على main بدون أي خطوة يدوية في لوحة التحكم.
  Future<AppUpdateInfo?> _checkGithub() async {
    try {
      final info = await PackageInfo.fromPlatform();
      final current = normalizeVersionCode(int.tryParse(info.buildNumber) ?? 0);
      final res = await http
          .get(Uri.parse(_ghLatest), headers: {'Accept': 'application/vnd.github+json'})
          .timeout(const Duration(seconds: 12));
      if (res.statusCode != 200) return null;
      final j = jsonDecode(res.body) as Map<String, dynamic>;
      final tag = (j['tag_name'] ?? '').toString();
      final m = RegExp(r'^build-(\d+)$').firstMatch(tag);
      if (m == null) return null;
      final n = int.parse(m.group(1)!);
      final code = 100 + n;
      if (code <= current) return null;
      final assets = (j['assets'] as List? ?? const []).whereType<Map>().toList();
      Map? pick;
      for (final abi in [...await _abis(), 'universal']) {
        for (final a in assets) {
          if ((a['name'] ?? '').toString() == 'app-$abi-release.apk') {
            pick = a;
            break;
          }
        }
        if (pick != null) break;
      }
      if (pick == null) return null;
      final url = (pick['browser_download_url'] ?? '').toString();
      if (url.isEmpty) return null;
      return AppUpdateInfo(
        id: 'gh-$tag',
        versionName: '1.1.$n',
        versionCode: code,
        title: 'تحديث جديد',
        description: 'نسخة جديدة من التطبيق جاهزة. اضغط تحديث لتنزيلها وتثبيتها.',
        mandatory: false,
        apkSize: (pick['size'] as num?)?.toInt() ?? 0,
        directUrl: url,
      );
    } catch (e) {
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
