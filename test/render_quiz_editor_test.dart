import 'dart:io';
import 'dart:typed_data';

import 'package:fahmani/theme/app_theme.dart';
import 'package:fahmani/widgets/quiz_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phone_input/phone_input_package.dart';

Future<void> loadFonts() async {
  const c400 = 'assets/fonts/Cairo-400.ttf';
  const c700 = 'assets/fonts/Cairo-700.ttf';
  for (final family in ['Tajawal', 'ElMessiri', 'Roboto']) {
    final loader = FontLoader(family);
    for (final f in [c400, c700]) {
      if (File(f).existsSync()) {
        final b = await File(f).readAsBytes();
        loader.addFont(Future.value(ByteData.view(b.buffer)));
      }
    }
    await loader.load();
  }
  const icons = '/tmp/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf';
  if (File(icons).existsSync()) {
    final ib = await File(icons).readAsBytes();
    final il = FontLoader('MaterialIcons')..addFont(Future.value(ByteData.view(ib.buffer)));
    await il.load();
  }
}

ThemeData testTheme() {
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(seedColor: AppColors.primary, primary: AppColors.primary, secondary: AppColors.accent, surface: AppColors.white),
  );
  return base.copyWith(
    scaffoldBackgroundColor: AppColors.paper,
    textTheme: base.textTheme.apply(fontFamily: 'Tajawal'),
    appBarTheme: const AppBarTheme(backgroundColor: AppColors.white, foregroundColor: AppColors.ink, elevation: 0, centerTitle: true),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: AppColors.primary,
        foregroundColor: AppColors.white,
        minimumSize: const Size.fromHeight(50),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(fontFamily: 'Tajawal', fontWeight: FontWeight.w700, fontSize: 15),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppColors.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: const BorderSide(color: AppColors.line, width: 1.4)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: const BorderSide(color: AppColors.line, width: 1.4)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(13), borderSide: const BorderSide(color: AppColors.primary, width: 1.6)),
    ),
  );
}

void main() {
  setUpAll(loadFonts);

  testWidgets('محرر الاختبار النهائي', (tester) async {
    await tester.binding.setSurfaceSize(const Size(430, 1500));
    final draft = QuizDraft(placement: 'final', passPercent: 50, attemptsAllowed: 3, lockDays: 7);
    draft.questions.first.text.text = 'ما ناتج ٢ + ٣؟';
    draft.questions.first.options[0].text = '٤';
    draft.questions.first.options[1].text = '٥';
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('ar'),
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        PhoneFieldLocalization.delegate,
      ],
      supportedLocales: const [Locale('ar'), Locale('en')],
      theme: testTheme(),
      debugShowCheckedModeBanner: false,
      home: QuizEditorScreen(draft: draft),
    ));
    await tester.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/quiz_editor.png'));
  });
}
