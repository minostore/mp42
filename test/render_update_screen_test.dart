import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fahmani/screens/app_update_screen.dart';
import 'package:fahmani/services/app_update_service.dart';
import 'package:fahmani/services/update_downloader.dart';

/// نسخة وهمية من التنزيل لعرض حالات الشاشة الحقيقية في صورة.
class FakeDownloader implements UpdateDownloaderBase {
  UpdateDownloadState state;
  FakeDownloader(this.state);

  @override
  Future<UpdateDownloadState> status() async => state;

  @override
  Future<UpdateDownloadState> start({
    required String url,
    required int versionCode,
    required String versionName,
    required int total,
  }) async =>
      state;

  @override
  Future<UpdateDownloadState> pause() async => state;

  @override
  Future<UpdateDownloadState> resume() async => state;

  @override
  Future<UpdateDownloadState> cancel() async => state;

  @override
  Future<String> install(String path) async => 'started';
}

Future<void> loadFonts() async {
  final bytes = await File('/tmp/ar.ttf').readAsBytes();
  final loader = FontLoader('Roboto')..addFont(Future.value(ByteData.view(bytes.buffer)));
  await loader.load();
  // خط أيقونات Material حتى تظهر الأيقونات في الصورة (في الجهاز تكون مضمّنة تلقائيًا)
  const icons = '/tmp/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf';
  if (File(icons).existsSync()) {
    final ib = await File(icons).readAsBytes();
    final il = FontLoader('MaterialIcons')..addFont(Future.value(ByteData.view(ib.buffer)));
    await il.load();
  }
}

const _update = AppUpdateInfo(
  id: 'gh-build-68',
  versionName: '1.1.68',
  versionCode: 3068,
  title: 'تحديث جديد',
  description: 'Fahmani 1.1.68 — نسخة التثبيت المباشر',
  mandatory: false,
  apkSize: 230241457,
  directUrl: 'https://github.com/minostore/mp42/releases/download/build-68/app-universal-release.apk',
);

void main() {
  setUpAll(() async {
    await loadFonts();
  });

  testWidgets('update screen — paused with resume button', (tester) async {
    tester.view.physicalSize = const Size(1080, 2160);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    final fake = FakeDownloader(const UpdateDownloadState(
      status: UpdateDownloadStatus.paused,
      bytes: 103219200,
      total: 230241457,
      path: '/data/user/0/com.fahemt/files/update/fahemt-update.apk',
      versionCode: 3068,
    ));

    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      home: AppUpdateScreen(update: _update, downloader: fake),
    ));
    await tester.pump(const Duration(milliseconds: 300));

    await expectLater(
      find.byType(AppUpdateScreen),
      matchesGoldenFile('goldens/update_paused.png'),
    );
  });

  testWidgets('update screen — downloading with pause button', (tester) async {
    tester.view.physicalSize = const Size(1080, 2160);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    final fake = FakeDownloader(const UpdateDownloadState(
      status: UpdateDownloadStatus.downloading,
      bytes: 103219200,
      total: 230241457,
      path: '/data/user/0/com.fahemt/files/update/fahemt-update.apk',
      versionCode: 3068,
    ));

    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      home: AppUpdateScreen(update: _update, downloader: fake),
    ));
    await tester.pump(const Duration(milliseconds: 300));

    await expectLater(
      find.byType(AppUpdateScreen),
      matchesGoldenFile('goldens/update_downloading.png'),
    );
  });

  testWidgets('notification mock (same strings as the service)', (tester) async {
    tester.view.physicalSize = const Size(1080, 900);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        backgroundColor: Color(0xFF12151A),
        body: Padding(
          padding: EdgeInsets.all(12),
          child: _NotificationMock(),
        ),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 200));

    await expectLater(
      find.byType(_NotificationMock),
      matchesGoldenFile('goldens/notification_progress.png'),
    );
  });
}

/// محاكاة لشكل الإشعار الذي يبنيه UpdateDownloadService بنفس نصوصه.
class _NotificationMock extends StatelessWidget {
  const _NotificationMock();

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
            decoration: BoxDecoration(
              color: const Color(0xFF23272E),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      color: const Color(0xFF28B5F6),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Icon(Icons.school_rounded, size: 14, color: Colors.white),
                  ),
                  const SizedBox(width: 8),
                  const Text('فهمت', style: TextStyle(color: Colors.white70, fontSize: 12)),
                  const Spacer(),
                  const Text('الآن', style: TextStyle(color: Colors.white38, fontSize: 11)),
                ]),
                const SizedBox(height: 8),
                const Text('جارٍ تنزيل تحديث فهمت',
                    style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 14)),
                const SizedBox(height: 3),
                const Text('تم تنزيل 98.4 من 219.6 ميجا • 44٪',
                    style: TextStyle(color: Colors.white70, fontSize: 12.5)),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(99),
                  child: const LinearProgressIndicator(
                    value: 0.44,
                    minHeight: 6,
                    backgroundColor: Color(0xFF3A3F47),
                    valueColor: AlwaysStoppedAnimation(Color(0xFF28B5F6)),
                  ),
                ),
                const SizedBox(height: 6),
                Row(children: [
                  TextButton(onPressed: () {}, child: const Text('إيقاف مؤقت', style: TextStyle(color: Color(0xFF28B5F6), fontWeight: FontWeight.w800))),
                  TextButton(onPressed: () {}, child: const Text('إلغاء', style: TextStyle(color: Colors.white54, fontWeight: FontWeight.w800))),
                ]),
              ],
            ),
          ),
          const SizedBox(height: 10),
          const Text('محاكاة لشكل الإشعار من نصوص الكود — مش لقطة من جهاز',
              style: TextStyle(color: Colors.white38, fontSize: 10.5)),
        ],
      ),
    );
  }
}
