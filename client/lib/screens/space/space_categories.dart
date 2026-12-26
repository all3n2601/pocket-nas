import 'package:flutter/material.dart';

import '../../models/models.dart';
import '../../theme/pocket_nas_theme.dart';

/// Kinds of file the server sorts everything into, in the order the legend uses.
enum SpaceCategory { image, video, audio, doc, sheet, archive, code, other }

SpaceCategory categoryOf(SpaceItem item) => categoryNamed(item.category);

/// The server's category, or `other` for anything this version does not know yet.
SpaceCategory categoryNamed(String name) {
  for (final c in SpaceCategory.values) {
    if (c.name == name) return c;
  }
  return SpaceCategory.other;
}

String categoryLabel(SpaceCategory c) => switch (c) {
      SpaceCategory.image => 'Photos and images',
      SpaceCategory.video => 'Videos',
      SpaceCategory.audio => 'Music and audio',
      SpaceCategory.doc => 'Documents',
      SpaceCategory.sheet => 'Spreadsheets',
      SpaceCategory.archive => 'Archives',
      SpaceCategory.code => 'Code',
      SpaceCategory.other => 'Other files',
    };

IconData categoryIcon(SpaceCategory c) => switch (c) {
      SpaceCategory.image => Icons.image_outlined,
      SpaceCategory.video => Icons.movie_outlined,
      SpaceCategory.audio => Icons.music_note_rounded,
      SpaceCategory.doc => Icons.description_outlined,
      SpaceCategory.sheet => Icons.table_chart_outlined,
      SpaceCategory.archive => Icons.inventory_2_outlined,
      SpaceCategory.code => Icons.code_rounded,
      SpaceCategory.other => Icons.insert_drive_file_outlined,
    };

IconData itemIcon(SpaceItem item) =>
    item.isDir ? Icons.folder_rounded : categoryIcon(categoryOf(item));

/// One hue per kind of file. The hues match the web app's tokens; light and dark each get
/// their own so the colours keep their contrast on both surfaces. `doc` follows the theme's
/// accent and `other` its muted grey.
Color categoryColor(PocketNasPalette p, SpaceCategory c) {
  if (c == SpaceCategory.doc) return p.accent;
  if (c == SpaceCategory.other) {
    return p.dark ? const Color(0xFF9AA3B5) : const Color(0xFF7A8294);
  }
  final (light, dark) = switch (c) {
    SpaceCategory.image => (const Color(0xFFE0457B), const Color(0xFFF472A6)),
    SpaceCategory.video => (const Color(0xFF7C3AED), const Color(0xFFA78BFA)),
    SpaceCategory.audio => (const Color(0xFF0D9488), const Color(0xFF2DD4BF)),
    SpaceCategory.sheet => (const Color(0xFF16A34A), const Color(0xFF4ADE80)),
    SpaceCategory.archive => (const Color(0xFFD97706), const Color(0xFFFBBF24)),
    SpaceCategory.code => (const Color(0xFF0891B2), const Color(0xFF22D3EE)),
    _ => (const Color(0xFF7A8294), const Color(0xFF9AA3B5)),
  };
  return p.dark ? dark : light;
}

/// How much of the hue goes into a bubble's fill, over the surface colour.
double bubbleTint(PocketNasPalette p) => p.dark ? 0.31 : 0.27;

/// A bubble's resting fill.
Color bubbleFill(PocketNasPalette p, Color hue) =>
    Color.lerp(p.surface, hue, bubbleTint(p))!;

/// What a folder holds or what kind of file this is, in plain words.
String describeKind(SpaceItem item) {
  final label = categoryLabel(categoryOf(item));
  return item.isDir ? 'Folder, mostly ${label.toLowerCase()}' : label;
}

/// "12%", or "under 1%" for a sliver, so a bar is never labelled "0%".
String percentText(num part, num whole) {
  if (whole <= 0 || part <= 0) return '0%';
  final p = part / whole * 100;
  if (p < 1) return 'under 1%';
  return '${p.round()}%';
}

double percentValue(num part, num whole) =>
    whole > 0 ? (part / whole * 100).clamp(0, 100).toDouble() : 0;

enum SpaceSort { size, name, newest, oldest }

String sortLabel(SpaceSort s) => switch (s) {
      SpaceSort.size => 'Biggest first',
      SpaceSort.name => 'Name',
      SpaceSort.newest => 'Newest first',
      SpaceSort.oldest => 'Oldest first',
    };

/// Digits compare as numbers ("2" before "10"), case is ignored.
int compareNames(String a, String b) {
  final x = RegExp(r'(\d+)|(\D+)').allMatches(a.toLowerCase()).toList();
  final y = RegExp(r'(\d+)|(\D+)').allMatches(b.toLowerCase()).toList();
  for (var i = 0; i < x.length && i < y.length; i++) {
    final p = x[i].group(0)!;
    final q = y[i].group(0)!;
    final pn = int.tryParse(p);
    final qn = int.tryParse(q);
    final c = pn != null && qn != null ? pn.compareTo(qn) : p.compareTo(q);
    if (c != 0) return c;
  }
  return x.length.compareTo(y.length);
}

List<SpaceItem> sortItems(List<SpaceItem> items, SpaceSort sort) {
  final copy = [...items];
  int time(SpaceItem i) =>
      DateTime.tryParse(i.modifiedAt)?.millisecondsSinceEpoch ?? 0;
  int byName(SpaceItem a, SpaceItem b) => compareNames(a.name, b.name);
  switch (sort) {
    case SpaceSort.name:
      copy.sort(byName);
    case SpaceSort.newest:
      copy.sort((a, b) {
        final c = time(b).compareTo(time(a));
        return c != 0 ? c : byName(a, b);
      });
    case SpaceSort.oldest:
      copy.sort((a, b) {
        final c = time(a).compareTo(time(b));
        return c != 0 ? c : byName(a, b);
      });
    case SpaceSort.size:
      copy.sort((a, b) {
        final c = b.size.compareTo(a.size);
        return c != 0 ? c : byName(a, b);
      });
  }
  return copy;
}
