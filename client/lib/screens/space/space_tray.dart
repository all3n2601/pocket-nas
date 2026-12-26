import 'package:flutter/material.dart';

import '../../theme/pocket_nas_theme.dart';
import '../home_screen.dart' show formatBytes;
import 'space_format.dart';
import 'space_selection.dart';

const double _minTap = 44;

/// The bar that follows you around: what is ticked, how much it frees, and the one button that
/// acts on it. On a phone the list of what is ticked folds away so the map stays in view.
class SpaceTray extends StatefulWidget {
  const SpaceTray({
    super.key,
    required this.selection,
    required this.busy,
    required this.disabled,
    required this.error,
    required this.compact,
    required this.onRemove,
    required this.onClear,
    required this.onMove,
  });

  final SpaceSelection selection;
  final bool busy;
  final bool disabled;
  final String error;
  final bool compact;
  final ValueChanged<SpaceKey> onRemove;
  final VoidCallback onClear;
  final VoidCallback onMove;

  @override
  State<SpaceTray> createState() => _SpaceTrayState();
}

class _SpaceTrayState extends State<SpaceTray> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    final reduced = PocketNasMotion.reduced(context);
    final has = widget.selection.isNotEmpty;
    final child = has
        ? _panel(context, p)
        : const SizedBox(key: ValueKey('tray-empty'), width: double.infinity);
    if (reduced) return child;
    // The tray grows up from the bottom edge when the first item is ticked.
    return AnimatedSize(
      duration: PocketNasMotion.medium,
      curve: PocketNasMotion.curve,
      alignment: Alignment.bottomCenter,
      child: child,
    );
  }

  Widget _panel(BuildContext context, PocketNasPalette p) {
    final s = widget.selection;
    final count = s.length;
    final bytes = s.bytes;
    final picked = s.picked;
    final countText = countOf(count, 'item');
    final reduced = PocketNasMotion.reduced(context);

    final summary = Semantics(
      container: true,
      liveRegion: true,
      label: '$countText, ${formatBytes(bytes)} will be freed',
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(countText,
                style: TextStyle(
                    fontWeight: FontWeight.w800, fontSize: 16, color: p.text)),
            Text('${formatBytes(bytes)} will be freed',
                style: TextStyle(fontSize: 13.5, color: p.muted)),
          ],
        ),
      ),
    );

    final chips = SizedBox(
      height: 48,
      child: ListView.separated(
        key: const ValueKey('tray-chips'),
        scrollDirection: Axis.horizontal,
        itemCount: picked.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, i) => _Chip(
          picked: picked[i],
          onRemove: () => widget.onRemove(picked[i].key),
        ),
      ),
    );

    final move = FilledButton.icon(
      key: const ValueKey('tray-move'),
      style: FilledButton.styleFrom(
          backgroundColor: p.danger,
          foregroundColor: Colors.white,
          disabledBackgroundColor: p.raised,
          disabledForegroundColor: p.muted,
          minimumSize: const Size(0, 48),
          padding: const EdgeInsets.symmetric(horizontal: 20)),
      onPressed: widget.busy || widget.disabled ? null : widget.onMove,
      icon: widget.busy
          ? const SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(
                  strokeWidth: 2.4, color: Colors.white))
          : const Icon(Icons.delete_outline_rounded),
      label: Text(widget.busy ? 'Moving…' : 'Move to trash'),
    );
    final clear = TextButton(
      key: const ValueKey('tray-clear'),
      onPressed: widget.busy ? null : widget.onClear,
      style: TextButton.styleFrom(
          minimumSize: const Size(_minTap, _minTap), foregroundColor: p.muted),
      child: const Text('Clear'),
    );

    final error = widget.error.isEmpty
        ? null
        : Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Semantics(
              liveRegion: true,
              child: Text(widget.error,
                  style:
                      TextStyle(color: p.danger, fontSize: 13.5, height: 1.35)),
            ),
          );

    Widget body;
    if (widget.compact) {
      final big = MediaQuery.textScalerOf(context).scale(1) > 1.3;
      final fold = InkWell(
        key: const ValueKey('tray-fold'),
        borderRadius: BorderRadius.circular(PocketNasRadius.sm),
        onTap: () => setState(() => _open = !_open),
        child: Semantics(
          button: true,
          expanded: _open,
          hint: _open ? 'Hide the list' : 'Show what is selected',
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: _minTap),
            child: Row(children: [
              Expanded(child: summary),
              AnimatedRotation(
                turns: _open ? 0.5 : 0,
                duration: reduced ? Duration.zero : PocketNasMotion.fast,
                child: Icon(Icons.expand_less_rounded, color: p.muted),
              ),
              const SizedBox(width: 6),
            ]),
          ),
        ),
      );
      body = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (big) ...[fold, const SizedBox(height: 6), move] else
            Row(children: [
              Expanded(child: fold),
              const SizedBox(width: 8),
              move
            ]),
          if (_open) ...[
            const SizedBox(height: 6),
            chips,
            Align(alignment: Alignment.centerRight, child: clear),
          ],
          if (error != null) error,
        ],
      );
    } else {
      body = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 150),
                  child: summary),
              const SizedBox(width: 16),
              Expanded(child: chips),
              const SizedBox(width: 8),
              clear,
              const SizedBox(width: 8),
              move,
            ],
          ),
          if (error != null) error,
        ],
      );
    }

    return Material(
      key: const ValueKey('space-tray'),
      color: p.surface,
      elevation: 0,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: p.surface,
          border: Border(top: BorderSide(color: p.line)),
          boxShadow: [
            BoxShadow(
                color: Colors.black.withValues(alpha: p.dark ? 0.4 : 0.07),
                blurRadius: 18,
                offset: const Offset(0, -4)),
          ],
        ),
        child: SafeArea(
          top: false,
          child: Semantics(
            container: true,
            label: 'Selected items',
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                  widget.compact ? 14 : 20, 8, widget.compact ? 14 : 20, 10),
              child: Center(
                child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1400),
                    child: body),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.picked, required this.onRemove});

  final Picked picked;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    return Center(
      child: InputChip(
        key: ValueKey('chip-${picked.key}'),
        avatar: Icon(
            picked.isDir
                ? Icons.folder_rounded
                : Icons.insert_drive_file_outlined,
            size: 18,
            color: p.muted),
        label: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 190),
          child: Text('${picked.name}  ${formatBytes(picked.bytes)}',
              maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        deleteIcon: const Icon(Icons.close_rounded, size: 18),
        deleteButtonTooltipMessage: 'Remove ${picked.name} from the selection',
        onDeleted: onRemove,
        materialTapTargetSize: MaterialTapTargetSize.padded,
        backgroundColor: p.raised,
        side: BorderSide(color: p.line),
        shape: const StadiumBorder(),
        labelStyle: TextStyle(
            color: p.text, fontSize: 13.5, fontWeight: FontWeight.w600),
      ),
    );
  }
}
