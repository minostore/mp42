import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:go_router/go_router.dart';
import '../services/auth_service.dart';
import '../services/firestore_service.dart';
import '../services/owner_profile_service.dart';
import '../services/admin_view_mode.dart';
import '../services/app_update_service.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'edit_owner_name_screen.dart';
import 'app_update_screen.dart';
import '../models/user_profile.dart';
import '../theme/app_theme.dart';
import '../widgets/user_avatar.dart';
import '../widgets/public_id_card.dart';
import '../hub/hub_common.dart';
import 'edit_profile_screen.dart';
import 'instructor_dashboard_screen.dart';

class _InfoPage extends StatelessWidget {
  final String title;
  final String body;
  const _InfoPage({required this.title, required this.body});
  @override Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: Text(title)), body: RefreshIndicator(onRefresh: () async {}, child: ListView(padding: const EdgeInsets.all(20), children: [Text(body, style: const TextStyle(height: 1.8, fontSize: 14))])));
}

/// بدء وضع رؤية حساب الإدارة ثم الرجوع للرئيسية بالدور المعروض.
Future<void> _startAdminView(BuildContext context, AdminViewMode mode) async {
  await AdminViewModeService.instance.setMode(mode);
  if (!context.mounted) return;
  context.go('/home');
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text('أنت الآن في وضع رؤية «${AdminViewModeService.instance.label}»: التصفح فقط بدون تنفيذ.')),
  );
}

class AccountTab extends StatelessWidget {
  const AccountTab({super.key});

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return const SizedBox.shrink();

    return SafeArea(
      child: StreamBuilder<UserProfile?>(
        stream: FirestoreService().watchUserProfile(user.uid),
        builder: (context, snap) {
          final profile = snap.data;
          final name = profile?.name.isNotEmpty == true
              ? profile!.name
              : (user.displayName?.isNotEmpty == true ? user.displayName! : 'طالب فهمت');
          final email = profile?.email.isNotEmpty == true ? profile!.email : (user.email ?? '');
          final photoUrl = profile?.photoUrl ?? '';
          final isMofahhem = profile?.isMofahhem ?? false;

          return ListView(
            children: [
              Container(
                color: AppColors.primaryDark,
                padding: const EdgeInsets.fromLTRB(18, 24, 18, 22),
                child: Column(
                  children: [
                    UserAvatar(photoUrl: photoUrl, gender: profile?.gender, radius: 38),
                    const SizedBox(height: 10),
                    Text(name, style: const TextStyle(color: AppColors.paper, fontWeight: FontWeight.w800, fontSize: 17)),
                    Row(mainAxisSize: MainAxisSize.min, children: [
                      Flexible(child: Text(email, textDirection: TextDirection.ltr, style: const TextStyle(color: Color(0xFFA9BAC0), fontSize: 12.5))),
                      const SizedBox(width: 4),
                      const Icon(Icons.lock_outline, size: 13, color: Color(0xFFA9BAC0)),
                    ]),
                    const PublicIdCard(margin: EdgeInsets.only(top: 12)),
                    const SizedBox(height: 16),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.paper,
                        side: const BorderSide(color: AppColors.paperDim),
                      ),
                      onPressed: profile == null ? null : () => Navigator.push(context, MaterialPageRoute(builder: (_) => EditProfileScreen(profile: profile))),
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      label: const Text('تعديل الملف الشخصي'),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 18, 18, 8),
                child: Text('الحساب والأمان', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
              ),
              // تعديل الاسم للمالك بس، وبيطلب كلمة المرور قبل الحفظ.
              const _OwnerNameTile(),
              // فحص التحديث يدويًا: بيشتغل حتى لو المستخدم كان «تخطى» التحديث قبل كده.
              const _CheckUpdateTile(),
              if (isMofahhem)
                ListTile(
                  leading: const Icon(Icons.dashboard_outlined),
                  title: const Text('لوحة التحكم'),
                  subtitle: const Text('إنشاء ونشر كورساتك ومتابعة حالتها'),
                  trailing: const Icon(Icons.chevron_left),
                  onTap: profile == null ? null : () => Navigator.push(context, MaterialPageRoute(builder: (_) => InstructorDashboardScreen(profile: profile))),
                ),
              // حساب الإدارة: الدخول للوحة التحكم، أو التصفح في وضع رؤية «مفهم»/«مستفهم» بدون تنفيذ.
              if (profile?.isAdmin == true) ...[
                ListTile(
                  leading: const Icon(Icons.admin_panel_settings_outlined, color: AppColors.gold),
                  title: const Text('لوحة التحكم'),
                  subtitle: const Text('كل أدوات الإدارة والتوثيق'),
                  trailing: const Icon(Icons.chevron_left),
                  onTap: () async {
                    // لوحة التحكم = طريق الرجوع من وضع الرؤية.
                    await AdminViewModeService.instance.clear();
                    if (context.mounted) context.push('/admin-control');
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.visibility_outlined),
                  title: const Text('رؤية مفهم'),
                  subtitle: const Text('تصفح التطبيق كما يراه المُفهم، بدون تنفيذ أي عملية'),
                  trailing: AdminViewModeService.instance.mode == AdminViewMode.mufhem
                      ? const Icon(Icons.check_circle, color: AppColors.accent)
                      : const Icon(Icons.chevron_left),
                  onTap: () => _startAdminView(context, AdminViewMode.mufhem),
                ),
                ListTile(
                  leading: const Icon(Icons.visibility_outlined),
                  title: const Text('رؤية مستفهم'),
                  subtitle: const Text('تصفح التطبيق كما يراه المُستفهم، بدون تنفيذ أي عملية'),
                  trailing: AdminViewModeService.instance.mode == AdminViewMode.mustafhem
                      ? const Icon(Icons.check_circle, color: AppColors.accent)
                      : const Icon(Icons.chevron_left),
                  onTap: () => _startAdminView(context, AdminViewMode.mustafhem),
                ),
                ListTile(
                  leading: const Icon(Icons.mark_email_read_outlined),
                  title: const Text('توثيق حسابي (إيميل + رقم)'),
                  subtitle: const Text('ربط الإيميل والموبايل وتغييرهما برمز تحقق'),
                  trailing: const Icon(Icons.chevron_left),
                  onTap: () => context.push('/admin-contact'),
                ),
              ],
              ListTile(
                leading: const Icon(Icons.support_agent),
                title: const Text('خدمة العملاء'),
                subtitle: const Text('اسأل البوت، ولو محتاج موظف بنحوّلك بتذكرة'),
                trailing: const Icon(Icons.chevron_left),
                onTap: () => context.push('/support-chat'),
              ),
              ListTile(
                leading: const Icon(Icons.verified_user_outlined),
                title: const Text('أمان الحساب والأجهزة'),
                subtitle: Text(user.email ?? 'إدارة الأمان والأجهزة'),
                trailing: const Icon(Icons.chevron_left),
                onTap: () => context.push('/account-security'),
              ),
              const Divider(height: 1),
              ListTile(leading: const Icon(Icons.menu_book_outlined), title: const Text('كورساتي والمفضلة'), trailing: const Icon(Icons.chevron_left), onTap: () => DefaultTabController.of(context)?.animateTo(0)),
              ListTile(leading: const Icon(Icons.info_outline), title: const Text('من نحن'), trailing: const Icon(Icons.chevron_left), onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const _InfoPage(title: 'من نحن', body: 'Fahimt منصة تعليمية لعرض الكورسات والمحاضرات ومتابعة التعلم من خلال التطبيق والمنصة.')))),
              ListTile(leading: const Icon(Icons.privacy_tip_outlined), title: const Text('سياسة الخصوصية'), subtitle: const Text('النسخة المعتمدة على المنصة'), trailing: const Icon(Icons.chevron_left), onTap: () => openWebPage(context, '/privacy')),
              ListTile(leading: const Icon(Icons.assignment_return_outlined), title: const Text('سياسة الاسترجاع'), trailing: const Icon(Icons.chevron_left), onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const _InfoPage(title: 'سياسة الاسترجاع', body: 'تخضع طلبات الاسترجاع لشروط سياسة الاسترجاع المنشورة على المنصة، ويتم التعامل معها من خلال الدعم وإدارة المدفوعات.')))),
              ListTile(
                leading: const Icon(Icons.lock_outline),
                title: const Text('تغيير كلمة المرور'),
                trailing: const Icon(Icons.chevron_left),
                onTap: () => context.push('/change-password'),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.person_off_outlined, color: AppColors.coral),
                title: const Text('حذف حسابي', style: TextStyle(color: AppColors.coral)),
                subtitle: const Text('طلب حذف الحساب وبياناتك نهائيًا'),
                trailing: const Icon(Icons.chevron_left),
                onTap: () => context.push('/delete-account'),
              ),
              ListTile(
                leading: const Icon(Icons.logout, color: AppColors.coral),
                title: const Text('تسجيل الخروج', style: TextStyle(color: AppColors.coral)),
                onTap: () async {
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: const Text('تسجيل الخروج', textAlign: TextAlign.center),
                      content: const Text(
                        'هل تريد تسجيل الخروج من حسابك؟',
                        textAlign: TextAlign.center,
                        style: TextStyle(height: 1.6, fontWeight: FontWeight.w700),
                      ),
                      actionsAlignment: MainAxisAlignment.center,
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
                        FilledButton(
                          onPressed: () => Navigator.pop(ctx, true),
                          style: FilledButton.styleFrom(backgroundColor: AppColors.coral),
                          child: const Text('تسجيل الخروج'),
                        ),
                      ],
                    ),
                  );
                  if (ok != true) return;
                  await AdminViewModeService.instance.clear();
                  await AuthService().signOut();
                  if (context.mounted) context.go('/login');
                },
              ),
            ],
          );
        },
      ),
    );
  }
}

/// مدخل «تعديل اسمي» — بيظهر للمالك بس، والدور بييجي من السيرفر (getMyAdminRole).
class _OwnerNameTile extends StatelessWidget {
  const _OwnerNameTile();

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<AdminRole?>(
      future: OwnerProfileService.myRole(),
      builder: (context, snap) {
        final role = snap.data;
        if (role == null || !role.isOwner) return const SizedBox.shrink();
        return ListTile(
          leading: const Icon(Icons.badge_outlined),
          title: const Text('تعديل اسمي'),
          subtitle: const Text('متاح للمالك بعد تأكيد كلمة المرور'),
          trailing: const Icon(Icons.chevron_left),
          onTap: () async {
            final saved = await Navigator.push<String>(
              context,
              MaterialPageRoute(builder: (_) => EditOwnerNameScreen(currentName: role.fullName)),
            );
            if (saved != null && context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم تحديث الاسم.')));
            }
          },
        );
      },
    );
  }
}

/// «تحقق من التحديث»: فحص فوري وبيوضح النتيجة أو سبب الفشل بدل ما يفضل صامت.
class _CheckUpdateTile extends StatefulWidget {
  const _CheckUpdateTile();

  @override
  State<_CheckUpdateTile> createState() => _CheckUpdateTileState();
}

class _CheckUpdateTileState extends State<_CheckUpdateTile> {
  bool _busy = false;

  Future<void> _run() async {
    if (_busy) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    try {
      final u = await AppUpdateService.instance.checkNow();
      if (!mounted) return;
      if (u != null) {
        await navigator.push(MaterialPageRoute(builder: (_) => AppUpdateScreen(update: u)));
        return;
      }
      final info = await PackageInfo.fromPlatform();
      final err = AppUpdateService.lastError;
      messenger.showSnackBar(SnackBar(
        content: Text(err == null ? 'أنت على آخر إصدار (${info.version}).' : 'تعذر فحص التحديث: $err'),
      ));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('تعذر فحص التحديث: $e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: const Icon(Icons.system_update_alt),
      title: const Text('تحقق من التحديث'),
      subtitle: const Text('يفحص آخر إصدار منشور فورًا'),
      trailing: _busy
          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
          : const Icon(Icons.chevron_left),
      onTap: _busy ? null : _run,
    );
  }
}
