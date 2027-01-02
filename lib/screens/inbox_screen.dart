import 'package:flutter/material.dart';

import '../models/reddit_models.dart';
import '../services/app_state.dart';
import '../widgets/ios_grouped_section.dart';
import '../widgets/reddit_markdown_view.dart';
import 'post_detail_screen.dart';
import 'spoof_client_setup_screen.dart';
import 'user_profile_screen.dart';

/// iOS-style Inbox tab with top-left mark-all-read action, sliding segmented
/// filter bar (All · Unread · Replies · Mentions · Messages), and crisp unread
/// indicator dots.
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
  String? _loadedUsername;

  @override
  void initState() {
    super.initState();
    _loadedUsername = widget.appState.activeSession?.username;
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

  String _relativeTime(DateTime utc) {
    final diff = DateTime.now().toUtc().difference(utc);
    if (diff.inMinutes < 1) return 'now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m';
    if (diff.inHours < 24) return '${diff.inHours}h';
    if (diff.inDays < 30) return '${diff.inDays}d';
    return '${(diff.inDays / 30).floor()}mo';
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.appState,
      builder: (_, _) {
        final palette = widget.appState.palette;
        final session = widget.appState.activeSession;
        final currentUsername = session?.username;
        if (currentUsername != _loadedUsername) {
          _loadedUsername = currentUsername;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            if (currentUsername == null) {
              setState(() => _messages = []);
            } else {
              _load();
            }
          });
        }

        return Scaffold(
          appBar: AppBar(
            centerTitle: true,
            leading: session != null
                ? IconButton(
                    tooltip: 'Mark all read',
                    icon: Icon(Icons.done_all_rounded, color: palette.accent),
                    onPressed: () async {
                      try {
                        await widget.appState.api.markAllInboxRead(
                          config: widget.appState.spoofConfig,
                          session: session,
                          onRefreshSession: widget.appState.refreshActiveSession,
                        );
                        if (mounted) _load();
                      } catch (e) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context)
                              .showSnackBar(SnackBar(content: Text('$e')));
                        }
                      }
                    },
                  )
                : null,
        title: const Text('Inbox'),
        actions: [
          if (session != null)
            IconButton(
              tooltip: 'Refresh inbox',
              icon: const Icon(Icons.refresh_rounded, size: 21),
              onPressed: _load,
            ),
        ],
      ),
      body: session == null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const IosIconBadge(
                      icon: Icons.mail_rounded,
                      color: Color(0xFF0A84FF),
                      size: 56,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Your Reddit Inbox',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: palette.text,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Sign in via Spoof Client to view replies, username mentions, and messages.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: palette.mutedText, height: 1.4),
                    ),
                    const SizedBox(height: 18),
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
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 6, 14, 10),
                  child: IosSegmentedControl<String>(
                    palette: palette,
                    selected: _filter,
                    segments: const [
                      (value: 'inbox', label: 'All'),
                      (value: 'unread', label: 'Unread'),
                      (value: 'comments', label: 'Replies'),
                      (value: 'mentions', label: 'Mentions'),
                      (value: 'messages', label: 'Msgs'),
                    ],
                    onChanged: (next) {
                      setState(() => _filter = next);
                      _load();
                    },
                  ),
                ),
                Divider(
                  height: 0.5,
                  thickness: 0.5,
                  color: palette.separator.withValues(alpha: 0.6),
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
                                      child: Column(
                                        children: [
                                          Icon(
                                            Icons.mark_email_read_outlined,
                                            size: 40,
                                            color: palette.mutedText,
                                          ),
                                          const SizedBox(height: 10),
                                          Text(
                                            'All caught up',
                                            style: TextStyle(
                                              color: palette.mutedText,
                                              fontSize: 15,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                )
                              : ListView.separated(
                                  addAutomaticKeepAlives: false,
                                  padding: EdgeInsets.only(
                                    bottom: widget.appState.liquidGlassNav
                                        ? 104
                                        : 24,
                                  ),
                                  itemCount: _messages.length,
                                  separatorBuilder: (_, _) => Divider(
                                    height: 0.5,
                                    thickness: 0.5,
                                    color: palette.separator
                                        .withValues(alpha: 0.55),
                                  ),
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
                                                .withValues(alpha: 0.07)
                                            : palette.card,
                                        padding: const EdgeInsets.fromLTRB(
                                          14,
                                          12,
                                          14,
                                          12,
                                        ),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                if (msg.isNew)
                                                  Container(
                                                    width: 8,
                                                    height: 8,
                                                    margin:
                                                        const EdgeInsets.only(
                                                      right: 7,
                                                    ),
                                                    decoration: BoxDecoration(
                                                      color: palette.accent,
                                                      shape: BoxShape.circle,
                                                    ),
                                                  ),
                                                GestureDetector(
                                                  onTap: msg.author !=
                                                              'reddit' &&
                                                          msg.author !=
                                                              '[deleted]'
                                                      ? () =>
                                                          Navigator.of(context)
                                                              .push(
                                                            MaterialPageRoute(
                                                              builder: (_) =>
                                                                  UserProfileScreen(
                                                                appState: widget
                                                                    .appState,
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
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      fontSize: 13.5,
                                                    ),
                                                  ),
                                                ),
                                                if (msg.subreddit != null)
                                                  Expanded(
                                                    child: Text(
                                                      ' • r/${msg.subreddit}',
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: TextStyle(
                                                        color:
                                                            palette.mutedText,
                                                        fontSize: 12.5,
                                                      ),
                                                    ),
                                                  )
                                                else
                                                  const Spacer(),
                                                Text(
                                                  _relativeTime(msg.createdUtc),
                                                  style: TextStyle(
                                                    color: palette.mutedText,
                                                    fontSize: 12,
                                                  ),
                                                ),
                                              ],
                                            ),
                                            if (msg.subject.isNotEmpty) ...[
                                              const SizedBox(height: 3),
                                              Text(
                                                msg.subject,
                                                style: TextStyle(
                                                  color: palette.mutedText,
                                                  fontSize: 12.5,
                                                  fontWeight: FontWeight.w600,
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
      },
    );
  }
}
