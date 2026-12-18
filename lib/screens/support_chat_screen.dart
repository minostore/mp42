import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../services/api_functions.dart';
import '../services/support_chat_service.dart';
import '../theme/app_theme.dart';

/// خدمة العملاء داخل التطبيق: شات مع نفس بوت الواتساب على السيرفر (supportBotAsk)،
/// والتحويل لموظف آخر حل — بيظهر كزرار لما البوت ميعرفش الإجابة، أو فورًا لو العميل طلب موظف.
class SupportChatScreen extends StatefulWidget {
  const SupportChatScreen({super.key});

  @override
  State<SupportChatScreen> createState() => _SupportChatScreenState();
}

class _Msg {
  final bool fromUser;
  final String text;
  final List<SupportStep> steps;
  final List<String> suggestions;
  final bool offerHandoff;
  final bool isError;
  const _Msg({
    required this.fromUser,
    required this.text,
    this.steps = const <SupportStep>[],
    this.suggestions = const <String>[],
    this.offerHandoff = false,
    this.isError = false,
  });
}

class _SupportChatScreenState extends State<SupportChatScreen> {
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final List<_Msg> _messages = <_Msg>[
    const _Msg(
      fromUser: false,
      text: 'أهلًا بك في خدمة عملاء فهمت. اكتب سؤالك وأنا هجاوبك من نفس إجابات بوت الواتساب. لو محتاج موظف، قول «عايز أكلم موظف».',
    ),
  ];
  bool _busy = false;
  String _lastQuestion = '';

  // وضع التذكرة (بعد التحويل لخدمة العملاء)
  String? _ticketId;
  SupportTicketThread? _thread;
  bool _loadingThread = false;

  @override
  void initState() {
    super.initState();
    _scrollToEnd();
  }

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
    });
  }

  String _errorText(Object e) {
    if (e is FirebaseFunctionsException) {
      final msg = (e.message ?? '').trim();
      if (e.code == 'resource-exhausted') return msg.isEmpty ? 'بعت أسئلة كتير في وقت قصير. استنى شوية وجرب تاني.' : msg;
      if (msg.isNotEmpty) return msg;
    }
    return 'تعذر إرسال الرسالة. جرب تاني.';
  }

  Future<void> _send(String raw) async {
    final text = raw.trim();
    if (text.isEmpty || _busy) return;
    _input.clear();
    setState(() {
      _busy = true;
      _lastQuestion = text;
      _messages.add(_Msg(fromUser: true, text: text));
    });
    _scrollToEnd();
    try {
      if (_ticketId != null) {
        await SupportChatService.sendMessage(text);
        await _loadThread(_ticketId!);
      } else {
        final answer = await SupportChatService.ask(text);
        if (!mounted) return;
        setState(() {
          _messages.add(_Msg(
            fromUser: false,
            text: answer.answer.isEmpty ? 'معلش، مفهمتش السؤال. جرب تصيغه بشكل تاني.' : answer.answer,
            steps: answer.steps,
            suggestions: answer.suggestions,
            offerHandoff: answer.offersHandoff,
          ));
        });
        if (answer.wantsHandoff) {
          await _handoff(reason: 'user_requested', text: text);
        }
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _messages.add(_Msg(fromUser: false, text: _errorText(e), isError: true)));
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        _scrollToEnd();
      }
    }
  }

  Future<void> _handoff({required String reason, String? text}) async {
    setState(() => _busy = true);
    try {
      final id = await SupportChatService.handoff(text ?? _lastQuestion, reason: reason);
      if (!mounted) return;
      setState(() {
        _messages.add(const _Msg(fromUser: false, text: 'تم تحويلك لخدمة العملاء. اكتب رسالتك هنا وهتوصل للفريق، وهتلاقي الرد في نفس الشات.'));
        _ticketId = id.isEmpty ? null : id;
      });
      if (id.isNotEmpty) await _loadThread(id);
    } catch (e) {
      if (!mounted) return;
      setState(() => _messages.add(_Msg(fromUser: false, text: _errorText(e), isError: true)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _loadThread(String id) async {
    setState(() => _loadingThread = true);
    try {
      final t = await SupportChatService.ticketMessages(id);
      if (!mounted) return;
      setState(() {
        _thread = t;
        _ticketId = t.id.isEmpty ? id : t.id;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _messages.add(_Msg(fromUser: false, text: _errorText(e), isError: true)));
    } finally {
      if (mounted) setState(() => _loadingThread = false);
      _scrollToEnd();
    }
  }

  Future<void> _openTickets() async {
    List<SupportTicketSummary> tickets;
    try {
      tickets = await SupportChatService.myTickets();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_errorText(e))));
      return;
    }
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('تذاكري', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            const SizedBox(height: 10),
            if (tickets.isEmpty)
              const Padding(padding: EdgeInsets.symmetric(vertical: 24), child: Text('مفيش تذاكر لسه.'))
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: tickets.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final t = tickets[i];
                    return ListTile(
                      title: Text(t.subject.isEmpty ? 'تذكرة دعم' : t.subject, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text('${t.statusLabel.isEmpty ? t.status : t.statusLabel} · ${t.channel == 'whatsapp' ? 'واتساب' : 'التطبيق'}', style: const TextStyle(fontSize: 12)),
                      trailing: const Icon(Icons.chevron_left),
                      onTap: () {
                        Navigator.pop(ctx);
                        setState(() => _ticketId = t.id);
                        _loadThread(t.id);
                      },
                    );
                  },
                ),
              ),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final thread = _thread;
    final inTicket = _ticketId != null;
    return Scaffold(
      appBar: AppBar(
        title: const Text('خدمة العملاء'),
        actions: [
          if (inTicket)
            IconButton(
              tooltip: 'رجوع للشات',
              onPressed: () => setState(() {
                _ticketId = null;
                _thread = null;
              }),
              icon: const Icon(Icons.chat_bubble_outline),
            ),
          IconButton(tooltip: 'تذاكري', onPressed: _openTickets, icon: const Icon(Icons.confirmation_number_outlined)),
        ],
      ),
      body: Column(children: [
        if (inTicket) _ticketHeader(thread),
        Expanded(
          child: inTicket && thread != null
              ? ListView.builder(
                  controller: _scroll,
                  padding: const EdgeInsets.all(16),
                  itemCount: thread.messages.length,
                  itemBuilder: (_, i) {
                    final m = thread.messages[i];
                    return _bubble(_Msg(fromUser: !m.isAdmin, text: m.text));
                  },
                )
              : ListView(
                  controller: _scroll,
                  padding: const EdgeInsets.all(16),
                  children: [
                    ..._messages.map(_bubble),
                    if (_busy) const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)))),
                  ],
                ),
        ),
        if (inTicket && thread != null && thread.status == 'closed' && (thread.rating == null)) _ratingBar(thread),
        _inputBar(),
      ]),
    );
  }

  Widget _ticketHeader(SupportTicketThread? thread) {
    final status = thread?.statusLabel.isNotEmpty == true ? thread!.statusLabel : (thread?.status ?? 'open');
    return Container(
      width: double.infinity,
      color: AppColors.primaryLight,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(children: [
        const Icon(Icons.support_agent, size: 18, color: AppColors.primaryDark),
        const SizedBox(width: 8),
        Expanded(child: Text('تذكرة رقم ${_ticketId ?? ''} · $status', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.primaryDark))),
        if (_loadingThread) const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
      ]),
    );
  }

  Widget _bubble(_Msg m) {
    final bg = m.fromUser ? AppColors.primary : (m.isError ? AppColors.accentLight : AppColors.white);
    final fg = m.fromUser ? AppColors.white : AppColors.ink;
    return Align(
      alignment: m.fromUser ? Alignment.centerLeft : Alignment.centerRight,
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.82),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(m.text, style: TextStyle(color: fg, height: 1.7, fontSize: 13.5)),
          for (final s in m.steps) ...[
            const SizedBox(height: 6),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('•  ', style: TextStyle(color: fg, height: 1.7)),
              Expanded(child: Text(s.text, style: TextStyle(color: fg, height: 1.7, fontSize: 13))),
            ]),
            if (s.imageUrl.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: CachedNetworkImage(imageUrl: s.imageUrl, height: 140, fit: BoxFit.cover, errorWidget: (_, __, ___) => const SizedBox.shrink()),
                ),
              ),
          ],
          if (m.suggestions.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final s in m.suggestions.take(5))
                ActionChip(
                  label: Text(s, style: const TextStyle(fontSize: 12)),
                  onPressed: _busy ? null : () => _send(s),
                ),
            ]),
          ],
          if (m.offerHandoff) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: _busy ? null : () => _handoff(reason: 'bot_offered'),
              icon: const Icon(Icons.support_agent, size: 18),
              label: const Text('التحدث مع موظف'),
            ),
          ],
        ]),
      ),
    );
  }

  Widget _ratingBar(SupportTicketThread thread) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: AppColors.paperDim,
      child: Row(children: [
        const Text('قيّم الخدمة:', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
        const SizedBox(width: 8),
        for (var i = 1; i <= 5; i++)
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: '$i نجوم',
            onPressed: () async {
              try {
                await SupportChatService.rateTicket(thread.id, i);
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('شكرًا لتقييمك.')));
                await _loadThread(thread.id);
              } catch (e) {
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_errorText(e))));
              }
            },
            icon: const Icon(Icons.star_border, size: 20, color: AppColors.accent),
          ),
      ]),
    );
  }

  Widget _inputBar() {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        child: Row(children: [
          Expanded(
            child: TextField(
              controller: _input,
              enabled: !_busy,
              textInputAction: TextInputAction.send,
              onSubmitted: _send,
              minLines: 1,
              maxLines: 4,
              decoration: const InputDecoration(hintText: 'اكتب رسالتك…'),
            ),
          ),
          const SizedBox(width: 8),
          IconButton.filled(
            onPressed: _busy ? null : () => _send(_input.text),
            icon: const Icon(Icons.send),
            tooltip: 'إرسال',
          ),
        ]),
      ),
    );
  }
}
