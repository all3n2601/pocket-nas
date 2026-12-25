import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Window width classes. Phones are always [compact]; the macOS app and tablets move through
/// [medium] (icon rail) to [expanded] (labelled sidebar) as the window grows.
enum ScreenSize { compact, medium, expanded }

abstract final class Breakpoints {
  /// Below this width the phone layout is used, unchanged.
  static const double medium = 640;

  /// From this width the navigation becomes a labelled sidebar.
  static const double expanded = 1000;
}

ScreenSize screenSizeForWidth(double width) {
  if (width < Breakpoints.medium) return ScreenSize.compact;
  if (width < Breakpoints.expanded) return ScreenSize.medium;
  return ScreenSize.expanded;
}

extension ResponsiveContext on BuildContext {
  /// The size class of the whole window (not of the nearest parent box).
  ScreenSize get screenSize => screenSizeForWidth(MediaQuery.sizeOf(this).width);

  /// True when the window is wider than a phone.
  bool get isWideWindow => screenSize != ScreenSize.compact;
}

/// Standard content widths for [ContentFrame].
abstract final class ContentWidth {
  /// Forms, lists and settings.
  static const double reading = 960;

  /// Files and grids.
  static const double wide = 1200;
}

/// Centres [child] and stops it from growing wider than [maxWidth]. Narrower than that (every
/// phone) it returns [child] untouched, so compact layouts are exactly what they were.
class ContentFrame extends StatelessWidget {
  const ContentFrame({super.key, required this.child, this.maxWidth = ContentWidth.reading, this.selectable = false});

  final Widget child;
  final double maxWidth;

  /// Lets a mouse select the text inside (addresses, URLs) on a wide window. Phones keep taps.
  final bool selectable;

  @override
  Widget build(BuildContext context) {
    final child = selectable && context.isWideWindow ? SelectionArea(child: this.child) : this.child;
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth <= maxWidth) return child;
        return Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: maxWidth,
            height: constraints.hasBoundedHeight ? constraints.maxHeight : null,
            child: child,
          ),
        );
      },
    );
  }
}

/// Desktop-only window chrome applied above the navigator: left-aligned, larger app bar
/// titles and Esc to go back. Below [Breakpoints.medium] it adds nothing.
class DesktopChrome extends StatelessWidget {
  const DesktopChrome({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!context.isWideWindow) return child;
    final base = Theme.of(context);
    final bar = base.appBarTheme;
    return Theme(
      data: base.copyWith(
        appBarTheme: bar.copyWith(
          centerTitle: false,
          titleSpacing: 24,
          titleTextStyle: bar.titleTextStyle?.copyWith(fontSize: 22),
        ),
      ),
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () {
            final focus = FocusManager.instance.primaryFocus?.context;
            if (focus != null && Navigator.canPop(focus)) Navigator.maybePop(focus);
          },
        },
        child: child,
      ),
    );
  }
}
