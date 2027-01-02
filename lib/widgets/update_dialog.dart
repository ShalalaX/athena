import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/app_state.dart';
import '../services/update_checker_service.dart';

/// Prompts the user when a newer Athena release is detected on GitHub,
/// showing release notes and offering a 1-tap APK download, "View on GitHub",
/// "Skip Version", or "Later".
Future<void> showAthenaUpdateDialog({
  required BuildContext context,
  required AppState appState,
  required AthenaReleaseInfo release,
}) async {
  final palette = appState.palette;
  final sizeLabel = release.formattedSize.isNotEmpty
      ? ' • ${release.formattedSize}'
      : '';

  // Clean lightweight markdown formatting for concise display in the dialog
  final notesText = release.releaseNotes.isEmpty
      ? 'A new version of Athena is available on GitHub.'
      : release.releaseNotes;

  Future<void> launchExternal(String url) async {
    if (!UpdateCheckerService.isTrustedReleaseUrl(url)) return;
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    final launched = await launchUrl(
      uri,
      mode: LaunchMode.externalApplication,
    );
    if (!launched && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open download link.')),
      );
    }
  }

  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
      contentPadding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
      title: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Image.asset(
              'assets/icon/athena_icon.png',
              width: 40,
              height: 40,
              filterQuality: FilterQuality.none,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Update Available',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: palette.text,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'v${UpdateCheckerService.currentVersion} → ${release.tagName}$sizeLabel',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: palette.accent,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 280),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: palette.elevated.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: palette.separator.withValues(alpha: 0.5),
                    width: 0.6,
                  ),
                ),
                child: SelectableText(
                  notesText,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.45,
                    color: palette.text,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: () {
                    Navigator.of(ctx).pop();
                    launchExternal(release.htmlUrl);
                  },
                  icon: const Icon(Icons.open_in_new_rounded, size: 15),
                  label: const Text(
                    'View release on GitHub',
                    style: TextStyle(fontSize: 12.5),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () async {
            await appState.setSkippedUpdateVersion(release.version);
            if (ctx.mounted) Navigator.of(ctx).pop();
          },
          child: Text(
            'Skip',
            style: TextStyle(color: palette.mutedText),
          ),
        ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('Later'),
        ),
        FilledButton.icon(
          onPressed: () {
            Navigator.of(ctx).pop();
            launchExternal(
              release.apkDownloadUrl ?? UpdateCheckerService.fallbackApkUrl,
            );
          },
          icon: const Icon(Icons.download_rounded, size: 18),
          label: const Text('Update Now'),
        ),
      ],
    ),
  );
}
