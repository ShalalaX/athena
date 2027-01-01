import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../screens/in_app_browser_screen.dart';
import '../services/app_state.dart';
import '../services/morphe_patch_services.dart';
import '../services/ublock_engine.dart';

/// Link context menu featuring:
/// - Athena In-App Browser (with uBlock Shield)
/// - Default system browser
/// - Morphe `Add archive links to context menu` (Wayback Machine & Archive.is)
Future<void> showArchiveLinkContextMenu({
  required BuildContext context,
  required AppState appState,
  required String url,
  String? title,
  VoidCallback? onOpenInApp,
}) async {
  final palette = appState.palette;
  final showArchive = appState.morphe.archiveLinksInContextMenu;
  final cleanUrl = appState.ublockStripTrackingParams
      ? UBlockEngine.stripTrackingParams(url)
      : url;

  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: palette.card,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 8),
          Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: palette.separator,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          ListTile(
            title: Text(
              title ?? 'Link options',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              cleanUrl,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: palette.mutedText, fontSize: 12),
            ),
          ),
          const Divider(),
          if (onOpenInApp != null)
            ListTile(
              leading: Icon(Icons.forum_outlined, color: palette.accent),
              title: const Text('Open thread in Athena'),
              onTap: () {
                Navigator.of(ctx).pop();
                onOpenInApp();
              },
            ),
          ListTile(
            leading: const Icon(Icons.shield_rounded, color: Color(0xFF34C759)),
            title: const Text('Open in Athena Browser (uBlock Shield)'),
            onTap: () {
              Navigator.of(ctx).pop();
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => InAppBrowserScreen(
                    appState: appState,
                    initialUrl: cleanUrl,
                    initialTitle: title,
                  ),
                ),
              );
            },
          ),
          ListTile(
            leading: Icon(Icons.open_in_browser_rounded, color: palette.accent),
            title: const Text('Open in default browser'),
            onTap: () {
              Navigator.of(ctx).pop();
              launchUrl(
                Uri.parse(cleanUrl),
                mode: LaunchMode.externalApplication,
              );
            },
          ),
          if (showArchive) ...[
            ListTile(
              leading: Icon(Icons.history_edu_rounded, color: palette.accent),
              title: const Text('Open with Wayback Machine'),
              subtitle: const Text('web.archive.org'),
              onTap: () {
                Navigator.of(ctx).pop();
                final target = WaybackMachineService.waybackPageUrl(cleanUrl);
                if (appState.useInAppBrowser) {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => InAppBrowserScreen(
                        appState: appState,
                        initialUrl: target,
                        initialTitle: 'Wayback Machine',
                      ),
                    ),
                  );
                } else {
                  launchUrl(
                    Uri.parse(target),
                    mode: LaunchMode.externalApplication,
                  );
                }
              },
            ),
            ListTile(
              leading: Icon(Icons.archive_outlined, color: palette.accent),
              title: const Text('Open with Archive.is'),
              subtitle: const Text('archive.is'),
              onTap: () {
                Navigator.of(ctx).pop();
                final target = WaybackMachineService.archiveIsUrl(cleanUrl);
                if (appState.useInAppBrowser) {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => InAppBrowserScreen(
                        appState: appState,
                        initialUrl: target,
                        initialTitle: 'Archive.is',
                      ),
                    ),
                  );
                } else {
                  launchUrl(
                    Uri.parse(target),
                    mode: LaunchMode.externalApplication,
                  );
                }
              },
            ),
          ],
          ListTile(
            leading: Icon(Icons.copy_rounded, color: palette.mutedText),
            title: const Text('Copy clean link'),
            onTap: () {
              Clipboard.setData(ClipboardData(text: cleanUrl));
              Navigator.of(ctx).pop();
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Link copied to clipboard')),
              );
            },
          ),
          ListTile(
            leading: Icon(Icons.share_rounded, color: palette.mutedText),
            title: const Text('Share'),
            onTap: () {
              Navigator.of(ctx).pop();
              Share.share(cleanUrl);
            },
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
}
