import 'package:chewie/chewie.dart';
import 'package:chewie/src/center_play_button.dart';
import 'package:chewie/src/cupertino/cupertino_controls.dart';
import 'package:chewie/src/material/material_controls.dart';
import 'package:chewie/src/material/material_desktop_controls.dart';
import 'package:chewie/src/notifiers/index.dart';
import 'package:chewie/src/player_with_controls.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';

import 'fake_video_player_platform.dart';

const _src = 'https://example.com/video.mp4';

/// Plays a video and puts it into the buffering state the platform reports on
/// a slow or stalled stream.
Future<ChewieController> _pumpBuffering(
  WidgetTester tester, {
  required Widget controls,
}) async {
  tester.view.physicalSize = const Size(800, 450);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final platform = FakeVideoPlayerPlatform.install();
  final video = VideoPlayerController.networkUrl(Uri.parse(_src));
  await video.initialize();
  final controller = ChewieController(
    videoPlayerController: video,
    customControls: controls,
  );
  addTearDown(controller.dispose);

  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: Chewie(controller: controller)),
    ),
  );
  await tester.pump();
  await tester.pump();

  // Reveal the controls: they start hidden, and while hidden the bar absorbs
  // pointer events. The rebuild that carries this into the tree comes with the
  // buffering event below.
  final context = tester.element(find.byType(PlayerWithControls));
  Provider.of<PlayerNotifier>(context, listen: false).hideStuff = false;

  platform.setBuffering(true);
  await tester.pump();
  await tester.pump();

  return controller;
}

void main() {
  group('the buffering indicator does not take the controls away', () {
    testWidgets('Material: play/pause is still there while buffering', (
      tester,
    ) async {
      await _pumpBuffering(tester, controls: const MaterialControls());

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byType(CenterPlayButton), findsOneWidget);
    });

    testWidgets('Material desktop: play/pause is still there', (tester) async {
      await _pumpBuffering(tester, controls: const MaterialDesktopControls());

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byType(CenterPlayButton), findsOneWidget);
    });

    testWidgets('Cupertino: play/pause is still there', (tester) async {
      await _pumpBuffering(
        tester,
        controls: const CupertinoControls(
          backgroundColor: Colors.black,
          iconColor: Colors.white,
        ),
      );

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byType(CenterPlayButton), findsOneWidget);
    });

    testWidgets('Material: pausing still works while buffering', (
      tester,
    ) async {
      final controller = await _pumpBuffering(
        tester,
        controls: const MaterialControls(),
      );
      final video = controller.videoPlayerController;
      await video.play();
      await tester.pump();
      expect(video.value.isPlaying, isTrue);

      await tester.tap(find.byType(CenterPlayButton));
      // The hit area also listens for double taps, so a single tap only
      // resolves once the double-tap window has passed.
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();

      expect(video.value.isPlaying, isFalse);
    });
  });
}
