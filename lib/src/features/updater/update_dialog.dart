import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../shared/theme/arc_icons.dart';
import 'updater_service.dart';

Future<void> showInstalledReleaseNotes(BuildContext context) async {
  final owner = ModalRoute.of(context);
  final notes = await rootBundle.loadString('assets/release/whats_new.md');
  if (!context.mounted || owner?.isCurrent == false) return;
  await showDialog<void>(
    context: context,
    builder: (context) => _NotesDialog(
      title: 'What’s new in this build',
      notes: notes,
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Done'),
        ),
      ],
    ),
  );
}

/// A release's notes are available before the user chooses to download it.
Future<bool> showUpdateDetails(
  BuildContext context,
  GitHubRelease release, {
  GitHubReleaseAsset? apk,
}) async {
  return await showDialog<bool>(
        context: context,
        builder: (context) => _NotesDialog(
          title: apk == null
              ? 'Update Available'
              : 'What’s new in ${release.version.trim()}',
          subtitle: switch (apk) {
            null => release.version,
            GitHubReleaseAsset(size: final int size) =>
              '${apk.name} · ${(size / 1000000).toStringAsFixed(1)} MB',
            _ => apk.name,
          },
          notes: release.body.trim().isEmpty
              ? 'Release notes are unavailable.'
              : release.body,
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Later'),
            ),
            TextButton(
              onPressed: () => _openReleasePage(context, release.url),
              child: Text(apk == null ? 'Download' : 'View on GitHub'),
            ),
            if (apk != null)
              FilledButton.icon(
                onPressed: () => Navigator.pop(context, true),
                icon: const Icon(ArcIcons.download),
                label: const Text('Download APK'),
              ),
          ],
        ),
      ) ??
      false;
}

Future<void> _openReleasePage(BuildContext context, String url) async {
  final messenger = ScaffoldMessenger.of(context);
  final route = ModalRoute.of(context);
  final navigator = Navigator.of(context);
  var opened = false;
  try {
    opened =
        await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  } catch (_) {
    // Keeping the dialog open lets the user retry.
  }
  if (!context.mounted) return;
  if (opened && route != null && route.isActive && navigator.mounted) {
    navigator.removeRoute(route);
  } else if (!opened && messenger.mounted) {
    messenger.showSnackBar(const SnackBar(
      content: Text('Could not open the download page. Please try again.'),
    ));
  }
}

class _NotesDialog extends StatelessWidget {
  const _NotesDialog({
    required this.title,
    required this.notes,
    required this.actions,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final String notes;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      constraints: const BoxConstraints(maxWidth: 560),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
                header: true,
                child: Text(title, style: theme.textTheme.headlineSmall)),
            if (subtitle != null) ...[
              const SizedBox(height: 8),
              Text(subtitle!, style: theme.textTheme.bodyMedium),
            ],
            const SizedBox(height: 16),
            MarkdownBody(
              data: notes,
              // Release notes should be readable without fetching images.
              sizedImageBuilder: (_) => const SizedBox.shrink(),
            ),
            const SizedBox(height: 16),
            OverflowBar(
              alignment: MainAxisAlignment.end,
              overflowAlignment: OverflowBarAlignment.end,
              spacing: 8,
              overflowSpacing: 8,
              children: actions,
            ),
          ],
        ),
      ),
    );
  }
}
