import 'package:flutter_test/flutter_test.dart';
import 'package:fahmani/services/offer_rules.dart';
import 'package:fahmani/services/pricing_service.dart';

void main() {
  final sessionMap = <String, dynamic>{
    'ok': true,
    'version': '2026-12-12',
    'currencyInSentence': 'جنيها',
    'currencyInTable': 'ج.م',
    'types': [
      {'id': 'audio', 'label': 'جلسة صوتية'},
      {'id': 'video', 'label': 'جلسة فيديو'},
    ],
    'durations': [
      {'minutes': 30, 'label': '30 دقيقة'},
      {'minutes': 60, 'label': '60 دقيقة'},
    ],
    'floors': {
      'audio': {'30': 50, '60': 100},
      'video': {'30': 160, '60': 320},
    },
    'texts': {
      'typeTitle': 'نوع الجلسة',
      'requestFloorLine': 'أقل سعر لهذا الاختيار: {price} جنيها',
      'offerFloorLine': 'أقل سعر مسموح لهذا الاختيار: {price} جنيها',
      'chooseBoth': 'اختر نوع الجلسة ومدة الجلسة أولا.',
    },
    'consent': {
      'text': 'نص عام',
      'byType': {'audio': 'نص صوتي', 'video': 'نص فيديو'},
      'button': 'أوافق وأبدأ الجلسة',
    },
  };

  test('أرضية الجلسة بتتقري من الجدول اللي جاي من السيرفر', () {
    final p = SessionPricing.fromMap(sessionMap);
    expect(p.floorFor('audio', 30), 50);
    expect(p.floorFor('video', 60), 320);
    expect(p.floorFor('video', 90), isNull);
    expect(p.floorFor('text', 30), isNull);
  });

  test('سطر الأرضية بيتكوّن من نص السيرفر بالرقم الصح', () {
    final p = SessionPricing.fromMap(sessionMap);
    expect(p.lineWithPrice('requestFloorLine', 50), 'أقل سعر لهذا الاختيار: 50 جنيها');
    expect(p.lineWithPrice('offerFloorLine', 320), 'أقل سعر مسموح لهذا الاختيار: 320 جنيها');
  });

  test('نص إقرار التسجيل بيتغير بنوع الجلسة', () {
    final p = SessionPricing.fromMap(sessionMap);
    expect(p.consentTextFor('audio'), 'نص صوتي');
    expect(p.consentTextFor('video'), 'نص فيديو');
    expect(p.consentTextFor('other'), 'نص عام');
    expect(p.consentButton, 'أوافق وأبدأ الجلسة');
  });

  test('شرائح الكورس وأرضياتها من getCoursePricing', () {
    final c = CoursePricing.fromMap({
      'ok': true,
      'version': '2026-12-12',
      'tiers': [
        {'id': '1gb', 'gb': 1, 'label': 'حتى 1 جيجابايت', 'floor': 300, 'friendsFloor': 200, 'floorLine': 'أقل سعر للكورس: 300 جنيها', 'friendsLine': 'أقل سعر للفرد: 200 جنيها'},
        {'id': '3gb', 'gb': 3, 'label': 'حتى 3 جيجابايت', 'floor': 700, 'friendsFloor': 550, 'floorLine': 'أقل سعر للكورس: 700 جنيها', 'friendsLine': 'أقل سعر للفرد: 550 جنيها'},
      ],
      'texts': {'commissionLine': 'عمولة المنصة على الكورسات 15% لفترة محدودة.'},
    });
    expect(c.tiers.length, 2);
    expect(c.tierById('3gb')!.floor, 700);
    expect(c.tierById('6gb'), isNull);
    expect(c.commissionLine, contains('15%'));
  });

  test('تنسيق المبلغ من غير كسور للأرقام الصحيحة', () {
    expect(moneyText(50), '50');
    expect(moneyText(99.5), '99.50');
  });
}
