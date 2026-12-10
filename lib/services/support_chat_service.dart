import 'api_functions.dart';

/// رد البوت على سؤال في شات الدعم (supportBotAsk).
class SupportAnswer {
  final String code; // answered | unknown_offer_handoff | handoff
  final String kind;
  final String answer;
  final List<SupportStep> steps;
  final List<String> suggestions;
  final String handoffTitle;
  final String source;
  final double? balance;

  const SupportAnswer({
    this.code = 'answered',
    this.kind = '',
    this.answer = '',
    this.steps = const <SupportStep>[],
    this.suggestions = const <String>[],
    this.handoffTitle = '',
    this.source = '',
    this.balance,
  });

  bool get offersHandoff => code == 'unknown_offer_handoff';
  bool get wantsHandoff => code == 'handoff';

  factory SupportAnswer.fromMap(Map<String, dynamic> m) {
    final rawSteps = m['steps'];
    final steps = <SupportStep>[];
    if (rawSteps is List) {
      for (final s in rawSteps) {
        if (s is Map) {
          final text = (s['text'] ?? '').toString().trim();
          if (text.isEmpty) continue;
          steps.add(SupportStep(text: text, imageUrl: (s['imageUrl'] ?? '').toString().trim()));
        } else if (s != null && s.toString().trim().isNotEmpty) {
          steps.add(SupportStep(text: s.toString().trim()));
        }
      }
    }
    final rawSuggestions = m['suggestions'];
    final suggestions = <String>[];
    if (rawSuggestions is List) {
      for (final s in rawSuggestions) {
        final t = s?.toString().trim() ?? '';
        if (t.isNotEmpty) suggestions.add(t);
      }
    }
    final account = m['account'];
    double? balance;
    if (account is Map && account['balance'] is num) balance = (account['balance'] as num).toDouble();
    return SupportAnswer(
      code: (m['code'] ?? 'answered').toString(),
      kind: (m['kind'] ?? '').toString(),
      answer: (m['answer'] ?? '').toString(),
      steps: steps,
      suggestions: suggestions,
      handoffTitle: (m['handoffTitle'] ?? '').toString(),
      source: (m['source'] ?? '').toString(),
      balance: balance,
    );
  }
}

class SupportStep {
  final String text;
  final String imageUrl;
  const SupportStep({required this.text, this.imageUrl = ''});
}

/// تذكرة دعم في قائمة المستخدم (supportMyTickets).
class SupportTicketSummary {
  final String id;
  final String channel; // web | whatsapp
  final String status; // open | replied | closed | archived
  final String statusLabel;
  final String subject;
  final String lastMessage;
  final String lastUpdate;
  final num? rating;

  const SupportTicketSummary({
    required this.id,
    this.channel = 'web',
    this.status = 'open',
    this.statusLabel = '',
    this.subject = '',
    this.lastMessage = '',
    this.lastUpdate = '',
    this.rating,
  });

  factory SupportTicketSummary.fromMap(Map<String, dynamic> m) => SupportTicketSummary(
        id: (m['id'] ?? '').toString(),
        channel: (m['channel'] ?? 'web').toString(),
        status: (m['status'] ?? 'open').toString(),
        statusLabel: (m['statusLabel'] ?? '').toString(),
        subject: (m['subject'] ?? '').toString(),
        lastMessage: (m['lastMessage'] ?? '').toString(),
        lastUpdate: (m['lastUpdate'] ?? '').toString(),
        rating: m['rating'] is num ? m['rating'] as num : null,
      );
}

/// رسالة داخل تذكرة (supportTicketMessages).
class SupportTicketMessage {
  final String id;
  final String text;
  final bool isAdmin;
  final String senderName;
  final String createdAt;
  final String channel;

  const SupportTicketMessage({
    required this.id,
    required this.text,
    this.isAdmin = false,
    this.senderName = '',
    this.createdAt = '',
    this.channel = 'web',
  });

  factory SupportTicketMessage.fromMap(Map<String, dynamic> m) => SupportTicketMessage(
        id: (m['id'] ?? '').toString(),
        text: (m['text'] ?? '').toString(),
        isAdmin: m['isAdmin'] == true,
        senderName: (m['senderName'] ?? '').toString(),
        createdAt: (m['createdAt'] ?? '').toString(),
        channel: (m['channel'] ?? 'web').toString(),
      );
}

class SupportTicketThread {
  final String id;
  final String status;
  final String statusLabel;
  final String subject;
  final String channel;
  final num? rating;
  final List<SupportTicketMessage> messages;

  const SupportTicketThread({
    required this.id,
    this.status = 'open',
    this.statusLabel = '',
    this.subject = '',
    this.channel = 'web',
    this.rating,
    this.messages = const <SupportTicketMessage>[],
  });
}

/// شات الدعم داخل التطبيق: نفس بوت الواتساب على السيرفر (supportBotAsk) ونفس التذاكر.
class SupportChatService {
  SupportChatService._();

  static Future<SupportAnswer> ask(String text) async {
    final res = await HttpsCallable('supportBotAsk').call<Map<String, dynamic>>({'text': text});
    return SupportAnswer.fromMap(Map<String, dynamic>.from(res.data));
  }

  /// تحويل لخدمة العملاء: إما العميل طلبها (user_requested) أو البوت عرضها (bot_offered).
  static Future<String> handoff(String text, {required String reason}) async {
    final res = await HttpsCallable('supportBotHandoff').call<Map<String, dynamic>>({'text': text, 'reason': reason});
    return (res.data['ticketId'] ?? '').toString();
  }

  static Future<List<SupportTicketSummary>> myTickets() async {
    final res = await HttpsCallable('supportMyTickets').call<Map<String, dynamic>>();
    final items = res.data['items'];
    if (items is! List) return const <SupportTicketSummary>[];
    return items.whereType<Map>().map((m) => SupportTicketSummary.fromMap(Map<String, dynamic>.from(m))).toList();
  }

  static Future<SupportTicketThread> ticketMessages(String ticketId) async {
    final res = await HttpsCallable('supportTicketMessages').call<Map<String, dynamic>>({'ticketId': ticketId});
    final data = Map<String, dynamic>.from(res.data);
    final ticket = data['ticket'] is Map ? Map<String, dynamic>.from(data['ticket'] as Map) : const <String, dynamic>{};
    final raw = data['messages'];
    final messages = raw is List
        ? raw.whereType<Map>().map((m) => SupportTicketMessage.fromMap(Map<String, dynamic>.from(m))).toList()
        : const <SupportTicketMessage>[];
    return SupportTicketThread(
      id: (ticket['id'] ?? ticketId).toString(),
      status: (ticket['status'] ?? 'open').toString(),
      statusLabel: (ticket['statusLabel'] ?? '').toString(),
      subject: (ticket['subject'] ?? '').toString(),
      channel: (ticket['channel'] ?? 'web').toString(),
      rating: ticket['rating'] is num ? ticket['rating'] as num : null,
      messages: messages,
    );
  }

  static Future<String> sendMessage(String text) async {
    final res = await HttpsCallable('supportSendMessage').call<Map<String, dynamic>>({'text': text});
    return (res.data['ticketId'] ?? '').toString();
  }

  static Future<int> rateTicket(String ticketId, int stars, {String comment = ''}) async {
    final res = await HttpsCallable('supportRateTicket').call<Map<String, dynamic>>({
      'ticketId': ticketId,
      'stars': stars,
      if (comment.trim().isNotEmpty) 'comment': comment.trim(),
    });
    final v = res.data['stars'];
    return v is num ? v.toInt() : stars;
  }
}
