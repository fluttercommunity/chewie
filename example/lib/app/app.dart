import 'package:chewie/chewie.dart';
import 'package:chewie_example/app/demo_cast_controller.dart';
import 'package:chewie_example/app/demo_control.dart';
import 'package:chewie_example/app/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

class ChewieDemo extends StatefulWidget {
  const ChewieDemo({super.key, this.title = 'Chewie Demo'});

  final String title;

  @override
  State<StatefulWidget> createState() {
    return _ChewieDemoState();
  }
}

class _ChewieDemoState extends State<ChewieDemo> {
  TargetPlatform? _platform;
  late VideoPlayerController _videoPlayerController1;
  late VideoPlayerController _videoPlayerController2;
  ChewieController? _chewieController;
  int? bufferDelay;

  /// A simulated cast backend. Chewie ships no sender of its own, so the app
  /// supplies one; see [DemoCastController] for what implementing it involves.
  /// The app owns it, which is why it outlives the ChewieControllers below.
  final DemoCastController _castController = DemoCastController();

  @override
  void initState() {
    super.initState();
    initializePlayer();
  }

  @override
  void dispose() {
    _videoPlayerController1.dispose();
    _videoPlayerController2.dispose();
    // After a quality change the active controller is the one chewie holds
    // (dispose() is idempotent, so overlap with the lines above is fine).
    _chewieController?.videoPlayerController.dispose();
    _chewieController?.dispose();
    _castController.dispose();
    super.dispose();
  }

  // The commondatastorage.googleapis.com samples this used to point at now
  // return 403, which surfaces on iOS as the unhelpful "You do not have
  // permission to access the requested resource" (OSStatus -12660).
  List<String> srcs = [
    "https://interactive-examples.mdn.mozilla.net/media/cc0-videos/flower.mp4",
    "https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8",
  ];

  bool _hasPlayers = false;

  Future<void> initializePlayer() async {
    // Hold the outgoing players so they can be torn down once the new ones are
    // on screen. Without this every source switch leaks two initialized
    // AVPlayers, and with external playback enabled each one is a candidate
    // for an AirPlay route - so picking a route can hand the TV a stale video
    // rather than the one being watched.
    final previous = _hasPlayers
        ? <VideoPlayerController>[
            _videoPlayerController1,
            _videoPlayerController2,
          ]
        : const <VideoPlayerController>[];

    _videoPlayerController1 = VideoPlayerController.networkUrl(
      Uri.parse(srcs[currPlayIndex]),
    );
    _videoPlayerController2 = VideoPlayerController.networkUrl(
      Uri.parse(srcs[currPlayIndex]),
    );
    await Future.wait([
      _videoPlayerController1.initialize(),
      _videoPlayerController2.initialize(),
    ]);
    _hasPlayers = true;
    _createChewieController();
    setState(() {});

    for (final controller in previous) {
      await controller.dispose();
    }
  }

  void _createChewieController() {
    // final subtitles = [
    //     Subtitle(
    //       index: 0,
    //       start: Duration.zero,
    //       end: const Duration(seconds: 10),
    //       text: 'Hello from subtitles',
    //     ),
    //     Subtitle(
    //       index: 0,
    //       start: const Duration(seconds: 10),
    //       end: const Duration(seconds: 20),
    //       text: 'Whats up? :)',
    //     ),
    //   ];

    final subtitles = [
      Subtitle(
        index: 0,
        start: Duration.zero,
        end: const Duration(seconds: 10),
        text: const TextSpan(
          children: [
            TextSpan(
              text: 'Hello',
              style: TextStyle(color: Colors.red, fontSize: 22),
            ),
            TextSpan(
              text: ' from ',
              style: TextStyle(color: Colors.green, fontSize: 20),
            ),
            TextSpan(
              text: 'subtitles',
              style: TextStyle(color: Colors.blue, fontSize: 18),
            ),
          ],
        ),
      ),
      Subtitle(
        index: 0,
        start: const Duration(seconds: 10),
        end: const Duration(seconds: 20),
        text: 'Whats up? :)',
        // text: const TextSpan(
        //   text: 'Whats up? :)',
        //   style: TextStyle(color: Colors.amber, fontSize: 22, fontStyle: FontStyle.italic),
        // ),
      ),
      Subtitle(
        index: 0,
        start: const Duration(seconds: 20),
        end: const Duration(seconds: 30),
        // Markup like this turns up in real WebVTT and SubRip files, and is
        // rendered without any help from a subtitleBuilder.
        text:
            'Cue text can be <i>italic</i>, <b>bold</b> or '
            '<font color="#ffc107">coloured</font>.',
      ),
    ];

    _chewieController = ChewieController(
      videoPlayerController: _videoPlayerController1,
      autoPlay: true,
      zoomAndPan: true,
      looping: true,

      // Casting. The receiver fetches the URL itself, so it has to be one the
      // TV can reach — not the local data source — and served with CORS
      // headers, which the Google Default Media Receiver requires.
      castController: _castController,
      castMedia: CastMedia(
        url: srcs[currPlayIndex],
        mimeType: srcs[currPlayIndex].endsWith('.m3u8')
            ? 'application/x-mpegURL'
            : 'video/mp4',
        title: 'Chewie demo',
        subtitle: 'Playing from the example app',
      ),
      progressIndicatorDelay: bufferDelay != null
          ? Duration(milliseconds: bufferDelay!)
          : null,

      // A control the app supplies, sitting in the bar beside Chewie's own.
      // See [DemoBookmarkButton] for how it matches whichever skin it is in.
      additionalControls: (_) => const [DemoBookmarkButton()],
      // A real app would list renditions of the same video ('480p', '1080p',
      // ...); the demo uses distinct videos so the switch is visible. The id
      // is opaque to chewie — here it carries the URL of each rendition.
      videoQualities: [
        for (final (index, src) in srcs.indexed)
          VideoQuality(id: src, label: 'Video ${index + 1}'),
      ],
      activeVideoQualityId: srcs[currPlayIndex],
      onVideoQualityChanged: (quality) {
        _chewieController?.swapVideoSource(
          VideoPlayerController.networkUrl(Uri.parse(quality.id as String)),
        );
      },

      additionalOptions: (context) {
        return <OptionItem>[
          OptionItem(
            onTap: (context) => toggleVideo(),
            iconData: Icons.live_tv_sharp,
            title: 'Toggle Video Src',
          ),
        ];
      },
      subtitle: Subtitles(subtitles),
      showSubtitles: true,
      subtitleStyle: const SubtitleStyle(
        textStyle: TextStyle(fontSize: 20, color: Colors.white),
      ),

      // subtitleBuilder replaces the default box entirely, so subtitleStyle no
      // longer applies and cue markup is yours to handle — parseSubtitleMarkup
      // is the same parser chewie uses:
      //
      // subtitleBuilder: (context, dynamic subtitle) => Container(
      //   padding: const EdgeInsets.all(10.0),
      //   child: Text.rich(
      //     subtitle is InlineSpan
      //         ? subtitle
      //         : parseSubtitleMarkup(
      //             subtitle.toString(),
      //             style: const TextStyle(color: Colors.white),
      //           ),
      //   ),
      // ),
      hideControlsTimer: const Duration(seconds: 1),

      // Try playing around with some of these other options:

      // showControls: false,
      // materialProgressColors: ChewieProgressColors(
      //   playedColor: Colors.red,
      //   handleColor: Colors.blue,
      //   backgroundColor: Colors.grey,
      //   bufferedColor: Colors.lightGreen,
      // ),
      // placeholder: Container(
      //   color: Colors.grey,
      // ),
      // autoInitialize: true,
    );
  }

  int currPlayIndex = 0;

  Future<void> toggleVideo() async {
    await _videoPlayerController1.pause();
    currPlayIndex += 1;
    if (currPlayIndex >= srcs.length) {
      currPlayIndex = 0;
    }
    _videoPlayerController1.dispose();
    _videoPlayerController2.dispose();
    _chewieController?.dispose();
    await initializePlayer();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: widget.title,
      theme: AppTheme.light.copyWith(
        platform: _platform ?? Theme.of(context).platform,
      ),
      home: Scaffold(
        appBar: AppBar(title: Text(widget.title)),
        body: Column(
          children: <Widget>[
            Expanded(
              child: Center(
                child:
                    _chewieController != null &&
                        _chewieController!
                            .videoPlayerController
                            .value
                            .isInitialized
                    ? Chewie(controller: _chewieController!)
                    : const Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          CircularProgressIndicator(),
                          SizedBox(height: 20),
                          Text('Loading'),
                        ],
                      ),
              ),
            ),
            TextButton(
              onPressed: () {
                _chewieController?.enterFullScreen();
              },
              child: const Text('Fullscreen'),
            ),
            Row(
              children: <Widget>[
                Expanded(
                  child: TextButton(
                    onPressed: () {
                      setState(() {
                        _videoPlayerController1.pause();
                        _videoPlayerController1.seekTo(Duration.zero);
                        _createChewieController();
                      });
                    },
                    child: const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16.0),
                      child: Text("Landscape Video"),
                    ),
                  ),
                ),
                Expanded(
                  child: TextButton(
                    onPressed: () {
                      setState(() {
                        _videoPlayerController2.pause();
                        _videoPlayerController2.seekTo(Duration.zero);
                        _chewieController = _chewieController!.copyWith(
                          videoPlayerController: _videoPlayerController2,
                          autoPlay: true,
                          looping: true,
                          /* subtitle: Subtitles([
                            Subtitle(
                              index: 0,
                              start: Duration.zero,
                              end: const Duration(seconds: 10),
                              text: 'Hello from subtitles',
                            ),
                            Subtitle(
                              index: 0,
                              start: const Duration(seconds: 10),
                              end: const Duration(seconds: 20),
                              text: 'Whats up? :)',
                            ),
                          ]),
                          subtitleBuilder: (context, subtitle) => Container(
                            padding: const EdgeInsets.all(10.0),
                            child: Text(
                              subtitle,
                              style: const TextStyle(color: Colors.white),
                            ),
                          ), */
                        );
                      });
                    },
                    child: const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16.0),
                      child: Text("Portrait Video"),
                    ),
                  ),
                ),
              ],
            ),
            Row(
              children: <Widget>[
                Expanded(
                  child: TextButton(
                    onPressed: () {
                      setState(() {
                        _platform = TargetPlatform.android;
                      });
                    },
                    child: const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16.0),
                      child: Text("Android controls"),
                    ),
                  ),
                ),
                Expanded(
                  child: TextButton(
                    onPressed: () {
                      setState(() {
                        _platform = TargetPlatform.iOS;
                      });
                    },
                    child: const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16.0),
                      child: Text("iOS controls"),
                    ),
                  ),
                ),
              ],
            ),
            Row(
              children: <Widget>[
                Expanded(
                  child: TextButton(
                    onPressed: () {
                      setState(() {
                        _platform = TargetPlatform.windows;
                      });
                    },
                    child: const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16.0),
                      child: Text("Desktop controls"),
                    ),
                  ),
                ),
              ],
            ),
            if (Theme.of(context).platform == TargetPlatform.android)
              ListTile(
                title: const Text("Delay"),
                subtitle: DelaySlider(
                  delay:
                      _chewieController?.progressIndicatorDelay?.inMilliseconds,
                  onSave: (delay) async {
                    if (delay != null) {
                      bufferDelay = delay == 0 ? null : delay;
                      await initializePlayer();
                    }
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class DelaySlider extends StatefulWidget {
  const DelaySlider({super.key, required this.delay, required this.onSave});

  final int? delay;
  final void Function(int?) onSave;
  @override
  State<DelaySlider> createState() => _DelaySliderState();
}

class _DelaySliderState extends State<DelaySlider> {
  int? delay;
  bool saved = false;

  @override
  void initState() {
    super.initState();
    delay = widget.delay;
  }

  @override
  Widget build(BuildContext context) {
    const int max = 1000;
    return ListTile(
      title: Text(
        "Progress indicator delay ${delay != null ? "${delay.toString()} MS" : ""}",
      ),
      subtitle: Slider(
        value: delay != null ? (delay! / max) : 0,
        onChanged: (value) async {
          delay = (value * max).toInt();
          setState(() {
            saved = false;
          });
        },
      ),
      trailing: IconButton(
        icon: const Icon(Icons.save),
        onPressed: saved
            ? null
            : () {
                widget.onSave(delay);
                setState(() {
                  saved = true;
                });
              },
      ),
    );
  }
}
