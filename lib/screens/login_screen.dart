import 'package:flutter/services.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../services/device_lock_service.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../services/auth_service.dart';
import '../services/firebase_bootstrap.dart';
import '../services/active_istifham.dart';
import '../services/firestore_service.dart';
import '../theme/app_theme.dart';
import '../services/error_center.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _auth = AuthService();
  final _emailCtrl = TextEditingController();
  final _passCtrl = TextEditingController();

  bool _loading = false;
  bool _obscurePassword = true;
  String? _error;

  @override
  void dispose() {
    _emailCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();

    final email = _emailCtrl.text.trim();
    final password = _passCtrl.text;

    if (email.isEmpty) {
      setState(() {
        _error = 'اكتب البريد الإلكتروني';
      });
      return;
    }

    if (password.isEmpty) {
      setState(() {
        _error = 'اكتب كلمة المرور';
      });
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final firebaseReady = await FirebaseBootstrap.instance.waitUntilReady(
        timeout: const Duration(seconds: 30),
      );
      if (!firebaseReady) {
        final details = FirebaseBootstrap.instance.lastError;
        throw FirebaseAuthException(
          code: 'firebase-not-ready',
          message: details.isEmpty
              ? 'لم تكتمل تهيئة خدمات Firebase بعد.'
              : 'لم تكتمل تهيئة Firebase: $details',
        );
      }

      final cred = await _auth.signIn(email, password);

      final user = cred.user;

      if (user == null) {
        throw FirebaseAuthException(
          code: 'user-null',
          message: 'تعذر الحصول على بيانات المستخدم بعد نجاح تسجيل الدخول',
        );
      }

      // Firestore profile sync must not make a successful Firebase Auth login
      // look like a failed login. If Firestore rules/network fail, continue to
      // the home screen and let the profile sync recover later.
      try {
        await FirestoreService().ensureUserProfile(
          uid: user.uid,
          name: user.displayName,
          email: user.email,
          phone: user.phoneNumber,
        ).timeout(const Duration(seconds: 8));
      } catch (_) {
        // Auth succeeded. Do not block the user because profile persistence
        // is a separate Firestore operation.
      }

      // قفل الجهاز الواحد: لو الحساب مسجّل على جهاز آخر نخرّج المستخدم ونعرض السبب
      final lock = await DeviceLockService.claim();
      if (lock.locked) {
        // يبقى مسجل الدخول لكن محجوبًا: شاشة طلب اعتماد الجهاز الجديد
        if (!mounted) return;
        context.go('/device-locked');
        return;
      }

      if (!mounted) return;

      // بعد الدخول: الإشعار/الديب لينك المعلّق، وإلا الاستفهام الحالي، وإلا الرئيسية.
      final next = await ActiveIstifham.routeAfterAuth();
      if (!mounted) return;
      context.go(next);
    } on FirebaseAuthException catch (e) {
      if (!mounted) return;

      String message;

      switch (e.code) {
        case 'invalid-email':
          message = 'البريد الإلكتروني غير صحيح';
          break;

        case 'user-not-found':
          message = 'لا يوجد حساب بهذا البريد الإلكتروني';
          break;

        case 'wrong-password':
          message = 'كلمة المرور غير صحيحة';
          break;

        case 'invalid-credential':
          message = 'البريد الإلكتروني أو كلمة المرور غير صحيحة';
          break;

        case 'user-disabled':
          message = 'تم تعطيل هذا الحساب';
          break;

        case 'too-many-requests':
          message = 'تمت محاولات تسجيل دخول كثيرة، حاول لاحقًا';
          break;

        case 'network-request-failed':
          message = 'تحقق من اتصال الإنترنت وحاول مرة أخرى';
          break;

        case 'firebase-not-ready':
          message = e.message?.isNotEmpty == true
              ? e.message!
              : 'لم تكتمل تهيئة Firebase بعد. حاول مرة أخرى.';
          break;

        case 'operation-not-allowed':
          message =
              'تسجيل الدخول بالبريد الإلكتروني غير مفعّل في Firebase';
          break;

        default:
          message = 'تعذر تسجيل الدخول. رمز الخطأ: ${e.code}';
      }

      // الأخطاء التقنية (إعداد Firebase/الشبكة) تظهر فورًا بسببها والمطلوب لحلها
      if (const ['firebase-not-ready', 'operation-not-allowed', 'app-not-authorized', 'internal-error', 'unknown', 'user-null'].contains(e.code) ||
          message.startsWith('تعذر تسجيل الدخول')) {
        ErrorCenter.instance.report(e, where: 'تسجيل الدخول');
      }
      setState(() {
        _error = message;
      });
    } catch (e, st) {
      if (!mounted) return;

      final err = ErrorCenter.instance.report(e, where: 'تسجيل الدخول', stack: st);
      setState(() {
        _error = err.title;
      });
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(26),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(borderRadius: BorderRadius.circular(16), child: Image.asset('assets/images/logo.png', width: 64, height: 64)),

              const SizedBox(height: 22),

              Text(
                'أهلًا بعودتك',
                style: Theme.of(context).textTheme.headlineMedium,
              ),

              const SizedBox(height: 6),

              const Text(
                'سجّل الدخول للمتابعة من حيث توقفت',
                style: TextStyle(
                  color: AppColors.muted,
                ),
              ),

              const SizedBox(height: 26),

              TextField(
                controller: _emailCtrl,
                keyboardType: TextInputType.emailAddress,
                textInputAction: TextInputAction.next,
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(
                  labelText: 'البريد الإلكتروني',
                  hintText: 'example@email.com',
                  prefixIcon: Icon(Icons.email_outlined),
                ),
              ),

              const SizedBox(height: 14),

              TextField(
                controller: _passCtrl,
                obscureText: _obscurePassword,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) {
                  if (!_loading) {
                    _submit();
                  }
                },
                decoration: InputDecoration(
                  labelText: 'كلمة المرور',
                  prefixIcon: const Icon(Icons.lock_outline),
                  suffixIcon: IconButton(
                    onPressed: () {
                      setState(() {
                        _obscurePassword = !_obscurePassword;
                      });
                    },
                    icon: Icon(
                      _obscurePassword
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                    ),
                  ),
                ),
              ),

              if (_error != null) ...[
                const SizedBox(height: 12),

                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.coral.withOpacity(0.08),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SelectableText(
                        _error!,
                        style: const TextStyle(
                          color: AppColors.coral,
                          fontSize: 12.5,
                        ),
                      ),
                      const SizedBox(height: 6),
                      TextButton.icon(
                        onPressed: () async {
                          await Clipboard.setData(ClipboardData(text: _error!));
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('تم نسخ الخطأ')),
                          );
                        },
                        icon: const Icon(Icons.copy, size: 16),
                        label: const Text('نسخ الخطأ'),
                      ),
                    ],
                  ),
                ),
              ],

              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: _loading
                      ? null
                      : () => context.push('/forgot-password'),
                  child: const Text('نسيت كلمة المرور؟'),
                ),
              ),

              const SizedBox(height: 8),

              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _loading ? null : _submit,
                  child: _loading
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: AppColors.primaryDark,
                          ),
                        )
                      : const Text('تسجيل الدخول'),
                ),
              ),

              const SizedBox(height: 12),
              Center(
                child: TextButton(
                  onPressed: _loading ? null : () => context.push('/signup'),
                  child: const Text('مستخدم جديد؟ أنشئ حسابك الآن', style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.accent)),
                ),
              ),

              const SizedBox(height: 20),

            ],
          ),
        ),
      ),
    );
  }
}
