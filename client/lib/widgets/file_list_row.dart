import 'package:flutter/material.dart';

import '../models/models.dart';
import '../theme/pocket_nas_theme.dart';
import 'tag_dot.dart';

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "5 Mar 2026" for an ISO timestamp; anything unparseable is shown as it came.
String formatModified(String iso) {
  final t = DateTime.tryParse(iso)?.toLocal();
  if (t == null) return iso;
  return '${t.day} ${_months[t.month - 1]} ${t.year}';
}

/// Column widths shared by [FileListHeader] and [FileListRow] so they line up.
abstract final class FileColumns {
  static const double size = 96;
  static const double modified = 130;
  static const double actions = 40;
}

/// "Name / Size / Modified" captions above the rows.
class FileListHeader extends StatelessWidget {
  const FileListHeader({super.key});

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    final style = TextStyle(color: p.muted, fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 0.4);
    return Container(
      padding: const EdgeInsets.fromLTRB(56, 8, 12, 8),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.line))),
      child: Row(
        children: [
          Expanded(child: Text('Name', style: style)),
          SizedBox(width: FileColumns.size, child: Text('Size', style: style, textAlign: TextAlign.right)),
          const SizedBox(width: 24),
          SizedBox(width: FileColumns.modified, child: Text('Modified', style: style)),
          const SizedBox(width: FileColumns.actions),
        ],
      ),
    );
  }
}

/// One file or folder as a row: select box, icon, name, size, date, actions. Hovering
/// highlights it and shows the pointer cursor.
class FileListRow extends StatefulWidget {
  const FileListRow({
    super.key,
    required this.entry,
    required this.thumb,
    required this.selected,
    required this.starred,
    required this.tags,
    required this.onOpen,
    required this.onToggleSelected,
    required this.onActions,
    required this.sizeText,
  });

  final FileEntry entry;
  final Widget thumb;
  final bool selected;
  final bool starred;
  final List<ItemTag> tags;
  final VoidCallback onOpen;
  final VoidCallback onToggleSelected;
  final VoidCallback onActions;
  final String sizeText;

  @override
  State<FileListRow> createState() => _FileListRowState();
}

class _FileListRowState extends State<FileListRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final p = PocketNasScope.of(context);
    final e = widget.entry;
    final color = widget.selected ? p.accentSoft : (_hover ? p.raised : Colors.transparent);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Material(
        color: color,
        child: InkWell(
          onTap: widget.onOpen,
          mouseCursor: SystemMouseCursors.click,
          hoverColor: Colors.transparent,
          child: Container(
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.line))),
            padding: const EdgeInsets.fromLTRB(8, 4, 12, 4),
            child: Row(
              children: [
                Tooltip(
                  message: 'Select ${e.name}',
                  child: Checkbox(
                    value: widget.selected,
                    onChanged: (_) => widget.onToggleSelected(),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
                const SizedBox(width: 4),
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(width: 36, height: 36, child: widget.thumb),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          e.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      if (widget.starred)
                        const Padding(
                          padding: EdgeInsets.only(left: 6),
                          child: Tooltip(
                            message: 'Starred',
                            child: Icon(Icons.star_rounded, size: 16, color: Color(0xFFF59E0B)),
                          ),
                        ),
                      for (final tag in widget.tags.take(3))
                        Padding(
                          padding: const EdgeInsets.only(left: 5),
                          child: Tooltip(message: tag.name, child: TagDot(color: tag.color, size: 8)),
                        ),
                    ],
                  ),
                ),
                SizedBox(
                  width: FileColumns.size,
                  child: Text(
                    e.isDir ? '—' : widget.sizeText,
                    textAlign: TextAlign.right,
                    style: TextStyle(color: p.muted, fontSize: 13),
                  ),
                ),
                const SizedBox(width: 24),
                SizedBox(
                  width: FileColumns.modified,
                  child: Text(formatModified(e.modifiedAt), style: TextStyle(color: p.muted, fontSize: 13)),
                ),
                SizedBox(
                  width: FileColumns.actions,
                  child: IconButton(
                    tooltip: 'Actions for ${e.name}',
                    visualDensity: VisualDensity.compact,
                    icon: Icon(Icons.more_horiz, color: p.muted),
                    onPressed: widget.onActions,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
