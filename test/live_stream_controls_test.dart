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

const _src = 'https://example.com/live.m3u8';

/// Builds a player for a live stream that sits at the live edge, which is what
/// a live HLS stream reports: a position equal to the duration of the window
/// that is currently buffered.
Future<ChewieController> _pumpAtLiveEdge(
  WidgetTester tester, {
  required Widget controls,
  required bool isLive,
}) async {
  tester.view.physicalSize = const Size(800, 450);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final video = VideoPlayerController.networkUrl(Uri.parse(_src));
  await video.initialize();
  final controller = ChewieController(
    videoPlayerController: video,
    isLive: isLive,
    customControls: controls,
  );
  addTearDown(controller.dispose);

  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: Chewie(controller: controller)),
    ),
  );
  await tester.pumpAndSettle();

  // Controls start hidden and the bar absorbs pointer events until they are
  // revealed.
  final context = tester.element(find.byType(PlayerWithControls));
  Provider.of<PlayerNotifier>(context, listen: false).hideStuff = false;
  await tester.pumpAndSettle();

  await video.seekTo(video.value.duration);
  await tester.pumpAndSettle();

  return controller;
}

bool _centerButtonIsFinished(WidgetTester tester) {
  return tester
      .widget<CenterPlayButton>(find.byType(CenterPlayButton))
      .isFinished;
}

void main() {
  group('a live stream is never "finished"', () {
    testWidgets('Material: centre button keeps play/pause at the live edge', (
      tester,
    ) async {
      FakeVideoPlayerPlatform.install();
      await _pumpAtLiveEdge(
        tester,
        controls: const MaterialControls(),
        isLive: true,
      );

      expect(_centerButtonIsFinished(tester), isFalse);
    });

    testWidgets('Material desktop: centre button keeps play/pause', (
      tester,
    ) async {
      FakeVideoPlayerPlatform.install();
      await _pumpAtLiveEdge(
        tester,
        controls: const MaterialDesktopControls(),
        isLive: true,
      );

      expect(_centerButtonIsFinished(tester), isFalse);
    });

    testWidgets('Cupertino: centre button keeps play/pause', (tester) async {
      FakeVideoPlayerPlatform.install();
      await _pumpAtLiveEdge(
        tester,
        controls: const CupertinoControls(
          backgroundColor: Colors.black,
          iconColor: Colors.white,
        ),
        isLive: true,
      );

      expect(_centerButtonIsFinished(tester), isFalse);
    });
  });

  testWidgets('a finished video still offers replay', (tester) async {
    FakeVideoPlayerPlatform.install();
    await _pumpAtLiveEdge(
      tester,
      controls: const MaterialControls(),
      isLive: false,
    );

    expect(_centerButtonIsFinished(tester), isTrue);
  });
}
