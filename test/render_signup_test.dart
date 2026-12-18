import 'dart:io';

import 'package:fahmani/screens/signup_screen.dart';
import 'package:fahmani/screens/signup_verify_screen.dart';
import 'package:fahmani/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phone_input/phone_input_package.dart';

/// لقطات شاشة (golden) لصفحة التسجيل وصفحة التوثيق — بدون جهاز أو محاكي.
Future<void> loadFonts() async {
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final f in files) {
      if (File(f).existsSync()) {
        final b = await File(f).readAsBytes();
        loader.addFont(Future.value(ByteData.view(b.buffer)));
      }
    }
    await loader.load();
  }

  // خطوط حقيقية بنفس عائلات التطبيق (Tajawal للنصوص، ElMessiri للعناوين)
  // خط عربي كامل (Cairo المضمّن في التطبيق) يُستخدم بدل خطوط google_fonts في الاختبار
  const c400 = 'assets/fonts/Cairo-400.ttf';
  const c700 = 'assets/fonts/Cairo-700.ttf';
  await load('Tajawal', [c400, c700]);
  await load('ElMessiri', [c400, c700]);
  await load('Roboto', [c400, c700]);
  const icons = '/tmp/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf';
  if (File(icons).existsSync()) {
    final ib = await File(icons).readAsBytes();
    final il = FontLoader('MaterialIcons')..addFont(Future.value(ByteData.view(ib.buffer)));
    await il.load();
  }
}


/// نسخة من ثيم التطبيق بدون google_fonts (الاختبار لا يصل للإنترنت)، بنفس الألوان والحدود
/// والخطوط العربية الكاملة (Cairo المضمّن في التطبيق) لعرض الصفحات كما تظهر للمستخدم.
ThemeData testTheme() {
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(
      seedColor: AppColors.primary,
      primary: AppColors.primary,
      secondary: AppColors.accent,
      surface: AppColors.white,
    ),
  );
  return base.copyWith(
    scaffoldBackgroundColor: AppColors.paper,
    textTheme: base.textTheme.apply(fontFamily: 'Tajawal').copyWith(
          headlineSmall: const TextStyle(fontFamily: 'ElMessiri', fontSize: 22, fontWeight: FontWeight.w700, color: AppColors.ink),
          headlineMedium: const TextStyle(fontFamily: 'ElMessiri', fontSize: 26, fontWeight: FontWeight.w700, color: AppColors.ink),
        ),
    appBarTheme: const AppBarTheme(
      backgroundColor: AppColors.white,
      foregroundColor: AppColors.ink,
      elevation: 0,
      centerTitle: true,
    ),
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

Widget wrap(Widget child) => MaterialApp(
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
      home: child,
    );

const _draft = SignupDraft(
  firstName: 'محمد',
  lastName: 'رجب',
  email: 'mohamed@example.com',
  phoneDigits: '201012345678',
  phoneDisplay: '+201012345678',
  password: 'secret123',
  role: 'mustafhem',
  gender: 'male',
  birthDate: '2006-05-05',
);

void main() {
  setUpAll(loadFonts);

  testWidgets('صفحة التسجيل', (tester) async {
    await tester.binding.setSurfaceSize(const Size(430, 1650));
    await tester.pumpWidget(wrap(const SignupScreen()));
    await tester.pumpAndSettle();
    // بيانات مثال لعرض النموذج ممتلئًا
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'محمد');
    await tester.enterText(fields.at(1), 'رجب');
    await tester.enterText(fields.at(2), 'mohamed@example.com');
    await tester.enterText(fields.at(3), '1012345678');
    await tester.enterText(fields.at(4), 'secret123');
    await tester.enterText(fields.at(5), 'secret123');
    await tester.tap(find.text('ذكر'));
    await tester.pumpAndSettle();
    // منتقي التاريخ الجاهز: نفتحه ونؤكد
    await tester.tap(find.text('تاريخ الميلاد'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تأكيد'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await precacheImage(const AssetImage('assets/images/logo.png'), tester.element(find.byType(SignupScreen)));
    });
    await tester.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/signup_form.png'));
  });

  testWidgets('صفحة التوثيق', (tester) async {
    await tester.binding.setSurfaceSize(const Size(430, 1150));
    await tester.pumpWidget(wrap(const SignupVerifyScreen(draft: _draft, autoSend: false)));
    await tester.pumpAndSettle();
    // كود مكتوب في بطاقة الهاتف فقط: يوضّح أن زر «توثيق الهاتف» يتفعّل بعد كتابة الكود
    await tester.enterText(find.byType(TextField).at(0), '123456');
    await tester.pumpAndSettle();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/signup_verify.png'));
  });
}
