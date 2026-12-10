import 'package:flutter/material.dart';

/// مفتاح التنقل العام: يسمح لأي طبقة (خدمات/بوابات تحقق) تفتح شاشة أو حوار
/// من غير ما تكون جوه شجرة الواجهات. بيتضبط مرة واحدة في MaterialApp.
final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();
