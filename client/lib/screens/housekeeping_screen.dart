import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../services/pocket_nas_api.dart';
import '../theme/pocket_nas_theme.dart';
import '../widgets/motion.dart';
import '../widgets/responsive.dart';
import 'tidy/tidy_controller.dart';
import 'tidy/tidy_hub.dart';
import 'space/space_map_screen.dart';
import 'tidy/tidy_review.dart';

/// Tidy up: one scan, one headline number, and four categories to review. Everything that is
/// removed goes to the trash (restorable for 30 days), never straight to oblivion.
class HousekeepingScreen extends StatefulWidget {
  const HousekeepingScreen(
      {super.key,
      required this.api,
      this.pollInterval = const Duration(milliseconds: 1500)});

  final PocketNasApi api;
  final Duration pollInterval;

  @override
  State<HousekeepingScreen> createState() => _HousekeepingScreenState();
}

class _HousekeepingScreenState extends State<HousekeepingScreen> {
  late final TidyController _tidy =
      TidyController(api: widget.api, pollInterval: widget.pollInterval);
  final _scaffold = GlobalKey<ScaffoldState>();

  @override
  void initState() {
    super.initState();
    _tidy.init();
  }

  @override
  void dispose() {
    _tidy.dispose();
    super.dispose();
  }

  /// A pushed page on phones, a panel sliding in from the right on wider windows.
  void _review(TidyCategory category) {
    _tidy.openReview(category);
    if (context.isWideWindow) {
      _scaffold.currentState?.openEndDrawer();
    } else {
      Navigator.of(context)
          .push(MaterialPageRoute<void>(
              builder: (_) => TidyReviewPage(controller: _tidy)))
          .then((_) => _tidy.closeReview());
    }
  }

  void _openMap() => Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => SpaceMapScreen(api: widget.api)));

  @override
  Widget build(BuildContext context) {
    final palette = PocketNasScope.of(context);
    final wide = context.isWideWindow;
    final width = MediaQuery.sizeOf(context).width;
    return Scaffold(
      key: _scaffold,
      appBar: AppBar(title: const Text('Tidy up')),
      endDrawerEnableOpenDragGesture: false,
      onEndDrawerChanged: (open) {
        if (!open) _tidy.closeReview();
      },
      endDrawer: wide
          ? Drawer(
              width: math.min(580, width * 0.92),
              backgroundColor: palette.bg,
              surfaceTintColor: Colors.transparent,
              shape: const RoundedRectangleBorder(
                  borderRadius: BorderRadius.horizontal(
                      left: Radius.circular(PocketNasRadius.lg))),
              child: TidyReview(
                  controller: _tidy,
                  panel: true,
                  onClose: () => _scaffold.currentState?.closeEndDrawer()),
            )
          : null,
      body: ListenableBuilder(
        listenable: _tidy,
        builder: (context, _) {
          final t = _tidy;
          final summary = t.summary;
          final results = t.phase == TidyPhase.results;
          final padding = wide ? 24.0 : 16.0;
          return ContentFrame(
            maxWidth: ContentWidth.wide,
            child: RefreshIndicator(
              onRefresh: t.refresh,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(padding, 8, padding, 40),
                children: [
                  StaggerIn(
                      index: 0,
                      child: TidyHero(
                          controller: t,
                          wide: wide,
                          onReview: () => _review(t.biggest))),
                  if (results && t.totalItems > 0) ...[
                    SizedBox(height: wide ? 28 : 32),
                    CategoryGrid(controller: t, onReview: _review),
                  ],
                  // After the categories when there are some (they are what you came for), else
                  // right under the headline.
                  if (t.phase != TidyPhase.loading) ...[
                    SizedBox(height: wide ? 28 : 24),
                    StaggerIn(index: 1, child: SpaceMapCard(onOpen: _openMap)),
                  ],
                  if (results && summary != null && summary.files > 0) ...[
                    SizedBox(height: wide ? 36 : 32),
                    UsageSection(summary: summary, wide: wide),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
