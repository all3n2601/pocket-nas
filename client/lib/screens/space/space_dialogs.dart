import 'package:flutter/material.dart';

import '../../theme/pocket_nas_theme.dart';
import '../home_screen.dart' show formatBytes;
import '../tidy/tidy_visuals.dart' show AnimatedCheck;
import 'space_controller.dart';
import 'space_format.dart';
import 'space_selection.dart';

const double _minTap = 44;

/// Says exactly what "Move to trash" will do before it does it.
class SpaceConfirmDialog extends StatelessWidget {
  const SpaceConfirmDialog({super.key, required this.selection});

  final SpaceSelection selection;

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    final picked = selection.picked;
    final folders = picked.where((x) => x.isDir).toList();
    final shown = picked.take(4).toList();
    TextStyle body() => TextStyle(color: p.muted, height: 1.4);
    return AlertDialog(
      key: const ValueKey('space-confirm'),
      title: Text('Move ${countOf(picked.length, 'item')} to the trash?'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
                color: p.raised,
                borderRadius: BorderRadius.circular(PocketNasRadius.sm)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final x in shown)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(children: [
                      Icon(
                          x.isDir
                              ? Icons.folder_rounded
                              : Icons.insert_drive_file_outlined,
                          size: 18,
                          color: p.muted),
                      const SizedBox(width: 8),
                      Expanded(
                          child: Text(x.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  color: p.text, fontWeight: FontWeight.w600))),
                      const SizedBox(width: 8),
                      Text(formatBytes(x.bytes),
                          style: TextStyle(color: p.muted, fontSize: 13)),
                    ]),
                  ),
                if (picked.length > shown.length)
                  Padding(
                    padding: const EdgeInsets.only(top: 2, left: 26),
                    child: Text(
                        'and ${countOf(picked.length - shown.length, 'more item')}',
                        style: TextStyle(color: p.muted, fontSize: 13)),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Text('${formatBytes(selection.bytes)} will be moved to the trash.',
              style: body()),
          if (folders.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
                folders.length == 1
                    ? 'The folder ${folders.first.name} moves together with everything inside it.'
                    : 'Folders move together with everything inside them.',
                style: body()),
          ],
          const SizedBox(height: 8),
          Text(
              'You can restore them from the trash for 30 days. After that they are deleted for good.',
              style: body()),
        ],
      ),
      actions: [
        TextButton(
          autofocus: true,
          style:
              TextButton.styleFrom(minimumSize: const Size(_minTap, _minTap)),
          onPressed: () => Navigator.of(context).pop(false),
          child: Text('Cancel', style: TextStyle(color: p.muted)),
        ),
        FilledButton(
          key: const ValueKey('space-confirm-move'),
          style: FilledButton.styleFrom(
              backgroundColor: p.danger,
              foregroundColor: Colors.white,
              minimumSize: const Size(_minTap, _minTap)),
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Move to trash'),
        ),
      ],
    );
  }
}

/// "Freed 3.4 GB": the all-done card. The map behind it has already updated.
class SpaceFreedDialog extends StatelessWidget {
  const SpaceFreedDialog(
      {super.key, required this.result, required this.onOpenTrash});

  final SpaceResult result;
  final VoidCallback onOpenTrash;

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    final ok = result.trashed > 0;
    final reduced = PocketNasMotion.reduced(context);
    final headline =
        ok ? 'Freed ${formatBytes(result.freed)}' : 'Nothing was moved';
    return Dialog(
      key: const ValueKey('space-freed'),
      backgroundColor: p.surface,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(20),
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(PocketNasRadius.lg),
          side: BorderSide(color: p.line)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedCheck(
                  size: 88,
                  color: ok ? p.success : p.danger,
                  icon: ok ? null : Icons.error_outline_rounded),
              const SizedBox(height: 18),
              Semantics(
                liveRegion: true,
                header: true,
                label: headline,
                child: ExcludeSemantics(
                  child: ok
                      ? TweenAnimationBuilder<double>(
                          tween: Tween(begin: 0, end: result.freed.toDouble()),
                          duration: reduced
                              ? Duration.zero
                              : const Duration(milliseconds: 1100),
                          curve: Curves.easeOutCubic,
                          builder: (context, v, _) => Text(
                              'Freed ${formatBytes(v.round())}',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                  fontSize: 30,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.8,
                                  color: p.text,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures()
                                  ])),
                        )
                      : Text(headline,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              fontSize: 28,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.6,
                              color: p.text)),
                ),
              ),
              if (ok) ...[
                const SizedBox(height: 8),
                Text(
                    'Moved ${countOf(result.trashed, 'item')} to the trash. Nothing is gone for good: you can bring things back from the trash for 30 days.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: p.muted, height: 1.45)),
              ],
              if (result.failed.isNotEmpty) ...[
                const SizedBox(height: 16),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                      color: p.dangerSoft,
                      borderRadius: BorderRadius.circular(PocketNasRadius.sm)),
                  child: Semantics(
                    liveRegion: true,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                            ok
                                ? '${countOf(result.failed.length, 'item')} could not be moved:'
                                : 'These items could not be moved:',
                            style: TextStyle(
                                color: p.danger, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 4),
                        for (final f in result.failed.take(4))
                          Text('${f.name}, ${f.reason}',
                              style: TextStyle(
                                  color: p.text, fontSize: 13, height: 1.35)),
                        if (result.failed.length > 4)
                          Text(
                              'and ${countOf(result.failed.length - 4, 'more item')}',
                              style: TextStyle(color: p.text, fontSize: 13)),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 22),
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48, minWidth: 200),
                child: FilledButton(
                  key: const ValueKey('space-freed-done'),
                  autofocus: true,
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(ok ? 'Keep tidying' : 'Close'),
                ),
              ),
              if (ok)
                TextButton(
                  key: const ValueKey('space-freed-trash'),
                  style: TextButton.styleFrom(
                      minimumSize: const Size(_minTap, _minTap)),
                  onPressed: () {
                    Navigator.of(context).pop();
                    onOpenTrash();
                  },
                  child: const Text('Open trash'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
