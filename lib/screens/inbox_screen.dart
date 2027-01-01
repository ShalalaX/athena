import 'package:flutter/material.dart';

import '../models/reddit_models.dart';
import '../services/app_state.dart';
import '../widgets/reddit_markdown_view.dart';
import 'post_detail_screen.dart';
import 'spoof_client_setup_screen.dart';
import 'user_profile_screen.dart';

class InboxScreen extends StatefulWidget {
  final AppState appState;

  const InboxScreen({super.key, required this.appState});

  @override
  State<InboxScreen> createState() => _InboxScreenState();
}

class _InboxScreenState extends State<InboxScreen> {
  String _filter = 'inbox';
  List<RedditMessage> _messages = [];
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (widget.appState.activeSession == null) return;
    setState(() => _loading = true);
    try {
      final list = await widget.appState.api.fetchInbox(
        filter: _filter,
        config: widget.appState.spoofConfig,
        session: widget.appState.activeSession,
        onRefreshSession: widget.appState.refreshActiveSession,
      );
      if (!mounted) return;
      setState(() {
        _messages = list;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.appState.palette;
    final session = widget.appState.activeSession;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Inbox'),
        actions: [
          if (session != null)
            IconButton(
              tooltip: 'Mark all read',
              icon: const Icon(Icons.done_all_rounded),
              onPressed: () async {
                await widget.appState.api.markAllInboxRead(
                  config: widget.appState.spoofConfig,
                  session: session,
                  onRefreshSession: widget.appState.refreshActiveSession,
                );
                _load();
              },
            ),
        ],
      ),
      body: session == null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.mail_outline_rounded,
                        size: 48, color: palette.mutedText),
                    const SizedBox(height: 12),
                    Text(
                      'Sign in via Spoof Client to view replies, mentions, and messages.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: palette.mutedText),
                    ),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => SpoofClientSetupScreen(
                            appState: widget.appState,
                            isStandaloneSettings: true,
                          ),
                        ),
                      ),
                      child: const Text('Configure Spoof Client'),
                    ),
                  ],
                ),
              ),
            )
          : Column(
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: Row(
                    children: [
                      for (final entry in const [
                        ('inbox', 'All'),
                        ('unread', 'Unread'),
                        ('comments', 'Replies'),
                        ('mentions', 'Mentions'),
                        ('messages', 'Messages'),
                      ])
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text(entry.$2),
                            selected: _filter == entry.$1,
                            onSelected: (_) {
                              setState(() => _filter = entry.$1);
                              _load();
                            },
                          ),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: _loading && _messages.isEmpty
                      ? const Center(child: CircularProgressIndicator())
                      : RefreshIndicator(
                          onRefresh: _load,
                          child: _messages.isEmpty
                              ? ListView(
                                  children: [
                                    const SizedBox(height: 120),
                                    Center(
                                      child: Text(
                                        'Inbox is clear',
                                        style:
                                            TextStyle(color: palette.mutedText),
                                      ),
                                    ),
                                  ],
                                )
                              : ListView.separated(
                                  padding: EdgeInsets.only(
                                    bottom: widget.appState.liquidGlassNav
                                        ? 104
                                        : 24,
                                  ),
                                  itemCount: _messages.length,
                                  separatorBuilder: (_, _) =>
                                      const Divider(height: 1),
                                  itemBuilder: (_, i) {
                                    final msg = _messages[i];
                                    return InkWell(
                                      onTap: msg.context != null &&
                                              msg.context!.isNotEmpty
                                          ? () => Navigator.of(context).push(
                                                MaterialPageRoute(
                                                  builder: (_) =>
                                                      PostDetailScreen(
                                                    appState: widget.appState,
                                                    permalink: msg.context!,
                                                  ),
                                                ),
                                              )
                                          : null,
                                      child: Container(
                                        color: msg.isNew
                                            ? palette.accent
                                                .withValues(alpha: 0.08)
                                            : palette.card,
                                        padding: const EdgeInsets.all(14),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                GestureDetector(
                                                  onTap: msg.author != 'reddit' &&
                                                          msg.author != '[deleted]'
                                                      ? () => Navigator.of(context)
                                                          .push(
                                                            MaterialPageRoute(
                                                              builder: (_) =>
                                                                  UserProfileScreen(
                                                                appState:
                                                                    widget.appState,
                                                                username:
                                                                    msg.author,
                                                              ),
                                                            ),
                                                          )
                                                      : null,
                                                  child: Text(
                                                    'u/${msg.author}',
                                                    style: TextStyle(
                                                      color: palette.accent,
                                                      fontWeight: FontWeight.w700,
                                                      fontSize: 13,
                                                    ),
                                                  ),
                                                ),
                                                if (msg.subreddit != null) ...[
                                                  Text(
                                                    ' in r/${msg.subreddit}',
                                                    style: TextStyle(
                                                      color: palette.mutedText,
                                                      fontSize: 12.5,
                                                    ),
                                                  ),
                                                ],
                                                const Spacer(),
                                                if (msg.isNew)
                                                  Container(
                                                    width: 8,
                                                    height: 8,
                                                    decoration: BoxDecoration(
                                                      color: palette.accent,
                                                      shape: BoxShape.circle,
                                                    ),
                                                  ),
                                              ],
                                            ),
                                            if (msg.subject.isNotEmpty) ...[
                                              const SizedBox(height: 4),
                                              Text(
                                                msg.subject,
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.w700,
                                                  fontSize: 14,
                                                ),
                                              ),
                                            ],
                                            const SizedBox(height: 6),
                                            RedditMarkdownView(
                                              text: msg.body,
                                              appState: widget.appState,
                                            ),
                                          ],
                                        ),
                                      ),
                                    );
                                  },
                                ),
                        ),
                ),
              ],
            ),
    );
  }
}
