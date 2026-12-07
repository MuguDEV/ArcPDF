import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:install_plugin/install_plugin.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../shared/theme/arc_icons.dart';
import 'updater_service.dart';

class WhatsNewScreen extends ConsumerStatefulWidget {
  const WhatsNewScreen({
    super.key,
    required this.release,
    required this.installedVersion,
    required this.updateAvailable,
  });

  final GitHubRelease release;
  final String installedVersion;
  final bool updateAvailable;

  @override
  ConsumerState<WhatsNewScreen> createState() => _WhatsNewScreenState();
}

class _WhatsNewScreenState extends ConsumerState<WhatsNewScreen> {
  bool _downloading = false;
  String? _error;

  bool get _canInstall =>
      Platform.isAndroid &&
      widget.updateAvailable &&
      widget.release.assets
          .any((asset) => asset.name.toLowerCase().endsWith('.apk'));

  Future<void> _openRelease() async {
    final route = ModalRoute.of(context);
    final navigator = Navigator.of(context);
    var opened = false;
    try {
      opened = await launchUrl(Uri.parse(widget.release.url),
          mode: LaunchMode.externalApplication);
    } catch (_) {
      // Keep the release available for another attempt.
    }
    if (!mounted) return;
    if (opened) {
      if (route != null && route.isActive && navigator.mounted) {
        navigator.removeRoute(route);
      }
    } else {
      setState(() => _error = 'Could not open the download page. Try again.');
    }
  }

  Future<void> _install() async {
    if (_downloading) return;
    final client = ref.read(updaterHttpClientProvider);
    setState(() {
      _downloading = true;
      _error = null;
    });
    try {
      final file =
          await UpdaterService.downloadUpdate(widget.release, client: client);
      if (!mounted) return;
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      if ((lifecycle != null && lifecycle != AppLifecycleState.resumed) ||
          ModalRoute.of(context)?.isCurrent == false ||
          !TickerMode.valuesOf(context).enabled) {
        return;
      }
      final result = await InstallPlugin.install(file.path);
      if (result is Map && result['isSuccess'] == false) {
        throw StateError('Installer could not be opened');
      }
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop(true);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error =
            'Could not download or open the update. Try again or open GitHub.');
      }
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  String _version(String version) =>
      version.startsWith('v') ? version : 'v$version';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final notes = widget.release.body.trim();
    return Scaffold(
      appBar: AppBar(title: const Text('What’s New')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                      widget.updateAvailable
                          ? 'Update Available'
                          : 'Latest stable release',
                      style: theme.textTheme.headlineSmall),
                  const SizedBox(height: 12),
                  Card(
                    child: Column(
                      children: [
                        ListTile(
                          leading: const Icon(ArcIcons.deviceLock),
                          title: const Text('Installed version'),
                          subtitle: Text(_version(widget.installedVersion)),
                        ),
                        ListTile(
                          leading: const Icon(ArcIcons.package),
                          title: Text(widget.updateAvailable
                              ? 'Available version'
                              : 'Latest version'),
                          subtitle: Text(_version(widget.release.version)),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (widget.updateAvailable)
                        FilledButton.icon(
                          onPressed: _downloading
                              ? null
                              : (_canInstall ? _install : _openRelease),
                          icon: const Icon(ArcIcons.download),
                          label: const Text('Download'),
                        ),
                      if (!widget.updateAvailable || _canInstall)
                        OutlinedButton(
                          onPressed: _downloading ? null : _openRelease,
                          child: const Text('Open GitHub'),
                        ),
                      if (widget.updateAvailable)
                        TextButton(
                          onPressed: () => Navigator.of(context).pop(),
                          child: const Text('Later'),
                        ),
                    ],
                  ),
                  if (_downloading) ...[
                    const SizedBox(height: 12),
                    const LinearProgressIndicator(),
                    const Text('Downloading update…'),
                  ],
                  if (_error case final String error)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(error,
                            style: TextStyle(color: theme.colorScheme.error)),
                      ),
                    ),
                  const SizedBox(height: 24),
                  Text('Release notes', style: theme.textTheme.titleLarge),
                  const SizedBox(height: 8),
                  MarkdownBody(
                    data: notes.isEmpty
                        ? 'No release notes were published.'
                        : notes,
                    styleSheet: MarkdownStyleSheet.fromTheme(theme).copyWith(
                      h1: theme.textTheme.titleLarge,
                      h2: theme.textTheme.titleMedium,
                      h3: theme.textTheme.titleSmall,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
