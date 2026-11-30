import 'package:flutter/material.dart';

const String kVerifiedMessage = 'حساب موثّق: فريق فهمت راجع هوية صاحب هذا الحساب وتأكد منها، فهو حساب موثوق. لا تظهر بيانات الهوية لأي مستخدم.';

bool isVerifiedUser(Map<String, dynamic>? m) {
  if (m == null) return false;
  return m['isVerified'] == true || (m['verificationStatus'] ?? '').toString() == 'verified';
}

Future<void> showVerifiedInfo(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: const Icon(Icons.verified, color: Color(0xFF2563EB), size: 40),
      title: const Text('حساب موثّق'),
      content: const Text(kVerifiedMessage, textAlign: TextAlign.center, style: TextStyle(height: 1.7)),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('حسنًا'))],
    ),
  );
}

/// علامة التوثيق: الضغط عليها يعرض رسالة التوثيق.
class VerifiedBadge extends StatelessWidget {
  final double size;
  const VerifiedBadge({super.key, this.size = 18});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: () => showVerifiedInfo(context),
        child: Icon(Icons.verified, size: size, color: const Color(0xFF2563EB)),
      ),
    );
  }
}
