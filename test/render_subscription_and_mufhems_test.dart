import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:fahmani/hub/mufhems_screens.dart';
import 'package:fahmani/theme/app_theme.dart';
import 'package:fahmani/widgets/group_subscription_card.dart';

/// لقطات عرض لشاشة المفهمين وكارت اشتراك المجموعة في كل الحالات.
///
/// البيانات هنا بيانات عرض فقط (نفس شكل رد السيرفر). الأسعار والأسماء الحقيقية
/// بتيجي من `getGroupPricing` و`getPublicProfiles` وقت التشغيل.
Future<void> _loadFont() async {
  final f = File('test/fonts/Tajawal-Regular.ttf');
  final bytes = await f.readAsBytes();
  final loader = FontLoader('Tajawal')..addFont(Future.value(ByteData.view(bytes.buffer)));
  await loader.load();
}

ThemeData _theme() => AppTheme.light.copyWith(
      textTheme: AppTheme.light.textTheme.apply(fontFamily: 'Tajawal'),
      primaryTextTheme: AppTheme.light.primaryTextTheme.apply(fontFamily: 'Tajawal'),
    );

Widget _wrap(Widget child) {
  final router = GoRouter(
    routes: [
      GoRoute(path: '/', builder: (_, __) => Scaffold(body: child)),
      GoRoute(path: '/mufhems/:id', builder: (_, __) => const Scaffold(body: Text('detail'))),
    ],
  );
  return MaterialApp.router(
    theme: _theme(),
    routerConfig: router,
    debugShowCheckedModeBanner: false,
  );
}

const _tiers = <Map<String, dynamic>>[
  {'id': 't1', 'price': 199, 'students': 25, 'gb': 10},
  {'id': 't2', 'price': 299, 'students': 50, 'gb': 25},
  {'id': 't3', 'price': 499, 'students': 100, 'gb': 50},
  {'id': 't4', 'price': 699, 'students': 150, 'gb': 100},
  {'id': 't5', 'price': 999, 'students': 150, 'gb': 200},
  {'id': 't6', 'price': 1299, 'students': 200, 'gb': 300},
];

/// نفس شكل رد getPublicProfiles (3 حسابات حقيقية موجودة الآن على السيرفر).
const _profiles = <Map<String, dynamic>>[
  {'id': 'DhtZfDwjubTEMLxoziampAMzGTg2', 'fullName': 'mohamed ragab', 'gender': 'male', 'isVerified': true, 'role': 'mufhem', 'status': 'active', 'publicId': 'vbfrke2k', 'mode': 'mofahhem'},
  {'id': 'a52OBGilGNfVUfy9fHltpN5WlP82', 'fullName': 'حسن احمد', 'gender': 'male', 'role': 'mufhem', 'status': 'active', 'publicId': 'r8f7ilb3', 'mode': 'mofahhem'},
  {'id': '1S4bf1ct0JToNJZlL7oR5cNvZxg2', 'role': 'mufhem', 'status': 'active', 'publicId': 'yd0qgwl6', 'mode': 'mofahhem'},
];

void main() {
  setUpAll(_loadFont);

  testWidgets('mufhems list from getPublicProfiles shape', (tester) async {
    tester.view.physicalSize = const Size(430, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_wrap(const MufhemsScreen(embedded: true, previewProfiles: _profiles)));
    await tester.pumpAndSettle();
    expect(find.text('حسن احمد'), findsOneWidget);
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('/tmp/shot_mufhems.png'));
  });

  final states = <String, Map<String, dynamic>>{
    'trial': {'state': 'active', 'subscription': {'trial': true, 'planId': 'trial'}},
    'none': {'state': 'none'},
    'active': {'state': 'active', 'subscription': {'planId': 't3', 'renewPlanId': 't3', 'periodEnd': 1767139200000}},
    'grace': {'state': 'grace', 'subscription': {'planId': 't3', 'periodEnd': 1767139200000}},
    'readonly': {'state': 'readonly', 'subscription': {'planId': 't3', 'periodEnd': 1767139200000}},
    'suspended': {'state': 'suspended', 'subscription': {'planId': 't3'}},
  };

  for (final entry in states.entries) {
    testWidgets('subscription card ${entry.key}', (tester) async {
      tester.view.physicalSize = const Size(430, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_wrap(SingleChildScrollView(
        child: GroupSubscriptionCard(groupId: 'g1', previewSubscription: entry.value, previewTiers: _tiers),
      )));
      await tester.pumpAndSettle();
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('/tmp/shot_sub_${entry.key}.png'));
    });
  }
}
