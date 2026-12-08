/// تفسير رد السيرفر بعد طلب كود تحقق (إيميل / واتساب / كود الحساب).
/// النص اللي بيتعرض للمستخدم بيتحدد من رد السيرفر (ok + channel) مش من اختيار المستخدم،
/// ولو السيرفر ما أكدش الإرسال بنقول «لم يتأكد الإرسال» ونقول إيه الخطوة اللي يعملها.

enum OtpKind {
  /// sendSignupEmailOtp
  signupEmail,

  /// sendWhatsappOtp (mode: send أو inbound)
  whatsapp,

  /// requestPasswordChangeCode / requestDeletionOtp (channel: email | phone)
  account,
}

enum OtpOutcome {
  /// السيرفر أكد إنه بعت الكود.
  sent,

  /// الكود اتجهز بس المستخدم هو اللي لازم يبدأ المحادثة مع بوت الواتساب (inbound).
  awaitingUser,

  /// مفيش تأكيد واضح من السيرفر.
  notConfirmed,
}

class OtpSendResult {
  final OtpOutcome outcome;

  /// القناة الفعلية حسب رد السيرفر: email | whatsapp | '' (مجهولة).
  final String channel;
  final String sentTo;
  final int? expiresInSeconds;
  final String? warning;
  final String message;

  const OtpSendResult({
    required this.outcome,
    required this.channel,
    required this.sentTo,
    required this.message,
    this.expiresInSeconds,
    this.warning,
  });

  bool get confirmed => outcome == OtpOutcome.sent;
}

/// أقل فاصل بين طلبين عند السيرفر (whatsapp-otp.js: MIN_SECONDS_BETWEEN_SENDS، security.js: دقيقة).
const int kOtpResendSeconds = 60;

/// sendSignupEmailOtp: 30 ثانية بين الطلبات (10 في الساعة).
const int kOtpEmailSignupResendSeconds = 30;

String _expiryText(int? seconds) {
  if (seconds == null || seconds <= 0) return '';
  final m = (seconds / 60).round();
  return m >= 1 ? ' الكود صالح لمدة $m ${m == 1 ? 'دقيقة' : (m <= 10 ? 'دقائق' : 'دقيقة')}.' : ' الكود صالح لمدة $seconds ثانية.';
}

String _channelLabel(String channel) => channel == 'email' ? 'بريدك الإلكتروني' : 'واتساب';

OtpSendResult interpretOtpSend(
  Map<String, dynamic> data, {
  required OtpKind kind,
  String? target,
}) {
  final ok = data['ok'] == true;
  final mode = (data['mode'] ?? '').toString();
  final rawChannel = (data['channel'] ?? '').toString().toLowerCase();
  final sentTo = (data['sentTo'] ?? '').toString();
  final warning = (data['warning'] ?? '').toString().trim();
  final exp = data['expiresInSeconds'] is num ? (data['expiresInSeconds'] as num).toInt() : null;

  // القناة الفعلية
  String channel;
  switch (kind) {
    case OtpKind.signupEmail:
      channel = 'email';
      break;
    case OtpKind.whatsapp:
      channel = 'whatsapp';
      break;
    case OtpKind.account:
      channel = rawChannel == 'email' ? 'email' : (rawChannel == 'phone' || rawChannel == 'whatsapp' ? 'whatsapp' : '');
      break;
  }

  if (kind == OtpKind.whatsapp && mode == 'inbound' && ok) {
    final bot = (data['bot'] ?? '').toString();
    return OtpSendResult(
      outcome: OtpOutcome.awaitingUser,
      channel: 'whatsapp',
      sentTo: sentTo,
      expiresInSeconds: exp,
      message: bot.isEmpty
          ? 'لسه ماتبعتش كود. اضغط «إرسال الكود على واتساب» ليوصلك كود من 6 أرقام.'
          : 'لسه ماتبعتش كود. افتح واتساب من نفس الرقم وابعت «كود التحقق» للبوت، وهيرد عليك بكود من 6 أرقام.${_expiryText(exp)}',
    );
  }

  if (!ok) {
    return OtpSendResult(
      outcome: OtpOutcome.notConfirmed,
      channel: channel,
      sentTo: sentTo,
      expiresInSeconds: exp,
      message: kind == OtpKind.whatsapp
          ? 'لم يتأكد الإرسال. اضغط «افتح واتساب وأرسل كود التحقق» وابعت الرسالة للبوت، أو أعد المحاولة بعد دقيقة.'
          : 'لم يتأكد الإرسال. أعد المحاولة بعد دقيقة، ولو ما وصلش راجع الرسائل غير المرغوب فيها أو غيّر طريقة الإرسال.',
    );
  }

  if (warning.isNotEmpty) {
    return OtpSendResult(
      outcome: OtpOutcome.notConfirmed,
      channel: channel,
      sentTo: sentTo,
      expiresInSeconds: exp,
      warning: warning,
      message: 'لم يتأكد الإرسال: الكود اتبعت كرسالة عادية وممكن ما توصلش. افتح واتساب وابعت «كود التحقق» للبوت ليرد عليك بالكود.',
    );
  }

  final who = sentTo.isNotEmpty ? sentTo : (target ?? '');
  final label = _channelLabel(channel);
  final where = channel.isEmpty
      ? 'تم الإرسال${who.isEmpty ? '' : ' إلى $who'}'
      : 'تم إرسال الكود إلى $label${who.isEmpty ? '' : ' ($who)'}';
  return OtpSendResult(
    outcome: OtpOutcome.sent,
    channel: channel,
    sentTo: sentTo,
    expiresInSeconds: exp,
    message: '$where.${_expiryText(exp)}${channel == 'email' ? ' لو مش لاقيه بص في الرسائل غير المرغوب فيها.' : ''}',
  );
}

/// أقل ثواني انتظار: من details (retryAfterSeconds/waitSeconds) أو من نص الرسالة «استنى N ثانية».
int? parseWaitSeconds({dynamic details, String? message}) {
  if (details is Map) {
    final v = int.tryParse('${details['retryAfterSeconds'] ?? details['waitSeconds'] ?? ''}');
    if (v != null && v > 0) return v;
  }
  if (message != null) {
    final normalized = message.replaceAllMapped(RegExp('[٠-٩]'), (m) => (m[0]!.codeUnitAt(0) - 0x0660).toString());
    final m = RegExp(r'(\d{1,4})\s*(?:ثانية|ثواني|ث)').firstMatch(normalized);
    if (m != null) {
      final v = int.tryParse(m.group(1)!);
      if (v != null && v > 0) return v;
    }
    final mm = RegExp(r'دقيقة').hasMatch(normalized);
    if (mm && normalized.contains('انتظر')) return 60;
  }
  return null;
}
