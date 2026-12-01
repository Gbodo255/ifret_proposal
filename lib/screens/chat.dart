import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../api/backend.dart' show ApiException, MessageDto, MessageKind;
import '../data/store.dart';
import '../routes.dart';
import '../services/device.dart';
import '../theme/tokens.dart';
import '../widgets/brand.dart';
import '../widgets/extras.dart';
import '../widgets/forms.dart';
import '../widgets/ui.dart';

// Messagerie : conversations d'exemple en démonstration, conversations du serveur en mode réel
// (assistance ILT et chat de mission, pages de messages, photos, accusés de lecture, temps réel).

/// Conversations d'un rôle, filtrées par la recherche, en cours d'abord.
class ConversationList extends StatelessWidget {
  const ConversationList(this.role, {super.key, this.query = ''});
  final Role role;
  final String query;

  @override
  Widget build(BuildContext context) {
    if (context.store.live) return _LiveConversationList(query: query);
    final q = query.trim().toLowerCase();
    final all = context.store.conversations.where((c) => c.role == role && (q.isEmpty || '${c.name} ${c.subtitle} ${c.last?.text}'.toLowerCase().contains(q))).toList();
    if (all.isEmpty) return EmptyCard(LucideIcons.messageCircle, 'Aucune conversation', q.isEmpty ? 'Tes échanges apparaîtront ici.' : 'Rien ne correspond à « $query ».');
    Widget group(String label, List<Conversation> items) => Labeled(
          label,
          child: Grp([
            for (final c in items)
              SetRow(
                leading: Avatar(c.name, verified: c.verified),
                title: c.name,
                subtitle: c.subtitle,
                subtitle2: c.typing ? 'En train d’écrire…' : c.last?.text,
                roomy: true,
                trailing: TimeDot(c.last?.time ?? '', count: c.unread > 0 ? c.unread : null),
                onTap: () => context.go(R.chat, args: c.id),
              ),
          ]),
        );
    final active = all.where((c) => c.active).toList(), others = all.where((c) => !c.active).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        if (active.isNotEmpty) group(role == Role.chargeur ? 'Course en cours' : 'Mission en cours', active),
        if (others.isNotEmpty) group('Autres conversations', others),
      ],
    );
  }
}

/// Conversation : messages, réponses rapides, photo jointe, appel.
class ChatScreen extends StatelessWidget {
  const ChatScreen({super.key, this.conversationId});
  final String? conversationId;

  static const _quick = ['Tu es où ?', 'D’accord, merci', 'Appelle-moi'];

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final store = context.store;
    if (store.live) return _LiveChatScreen(conversationId: conversationId ?? '');
    final chat = store.conversation(conversationId);
    // Ouvrir la conversation la marque comme lue, une fois l'écran dessiné.
    if (chat.unread > 0) WidgetsBinding.instance.addPostFrameCallback((_) => store.read(chat));
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: kContentMax),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  height: 64,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
                  child: Row(
                    spacing: 10,
                    children: [
                      IconBtn(LucideIcons.arrowLeft, label: 'Retour', onTap: () => Navigator.maybePop(context)),
                      Avatar(chat.name, size: 32, verified: chat.verified),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(chat.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Ts.b),
                            Lab(chat.typing ? 'En train d’écrire…' : chat.subtitle, maxLines: 1),
                          ],
                        ),
                      ),
                      IconBtn(LucideIcons.phone, label: 'Appeler ${chat.name}', tone: IbTone.outline, onTap: () => callNumber(context, chat.phone)),
                    ],
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    reverse: true,
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 10,
                      children: [
                        for (final line in chat.lines)
                          if (line.me == null)
                            Sys(line.text)
                          else if (line.photo != null)
                            _PhotoBubble(line)
                          else
                            Msg(line.text, line.time, me: line.me!),
                        if (chat.typing) const Align(alignment: Alignment.centerLeft, child: _Typing()),
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [for (final text in _quick) Tag(text, tone: Tone.outline, height: 32, onTap: () => store.send(chat, text))],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                ChatInput(
                  onSend: (text) => store.send(chat, text),
                  onAttach: () async {
                    final path = await pickPhoto(context);
                    if (path != null) store.send(chat, 'Photo', photo: path);
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PhotoBubble extends StatelessWidget {
  const _PhotoBubble(this.line);
  final ChatLine line;

  @override
  Widget build(BuildContext context) => Align(
        alignment: line.me! ? Alignment.centerRight : Alignment.centerLeft,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          spacing: 2,
          children: [
            Container(
              width: 180,
              height: 180,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(color: context.c.fill, borderRadius: BorderRadius.circular(kRadius)),
              child: photoImage(line.photo!),
            ),
            Lab(line.time),
          ],
        ),
      );
}

/// Trois points qui battent pendant que l'autre personne écrit.
class _Typing extends StatelessWidget {
  const _Typing();

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'En train d’écrire',
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(color: context.c.fill, borderRadius: BorderRadius.circular(kRadius)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 4,
            children: [
              for (var i = 0; i < 3; i++)
                Loop(
                  duration: const Duration(milliseconds: 1000),
                  phase: i * .18,
                  builder: (context, t, child) => Opacity(opacity: .3 + .7 * (1 - (2 * t - 1).abs()), child: child),
                  child: Container(width: 7, height: 7, decoration: BoxDecoration(color: context.c.muted, shape: BoxShape.circle)),
                ),
            ],
          ),
        ),
      );
}

// ───────────── Mode serveur ─────────────

/// Conversations du serveur : chat de la course en cours d'abord, puis assistance et chats terminés.
class _LiveConversationList extends StatefulWidget {
  const _LiveConversationList({this.query = ''});
  final String query;

  @override
  State<_LiveConversationList> createState() => _LiveConversationListState();
}

class _LiveConversationListState extends State<_LiveConversationList> {
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    if (!mounted) return;
    try {
      await context.store.loadConversations();
      if (mounted && _error != null) setState(() => _error = null);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.userMessage);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final q = widget.query.trim().toLowerCase();
    if (!store.comms.conversationsLoaded && store.comms.threads.isEmpty) {
      return _error == null ? const SkeletonList() : EmptyCard(LucideIcons.wifiOff, 'Conversations indisponibles', _error!);
    }
    String preview(ChatThread t) => t.last == null ? 'Aucun message pour l’instant' : store.messagePreview(t.last!);
    final all = store.chatThreads.where((t) => q.isEmpty || '${store.threadName(t)} ${store.threadSubtitle(t)} ${preview(t)}'.toLowerCase().contains(q)).toList();
    if (all.isEmpty) {
      return EmptyCard(LucideIcons.messageCircle, 'Aucune conversation', q.isEmpty ? 'Tes échanges apparaîtront ici.' : 'Rien ne correspond à « ${widget.query} ».');
    }
    Widget group(String label, List<ChatThread> items) => Labeled(
          label,
          child: Grp([
            for (final t in items)
              SetRow(
                leading: Avatar(store.threadName(t), verified: !t.isSupport),
                title: store.threadName(t),
                subtitle: store.threadSubtitle(t),
                subtitle2: preview(t),
                roomy: true,
                trailing: TimeDot(t.lastAt == null ? '' : shortTime(t.lastAt!), count: t.unread > 0 ? t.unread : null),
                onTap: () => context.go(R.chat, args: t.id),
              ),
          ]),
        );
    final active = all.where((t) => !t.isSupport && !t.closed).toList(), others = all.where((t) => t.isSupport || t.closed).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        if (active.isNotEmpty) group(store.role == Role.chargeur ? 'Course en cours' : 'Mission en cours', active),
        if (others.isNotEmpty) group('Autres conversations', others),
      ],
    );
  }
}

/// Conversation du serveur : messages par pages (les plus anciens en remontant), texte et photo,
/// « Lu » sous mon dernier message lu, nouveaux messages en temps réel.
class _LiveChatScreen extends StatefulWidget {
  const _LiveChatScreen({required this.conversationId});
  final String conversationId;

  @override
  State<_LiveChatScreen> createState() => _LiveChatScreenState();
}

class _LiveChatScreenState extends State<_LiveChatScreen> {
  static const _quick = ['Tu es où ?', 'D’accord, merci', 'Appelle-moi'];

  late AppStore _store;
  final _scroll = ScrollController();
  String? _error;

  String get _id => widget.conversationId;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _store = context.store;
  }

  @override
  void dispose() {
    if (_store.comms.openConversation == _id) _store.comms.openConversation = null;
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    _store.comms.openConversation = _id;
    try {
      if (_store.comms.thread(_id) == null) await _store.loadConversations();
      if (_store.comms.thread(_id) == null) {
        if (mounted) setState(() => _error = 'Cette conversation n’existe plus.');
        return;
      }
      await _store.loadMessages(_id);
      await _store.readConversation(_id);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.userMessage);
    }
  }

  /// La liste est inversée : le haut (messages anciens) est au bout du défilement.
  void _onScroll() {
    final p = _scroll.position;
    if (p.pixels >= p.maxScrollExtent - 80) _older();
  }

  Future<void> _older() async {
    try {
      await _store.loadMessages(_id, older: true);
    } on ApiException catch (e) {
      if (mounted) toast(context, e.userMessage);
    }
  }

  Future<void> _send(Future<void> Function() action) async {
    try {
      await action();
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.status == 409) {
        toast(context, 'Cette conversation est fermée : tu ne peux plus y écrire.');
        _store.loadConversations().catchError((Object _) {});
      } else {
        toast(context, e.userMessage);
      }
    } catch (_) {
      if (mounted) toast(context, 'Le message n’est pas parti. Réessaie.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final store = context.store;
    final t = store.comms.thread(_id);
    final name = t == null ? 'Conversation' : store.threadName(t);
    final mine = t == null ? const <MessageDto>[] : t.messages.where((m) => m.isMine(store.comms.userId)).toList();
    // « Lu » sous mon dernier message lu par l'autre partie.
    final readAt = t?.othersReadAt;
    final lastRead = readAt == null ? null : mine.where((m) => !m.createdAt.isAfter(readAt)).lastOrNull?.id;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: kContentMax),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  height: 64,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
                  child: Row(
                    spacing: 10,
                    children: [
                      IconBtn(LucideIcons.arrowLeft, label: 'Retour', onTap: () => Navigator.maybePop(context)),
                      Avatar(name, size: 32, verified: t != null && !t.isSupport),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Ts.b),
                            if (t != null) Lab(store.threadSubtitle(t), maxLines: 1),
                          ],
                        ),
                      ),
                      if (t != null && t.isSupport) IconBtn(LucideIcons.phone, label: 'Appeler l’assistance ILT', tone: IbTone.outline, onTap: () => callNumber(context, kAssistancePhone)),
                    ],
                  ),
                ),
                Expanded(
                  child: t == null || !t.loaded
                      ? Padding(
                          padding: const EdgeInsets.all(16),
                          child: _error == null ? const SkeletonList() : EmptyCard(LucideIcons.wifiOff, 'Conversation indisponible', _error!),
                        )
                      : SingleChildScrollView(
                          controller: _scroll,
                          reverse: true,
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            spacing: 10,
                            children: [
                              if (t.hasOlder)
                                Center(
                                  child: t.loadingOlder
                                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                                      : TextLink('Messages précédents', onTap: _older),
                                ),
                              if (t.messages.isEmpty && t.pending.isEmpty)
                                Sys(t.isSupport ? 'Écris ta question : l’équipe ILT te répond ici.' : 'Écris ton premier message.'),
                              for (final m in t.messages)
                                if (m.kind == MessageKind.system)
                                  Sys('${m.body ?? ''} · ${_hhmm(m.createdAt)}')
                                else if (m.kind == MessageKind.photo)
                                  _LivePhotoBubble(url: m.photoUrl, meta: _meta(m, lastRead), me: m.isMine(store.comms.userId))
                                else
                                  Msg(m.body ?? '', _meta(m, lastRead), me: m.isMine(store.comms.userId)),
                              for (final p in t.pending)
                                if (p.photoPath != null) _LivePhotoBubble(path: p.photoPath, meta: 'Envoi…', me: true) else Msg(p.body ?? '', 'Envoi…', me: true),
                              if (!t.isSupport && !t.closed)
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: [for (final text in _quick) Tag(text, tone: Tone.outline, height: 32, onTap: () => _send(() => store.sendChatText(_id, text)))],
                                  ),
                                ),
                            ],
                          ),
                        ),
                ),
                if (t != null && t.closed)
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(color: c.surface, border: Border(top: BorderSide(color: c.line))),
                    child: const Lab('Conversation fermée 48 h après la livraison. Pour toute question, écris à l’assistance ILT.', align: TextAlign.center),
                  )
                else if (t != null && t.loaded)
                  ChatInput(
                    onSend: (text) => _send(() => store.sendChatText(_id, text)),
                    onAttach: () async {
                      final path = await pickPhoto(context);
                      if (path != null) await _send(() => store.sendChatPhoto(_id, path));
                    },
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _meta(MessageDto m, String? lastRead) {
    final time = _hhmm(m.createdAt);
    final author = context.store.comms.thread(_id)?.isSupport == true && m.senderType == 'SUPPORT' && (m.senderName ?? '').isNotEmpty ? '${m.senderName} · ' : '';
    return m.id == lastRead ? '$time · Lu' : '$author$time';
  }
}

String _hhmm(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

/// Photo d'un message du serveur ([url], lien signé) ou en cours d'envoi ([path], fichier local).
class _LivePhotoBubble extends StatelessWidget {
  const _LivePhotoBubble({this.url, this.path, required this.meta, required this.me});
  final String? url;
  final String? path;
  final String meta;
  final bool me;

  @override
  Widget build(BuildContext context) {
    final placeholder = Center(child: Icon(LucideIcons.image, color: context.c.muted));
    return Align(
      alignment: me ? Alignment.centerRight : Alignment.centerLeft,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        spacing: 2,
        children: [
          Semantics(
            label: 'Photo',
            image: true,
            child: Container(
              width: 180,
              height: 180,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(color: context.c.fill, borderRadius: BorderRadius.circular(kRadius)),
              child: path != null
                  ? photoImage(path!)
                  : url == null || url!.isEmpty
                      ? placeholder
                      : Image.network(url!, fit: BoxFit.cover, cacheWidth: 400, errorBuilder: (_, _, _) => placeholder),
            ),
          ),
          Lab(meta),
        ],
      ),
    );
  }
}
