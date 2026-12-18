import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:phone_input/phone_input_package.dart';

import '../data/countries.dart';
import '../hub/hub_common.dart';
import '../theme/app_theme.dart';
import 'signup_verify_screen.dart';

/// إنشاء حساب جديد — الخطوة الأولى: بيانات النموذج فقط.
/// لا يُنشأ أي حساب هنا؛ بعد «تسجيل» ينتقل المستخدم لصفحة التوثيق
/// (كود واتساب + كود الإيميل) ولا يُنشأ الحساب إلا بعد توثيق الاثنين.
class SignupScreen extends StatefulWidget {
  const SignupScreen({super.key});
  @override
  State<SignupScreen> createState() => _SignupScreenState();
}

class _SignupScreenState extends State<SignupScreen> {
  final _first = TextEditingController();
  final _last = TextEditingController();
  final _email = TextEditingController();
  final _pass = TextEditingController();
  final _pass2 = TextEditingController();
  final _phoneCtrl = PhoneController(null);

  PhoneNumber? _phone;
  String _role = 'mustafhem';
  String _gender = '';
  DateTime? _birth;
  bool _terms = false;
  bool _hide = true;
  String? _error;

  @override
  void dispose() {
    for (final c in [_first, _last, _email, _pass, _pass2]) {
      c.dispose();
    }
    _phoneCtrl.dispose();
    super.dispose();
  }

  /// رابط بخط تحته يفتح صفحة الشروط أو الخصوصية على المنصة.
  Widget _termsLink(String label, String path) {
    return InkWell(
      onTap: () => openWebPage(context, path),
      child: Text(
        label,
        style: const TextStyle(
          decoration: TextDecoration.underline,
          decorationColor: AppColors.primaryDark,
          color: AppColors.primaryDark,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  String? _validate() {
    if (_first.text.trim().length < 2 || _last.text.trim().length < 2) return 'اكتب الاسم الأول والأخير';
    final email = _email.text.trim();
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) return 'البريد الإلكتروني غير صحيح';
    final pn = _phone;
    if (pn == null || pn.nsn.isEmpty) return 'اكتب رقم الهاتف';
    if (!pn.isValid()) return 'رقم الهاتف غير صحيح';
    // نفس قواعد السيرفر (جدول الدول): الطول والبداية بعد كود الدولة، ماتكونش أوسع منها.
    final known = kCountries.where((c) => c.code == pn.countryCode);
    if (known.isNotEmpty) {
      final err = validatePhone(known.first, pn.nsn);
      if (err != null) return err;
    } else {
      final total = '${pn.countryCode}${pn.nsn}'.length;
      if (total < 11 || total > 15) return 'رقم الهاتف غير صحيح';
    }
    if (_pass.text.length < 8) return 'كلمة المرور يجب ألا تقل عن 8 أحرف';
    if (_pass.text != _pass2.text) return 'كلمتا المرور غير متطابقتين';
    if (_gender.isEmpty) return 'اختر الجنس';
    if (_birth == null) return 'اختر تاريخ الميلاد';
    final now = DateTime.now();
    var age = now.year - _birth!.year;
    if (now.month < _birth!.month || (now.month == _birth!.month && now.day < _birth!.day)) age--;
    if (age < 16) return 'يجب ألا يقل عمرك عن 16 سنة';
    if (!_terms) return 'يجب الموافقة على الشروط والأحكام';
    return null;
  }

  void _submit() {
    final err = _validate();
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    setState(() => _error = null);
    final pn = _phone!;
    final draft = SignupDraft(
      firstName: _first.text.trim(),
      lastName: _last.text.trim(),
      email: _email.text.trim().toLowerCase(),
      phoneDigits: '${pn.countryCode}${pn.nsn}',
      phoneDisplay: pn.international,
      password: _pass.text,
      role: _role,
      gender: _gender,
      birthDate: '${_birth!.year.toString().padLeft(4, '0')}-${_birth!.month.toString().padLeft(2, '0')}-${_birth!.day.toString().padLeft(2, '0')}',
    );
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => SignupVerifyScreen(draft: draft)));
  }

  /// منتقي تاريخ ميلاد جاهز (Material DatePicker) بترتيب يوم/شهر/سنة.
  Future<void> _pickBirth() async {
    final now = DateTime.now();
    final lastDate = DateTime(now.year - 16, now.month, now.day);
    var initial = _birth ?? DateTime(now.year - 18, now.month, now.day);
    if (initial.isAfter(lastDate)) initial = lastDate;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(1940),
      lastDate: lastDate,
      initialDatePickerMode: DatePickerMode.year,
      helpText: 'تاريخ الميلاد',
      cancelText: 'إلغاء',
      confirmText: 'تأكيد',
      fieldLabelText: 'تاريخ الميلاد',
    );
    if (picked != null) setState(() => _birth = DateTime(picked.year, picked.month, picked.day));
  }

  Widget _choice(String label, String value, String group, IconData icon, ValueChanged<String> onTap) {
    final sel = group == value;
    return Expanded(
      child: InkWell(
        onTap: () => onTap(value),
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 14),
          decoration: BoxDecoration(
            color: sel ? AppColors.primaryLight : Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: sel ? AppColors.primary : AppColors.line, width: sel ? 2 : 1),
          ),
          child: Column(children: [
            Icon(icon, color: sel ? AppColors.primaryDark : AppColors.muted),
            const SizedBox(height: 4),
            Text(label, style: TextStyle(fontWeight: FontWeight.w800, color: sel ? AppColors.primaryDark : AppColors.muted)),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('إنشاء حساب جديد')),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.all(20), children: [
          Center(child: Image.asset('assets/images/logo.png', width: 64, height: 64)),
          const SizedBox(height: 16),
          const Text('أنا أريد أن:', style: TextStyle(fontWeight: FontWeight.w900)),
          const SizedBox(height: 8),
          Row(children: [
            _choice('أستفهم (طالب علم)', 'mustafhem', _role, Icons.help_outline, (v) => setState(() => _role = v)),
            const SizedBox(width: 10),
            _choice('أُفهِّم (مُفهِّم)', 'mufhem', _role, Icons.school_outlined, (v) => setState(() => _role = v)),
          ]),
          const SizedBox(height: 16),
          Row(children: [
            Expanded(child: TextField(controller: _first, decoration: const InputDecoration(labelText: 'الاسم الأول'))),
            const SizedBox(width: 10),
            Expanded(child: TextField(controller: _last, decoration: const InputDecoration(labelText: 'الاسم الأخير'))),
          ]),
          const SizedBox(height: 12),
          TextField(
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            textDirection: TextDirection.ltr,
            decoration: const InputDecoration(labelText: 'البريد الإلكتروني'),
          ),
          const SizedBox(height: 12),
          // منتقي رقم دولي جاهز: العلم + كود الدولة + الرقم. الدولة الافتراضية مصر وقابلة للتغيير.
          Directionality(
            textDirection: TextDirection.ltr,
            child: PhoneInput(
              key: const Key('signup-phone-input'),
              controller: _phoneCtrl,
              defaultCountry: IsoCode.EG,
              countrySelectorNavigator: const CountrySelectorNavigator.bottomSheet(),
              onChanged: (pn) => setState(() => _phone = pn),
              decoration: const InputDecoration(labelText: 'رقم الهاتف'),
              autovalidateMode: AutovalidateMode.disabled,
            ),
          ),
          const SizedBox(height: 6),
          Row(children: [
            const Icon(Icons.chat_bubble_outline, size: 16, color: AppColors.muted),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                'يجب أن يكون الرقم متاح عليه واتساب',
                style: TextStyle(color: AppColors.muted, fontWeight: FontWeight.w700, fontSize: 12.5),
              ),
            ),
          ]),
          const SizedBox(height: 16),
          const Text('الجنس', style: TextStyle(fontWeight: FontWeight.w900)),
          const SizedBox(height: 8),
          Row(children: [
            _choice('ذكر', 'male', _gender, Icons.male, (v) => setState(() => _gender = v)),
            const SizedBox(width: 10),
            _choice('أنثى', 'female', _gender, Icons.female, (v) => setState(() => _gender = v)),
          ]),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _pickBirth,
            icon: const Icon(Icons.cake_outlined),
            label: Text(_birth == null ? 'تاريخ الميلاد' : '${_birth!.day}/${_birth!.month}/${_birth!.year}'),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _pass,
            obscureText: _hide,
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(
              labelText: 'كلمة المرور (8 أحرف على الأقل)',
              suffixIcon: IconButton(onPressed: () => setState(() => _hide = !_hide), icon: Icon(_hide ? Icons.visibility_off : Icons.visibility)),
            ),
          ),
          const SizedBox(height: 12),
          TextField(controller: _pass2, obscureText: _hide, textDirection: TextDirection.ltr, decoration: const InputDecoration(labelText: 'تأكيد كلمة المرور')),
          const SizedBox(height: 8),
          Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            Checkbox(value: _terms, onChanged: (v) => setState(() => _terms = v == true)),
            Expanded(
              child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
                const Text('أوافق على '),
                _termsLink('الشروط والأحكام', '/terms'),
                const Text(' و'),
                _termsLink('سياسة الخصوصية', '/privacy'),
              ]),
            ),
          ]),
          if (_error != null)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: const Color(0xFFFEF2F2), borderRadius: BorderRadius.circular(12)),
              child: Text(_error!, style: const TextStyle(color: Color(0xFFB91C1C), fontWeight: FontWeight.w700)),
            ),
          ElevatedButton(
            onPressed: _submit,
            child: const Text('تسجيل'),
          ),
          TextButton(onPressed: () => context.go('/login'), child: const Text('لدي حساب بالفعل؟ تسجيل الدخول')),
        ]),
      ),
    );
  }
}
