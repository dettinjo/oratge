import 'package:flutter/material.dart';

import '../../data/profile.dart';
import '../../data/update.dart';
import '../../theme/oratge_tokens.dart';
import 'sheets.dart';

/// Banner shown on Today and Profile when a newer version is published on the server.
class UpdateBanner extends StatelessWidget {
  const UpdateBanner({super.key, this.service});
  final UpdateService? service;

  static const installHint = 'Opens the download over Tailscale. Android asks once to allow installs from your browser.';

  @override
  Widget build(BuildContext context) {
    final svc = service ?? AppScope.of(context).updates;
    final c = context.og;
    return ListenableBuilder(
      listenable: svc,
      builder: (context, _) {
        if (!svc.showBanner) return const SizedBox.shrink();
        final u = svc.latest!;
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Material(
            color: c.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(OgRadius.card),
              side: BorderSide(color: c.r4.withValues(alpha: 0.65)),
            ),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.all(OgSpace.s4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.system_update_rounded, color: c.r4, size: 22),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text('Update to ${u.version}', style: OgText.actWindow.copyWith(color: c.text)),
                      ),
                    ],
                  ),
                  if (u.notes.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(u.notes, style: OgText.day.copyWith(color: c.text2)),
                  ],
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: c.text,
                          foregroundColor: c.bg,
                          minimumSize: const Size(44, 44),
                        ),
                        onPressed: svc.openDownload,
                        child: const Text('Download & install'),
                      ),
                      TextButton(
                        style: TextButton.styleFrom(
                          foregroundColor: c.text2,
                          minimumSize: const Size(44, 44),
                        ),
                        onPressed: svc.dismiss,
                        child: const Text('Later'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(installHint, style: OgText.src.copyWith(color: c.text3)),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Modal sheet opened when the user taps an update notification.
Future<void> showUpdateSheet(BuildContext context, UpdateService service) {
  return showOgSheet(context, child: _UpdateSheet(service: service));
}

class _UpdateSheet extends StatefulWidget {
  const _UpdateSheet({required this.service});
  final UpdateService service;

  @override
  State<_UpdateSheet> createState() => _UpdateSheetState();
}

class _UpdateSheetState extends State<_UpdateSheet> {
  @override
  void initState() {
    super.initState();
    if (!widget.service.hasUpdate) {
      widget.service.check(force: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.og;
    final svc = widget.service;
    return ListenableBuilder(
      listenable: svc,
      builder: (context, _) {
        if (svc.checking && !svc.hasUpdate) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Center(child: CircularProgressIndicator(color: c.text2)),
          );
        }
        if (!svc.hasUpdate) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Oratge is up to date', style: OgText.verdictBest.copyWith(color: c.text)),
              const SizedBox(height: 6),
              Text(
                'Installed: Version ${svc.installedVersion} (${svc.installedBuild}).',
                style: OgText.verdictSummary.copyWith(color: c.text2),
              ),
            ],
          );
        }
        final u = svc.latest!;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.system_update_rounded, color: c.r4, size: 24),
                const SizedBox(width: 10),
                Expanded(
                  child: Text('Update to ${u.version}', style: OgText.verdictBest.copyWith(color: c.text)),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text('Installed: ${svc.installedVersion}', style: OgText.chip.copyWith(color: c.text2)),
            if (u.notes.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(u.notes, style: OgText.verdictSummary.copyWith(color: c.text)),
            ],
            const SizedBox(height: 16),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: c.text,
                foregroundColor: c.bg,
                minimumSize: const Size.fromHeight(48),
              ),
              onPressed: svc.openDownload,
              child: const Text('Download & install'),
            ),
            const SizedBox(height: 6),
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: c.text2,
                minimumSize: const Size.fromHeight(44),
              ),
              onPressed: () {
                svc.dismiss();
                Navigator.of(context).pop();
              },
              child: const Text('Later'),
            ),
            const SizedBox(height: 8),
            Text(UpdateBanner.installHint, style: OgText.src.copyWith(color: c.text3)),
          ],
        );
      },
    );
  }
}
