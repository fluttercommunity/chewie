import 'package:chewie/chewie.dart';
import 'package:chewie/src/material/material_controls.dart';
import 'package:chewie/src/material/material_desktop_controls.dart';
import 'package:chewie/src/models/option_item.dart';
import 'package:chewie/src/notifiers/index.dart';
import 'package:chewie/src/player_with_controls.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'fake_video_player_platform.dart';

const _src = 'https://example.com/video.mp4';
const _speedTitle = 'Playback speed';

/// Opens the options menu and returns the entries it was given.
Future<List<String>> _openOptions(
  WidgetTester tester, {
  required Widget controls,
  required bool allowPlaybackSpeedChanging,
  required IconData optionsIcon,
}) async {
  tester.view.physicalSize = const Size(800, 450);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  FakeVideoPlayerPlatform.install();
  List<OptionItem>? captured;

  final video = VideoPlayerController.networkUrl(Uri.parse(_src));
  await video.initialize();
  final controller = ChewieController(
    videoPlayerController: video,
    allowPlaybackSpeedChanging: allowPlaybackSpeedChanging,
    optionsBuilder: (context, options) async {
      captured = options;
      return null;
    },
    customControls: controls,
  );
  addTearDown(controller.dispose);

  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: Chewie(controller: controller)),
    ),
  );
  await tester.pumpAndSettle();

  // Reveal the controls: they start hidden, and while hidden the bar absorbs
  // pointer events. The seek that follows rebuilds them with this state.
  final context = tester.element(find.byType(PlayerWithControls));
  Provider.of<PlayerNotifier>(context, listen: false).hideStuff = false;
  await video.seekTo(const Duration(seconds: 1));
  await tester.pump();
  await tester.pump();

  await tester.tap(find.byIcon(optionsIcon));
  await tester.pumpAndSettle();

  return (captured ?? const <OptionItem>[])
      .map((option) => option.title)
      .toList();
}

void main() {
  group('allowPlaybackSpeedChanging hides the speed option', () {
    testWidgets('Material: hidden when the flag is off', (tester) async {
      final options = await _openOptions(
        tester,
        controls: const MaterialControls(),
        allowPlaybackSpeedChanging: false,
        optionsIcon: Icons.more_vert,
      );

      expect(options, isNot(contains(_speedTitle)));
    });

    testWidgets('Material: shown when the flag is on', (tester) async {
      final options = await _openOptions(
        tester,
        controls: const MaterialControls(),
        allowPlaybackSpeedChanging: true,
        optionsIcon: Icons.more_vert,
      );

      expect(options, contains(_speedTitle));
    });

    testWidgets('Material desktop: hidden when the flag is off', (
      tester,
    ) async {
      final options = await _openOptions(
        tester,
        controls: const MaterialDesktopControls(),
        allowPlaybackSpeedChanging: false,
        optionsIcon: Icons.settings,
      );

      expect(options, isNot(contains(_speedTitle)));
    });

    testWidgets('Material desktop: shown when the flag is on', (tester) async {
      final options = await _openOptions(
        tester,
        controls: const MaterialDesktopControls(),
        allowPlaybackSpeedChanging: true,
        optionsIcon: Icons.settings,
      );

      expect(options, contains(_speedTitle));
    });
  });
}
