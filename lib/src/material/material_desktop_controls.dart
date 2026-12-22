import 'dart:async';

import 'package:chewie/src/animated_play_pause.dart';
import 'package:chewie/src/cast/chewie_cast_controller.dart';
import 'package:chewie/src/cast/chewie_playback_target.dart';
import 'package:chewie/src/cast/widgets/cast_button.dart';
import 'package:chewie/src/center_play_button.dart';
import 'package:chewie/src/chewie_player.dart';
import 'package:chewie/src/chewie_progress_colors.dart';
import 'package:chewie/src/helpers/seek_indicator_mixin.dart';
import 'package:chewie/src/helpers/utils.dart';
import 'package:chewie/src/material/material_progress_bar.dart';
import 'package:chewie/src/material/widgets/audio_track_dialog.dart';
import 'package:chewie/src/material/widgets/options_dialog.dart';
import 'package:chewie/src/material/widgets/playback_speed_dialog.dart';
import 'package:chewie/src/models/chewie_control_style.dart';
import 'package:chewie/src/material/widgets/subtitle_track_dialog.dart';
import 'package:chewie/src/material/widgets/video_quality_dialog.dart';
import 'package:chewie/src/models/audio_track.dart';
import 'package:chewie/src/models/option_item.dart';
import 'package:chewie/src/models/subtitle_model.dart';
import 'package:chewie/src/models/subtitle_track.dart';
import 'package:chewie/src/models/video_quality.dart';
import 'package:chewie/src/notifiers/index.dart';
import 'package:chewie/src/seek_indicator.dart';
import 'package:chewie/src/subtitle_overlay.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

class MaterialDesktopControls extends StatefulWidget {
  const MaterialDesktopControls({this.showPlayButton = true, super.key});

  final bool showPlayButton;

  @override
  State<StatefulWidget> createState() {
    return _MaterialDesktopControlsState();
  }
}

class _MaterialDesktopControlsState extends State<MaterialDesktopControls>
    with SingleTickerProviderStateMixin, SeekIndicatorStateMixin {
  late PlayerNotifier notifier;
  late VideoPlayerValue _latestValue;
  double? _latestVolume;
  bool _volumeHovered = false;
  bool _volumeDragging = false;
  bool _volumeFocused = false;
  // Shown during a drag: a cast receiver reports the new volume only once it
  // has applied it, which would make the thumb lag behind the pointer.
  double _dragVolume = 0;
  Timer? _hideTimer;
  Timer? _initTimer;
  late var _subtitlesPosition = Duration.zero;
  bool _subtitleOn = false;
  Timer? _showAfterExpandCollapseTimer;
  bool _dragging = false;
  bool _displayTapped = false;
  Timer? _bufferingDisplayTimer;
  bool _displayBufferingIndicator = false;

  /// Whether to draw the buffering spinner.
  ///
  /// Not while playback is remote — a cast session, or AirPlay and anything
  /// else reported through `externalPlayback`. The phone is a remote control
  /// rather than a video surface then, whatever is showing the video reports
  /// its own loading state on the screen the viewer is actually watching, and
  /// a spinner over the overlay is noise on top of a picture nobody is
  /// looking at.
  bool get _showBufferingIndicator =>
      _displayBufferingIndicator && !chewieController.isPlaybackRemote;

  /// Whether the video has played to its end.
  ///
  /// A live stream is never finished. Its position runs up to the end of the
  /// window that is currently buffered, so the check below would read as the
  /// video ending: the centre button would turn into a replay button (#837,
  /// #894).
  bool get _isFinished =>
      !chewieController.isLive &&
      _latestValue.position >= _latestValue.duration &&
      _latestValue.duration.inSeconds > 0;

  final barHeight = 48.0 * 1.5;
  final marginSize = 5.0;

  late VideoPlayerController controller;
  ChewieController? _chewieController;
  late final FocusNode _focusNode;

  /// The cast controller we are subscribed to, remembered separately so we
  /// unsubscribe from the same object we subscribed to even when the
  /// [ChewieController] is swapped out from under us.
  ChewieCastController? _subscribedCast;

  /// The external-playback signal we are subscribed to, remembered for the
  /// same reason as [_subscribedCast].
  ValueListenable<bool>? _subscribedExternalPlayback;

  ChewieCastController? get _castController =>
      _chewieController?.castController;

  /// Local player or cast receiver, whichever currently has the video.
  ChewiePlaybackTarget get _playback => chewieController.playback;

  // We know that _chewieController is set in didChangeDependencies
  ChewieController get chewieController => _chewieController!;

  // Hides the mouse cursor along with the controls while idle in fullscreen.
  MouseCursor get _idleCursor =>
      chewieController.hideCursorInFullScreen &&
          chewieController.isFullScreen &&
          notifier.hideStuff
      ? SystemMouseCursors.none
      : MouseCursor.defer;

  @override
  void initState() {
    super.initState();
    _focusNode = FocusNode();
    _focusNode.requestFocus();
    notifier = Provider.of<PlayerNotifier>(context, listen: false);
  }

  void _handleKeyPress(KeyEvent event) {
    if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.space) {
      _playPause();
    } else if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.arrowRight) {
      _seekForward();
    } else if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      _seekBackward();
    } else if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape) {
      if (chewieController.isFullScreen) {
        _onExpandCollapse();
      }
    } else if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.keyF) {
      if (chewieController.allowFullScreen) {
        _onExpandCollapse();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_latestValue.hasError) {
      return chewieController.errorBuilder?.call(
            context,
            chewieController.videoPlayerController.value.errorDescription!,
          ) ??
          const Center(child: Icon(Icons.error, color: Colors.white, size: 42));
    }

    return KeyboardListener(
      focusNode: _focusNode,
      onKeyEvent: _handleKeyPress,
      child: MouseRegion(
        cursor: _idleCursor,
        onHover: (_) {
          _focusNode.requestFocus();
          _cancelAndRestartTimer();
        },
        child: GestureDetector(
          onTap: () {
            _playPause();
            _cancelAndRestartTimer();
          },
          child: AbsorbPointer(
            absorbing: notifier.hideStuff,
            child: Stack(
              children: [
                if (_showBufferingIndicator)
                  _chewieController?.bufferingBuilder?.call(context) ??
                      const Center(child: CircularProgressIndicator())
                else
                  _buildHitArea(),
                Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: <Widget>[
                    Transform.translate(
                      offset: Offset(
                        0.0,
                        notifier.hideStuff ? barHeight * 0.8 : 0.0,
                      ),
                      child: _buildSubtitleLayer(context),
                    ),
                    _buildBottomBar(context),
                  ],
                ),
                if (chewieController.showSeekIndicator)
                  SeekIndicator(
                    show: seekIndicatorVisible,
                    forward: seekIndicatorForward,
                    seconds: seekIndicatorSeconds,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _dispose() {
    controller.removeListener(_updateState);
    _subscribedCast?.removeListener(_updateState);
    _subscribedCast = null;
    _subscribedExternalPlayback?.removeListener(_updateState);
    _subscribedExternalPlayback = null;
    chewieController.removeListener(_onChewieControllerChanged);
    _hideTimer?.cancel();
    _initTimer?.cancel();
    _showAfterExpandCollapseTimer?.cancel();
    disposeSeekIndicator();
  }

  @override
  void didChangeDependencies() {
    final oldController = _chewieController;
    _chewieController = ChewieController.of(context);
    controller = chewieController.videoPlayerController;
    _latestValue = chewieController.playback.value;

    if (oldController != chewieController) {
      _dispose();
      _initialize();
    }

    super.didChangeDependencies();
  }

  Widget _buildSubtitleToggle({IconData? icon, bool isPadded = false}) {
    return IconButton(
      padding: isPadded ? const EdgeInsets.all(8.0) : EdgeInsets.zero,
      icon: Icon(icon, color: _subtitleOn ? Colors.white : Colors.grey[700]),
      onPressed: _onSubtitleTap,
    );
  }

  Widget _buildOptionsButton({IconData? icon, bool isPadded = false}) {
    final options = <OptionItem>[
      OptionItem(
        onTap: (context) async {
          Navigator.pop(context);
          _onSpeedButtonTap();
        },
        iconData: Icons.speed,
        title:
            chewieController.optionsTranslation?.playbackSpeedButtonText ??
            'Playback speed',
      ),
      if (chewieController.hasVideoQualities)
        OptionItem(
          onTap: (context) async {
            Navigator.pop(context);
            _onQualityButtonTap();
          },
          iconData: Icons.high_quality_outlined,
          title:
              chewieController.optionsTranslation?.qualityButtonText ??
              'Quality',
        ),
      if (chewieController.hasAudioTracks)
        OptionItem(
          onTap: (context) async {
            Navigator.pop(context);
            await _onAudioTrackButtonTap();
          },
          iconData: Icons.audiotrack_outlined,
          title: 'Audio',
        ),
      if (chewieController.hasSubtitleTracks)
        OptionItem(
          onTap: (context) async {
            Navigator.pop(context);
            await _onSubtitleTrackButtonTap();
          },
          iconData: Icons.subtitles_outlined,
          title:
              chewieController.optionsTranslation?.subtitlesButtonText ??
              'Subtitles',
        ),
    ];

    if (chewieController.additionalOptions != null &&
        chewieController.additionalOptions!(context).isNotEmpty) {
      options.addAll(chewieController.additionalOptions!(context));
    }

    return AnimatedOpacity(
      opacity: notifier.hideStuff ? 0.0 : 1.0,
      duration: const Duration(milliseconds: 250),
      child: IconButton(
        padding: isPadded ? const EdgeInsets.all(8.0) : EdgeInsets.zero,
        onPressed: () async {
          _hideTimer?.cancel();

          if (chewieController.optionsBuilder != null) {
            await chewieController.optionsBuilder!(context, options);
          } else {
            await showModalBottomSheet<OptionItem>(
              context: context,
              isScrollControlled: true,
              useRootNavigator: chewieController.useRootNavigator,
              builder: (context) => OptionsDialog(
                options: options,
                cancelButtonText:
                    chewieController.optionsTranslation?.cancelButtonText,
              ),
            );
          }

          if (_latestValue.isPlaying) {
            _startHideTimer();
          }
        },
        icon: Icon(icon ?? Icons.more_vert, color: Colors.white),
      ),
    );
  }

  /// Picks the right subtitle source: a streaming [ChewieController.liveSubtitle]
  /// (for sources like HLS that emit cues over time) when present, otherwise
  /// the static [ChewieController.subtitle] cue list.
  Widget _buildSubtitleLayer(BuildContext context) {
    if (!_subtitleOn) return const SizedBox();

    final usesLiveCues =
        chewieController.hasSubtitleTracks || chewieController.subtitle == null;
    if (usesLiveCues) {
      return ValueListenableBuilder<String?>(
        valueListenable: chewieController.liveSubtitle,
        builder: (context, text, _) {
          if (text == null || text.isEmpty) return const SizedBox();
          return SubtitleOverlay(
            chewieController: chewieController,
            margin: EdgeInsets.all(marginSize),
            text: text,
          );
        },
      );
    }

    return _buildSubtitles(context, chewieController.subtitle!);
  }

  Widget _buildSubtitles(BuildContext context, Subtitles subtitles) {
    if (!_subtitleOn) {
      return const SizedBox();
    }
    final currentSubtitle = subtitles.getByPosition(_subtitlesPosition);
    if (currentSubtitle.isEmpty) {
      return const SizedBox();
    }

    return SubtitleOverlay(
      chewieController: chewieController,
      margin: EdgeInsets.all(marginSize),
      text: currentSubtitle.first!.text,
    );
  }

  AnimatedOpacity _buildBottomBar(BuildContext context) {
    final iconColor = Theme.of(context).textTheme.labelLarge!.color;

    return AnimatedOpacity(
      opacity: notifier.hideStuff ? 0.0 : 1.0,
      duration: const Duration(milliseconds: 300),
      child: Container(
        height: barHeight + (chewieController.isFullScreen ? 20.0 : 0),
        padding: EdgeInsets.only(
          bottom: chewieController.isFullScreen ? 10.0 : 15,
        ),
        child: SafeArea(
          bottom: chewieController.isFullScreen,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            verticalDirection: VerticalDirection.up,
            children: [
              Flexible(
                child: Row(
                  children: <Widget>[
                    _buildPlayPause(controller),
                    if (chewieController.allowMuting)
                      _buildMuteButton(controller),
                    if (chewieController.isLive)
                      const Expanded(child: Text('LIVE'))
                    else
                      // Expanded so the label absorbs extra controls instead
                      // of overflowing, and is the only flex child: next to a
                      // Spacer, a loose Flexible left half the free space
                      // unused and pushed the controls toward the middle.
                      Expanded(
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: _buildPosition(iconColor),
                        ),
                      ),
                    if (chewieController.additionalControls != null)
                      ChewieControlStyle(
                        iconSize: 24,
                        iconColor: Colors.white,
                        padding: EdgeInsets.zero,
                        decorate: (child) => SizedBox(
                          width: kMinInteractiveDimension,
                          height: kMinInteractiveDimension,
                          child: Center(child: child),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: chewieController.additionalControls!(
                            context,
                          ),
                        ),
                      ),
                    if (_castController != null &&
                        chewieController.allowCasting)
                      SizedBox(
                        // The buttons either side are IconButtons, which
                        // default to a 48x48 tap target with the icon centred.
                        // Matching that keeps the cast icon on the same
                        // baseline instead of sitting lower and looking larger.
                        width: kMinInteractiveDimension,
                        height: kMinInteractiveDimension,
                        child: Center(
                          child: CastButton(
                            castController: _castController!,
                            translations: chewieController.castTranslations,
                            useRootNavigator: chewieController.useRootNavigator,
                            cancelButtonText: chewieController
                                .optionsTranslation
                                ?.cancelButtonText,
                            padding: EdgeInsets.zero,
                            onMenuOpened: () => _hideTimer?.cancel(),
                            onMenuClosed: () {
                              if (_latestValue.isPlaying) _startHideTimer();
                            },
                          ),
                        ),
                      ),
                    if (chewieController.showControls &&
                        ((chewieController.subtitle?.isNotEmpty ?? false) ||
                            chewieController.hasSubtitleTracks))
                      _buildSubtitleToggle(icon: Icons.subtitles),
                    if (chewieController.showOptions)
                      _buildOptionsButton(icon: Icons.settings),
                    if (chewieController.allowFullScreen) _buildExpandButton(),
                  ],
                ),
              ),
              if (!chewieController.isLive)
                Expanded(
                  child: Container(
                    padding: EdgeInsets.only(
                      right: 20,
                      left: 20,
                      bottom: chewieController.isFullScreen ? 5.0 : 0,
                    ),
                    child: Row(children: [_buildProgressBar()]),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  GestureDetector _buildExpandButton() {
    return GestureDetector(
      onTap: _onExpandCollapse,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: AnimatedOpacity(
          opacity: notifier.hideStuff ? 0.0 : 1.0,
          duration: const Duration(milliseconds: 300),
          child: Container(
            height: barHeight + (chewieController.isFullScreen ? 15.0 : 0),
            margin: const EdgeInsets.only(right: 12.0),
            padding: const EdgeInsets.only(left: 8.0, right: 8.0),
            child: Center(
              child: Icon(
                chewieController.isFullScreen
                    ? Icons.fullscreen_exit
                    : Icons.fullscreen,
                color: Colors.white,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHitArea() {
    // Nothing to sit on while playback is remote: the video surface is the
    // casting or AirPlay overlay by then, and these buttons would cover it -
    // invisibly still taking its taps if they were merely faded out. The
    // control bar keeps play/pause and the progress bar for driving whatever
    // is playing.
    if (chewieController.isPlaybackRemote) return const SizedBox.expand();

    final bool isFinished = _isFinished;
    final bool showPlayButton =
        widget.showPlayButton && !_dragging && !notifier.hideStuff;

    // Double-clicking the video toggles fullscreen, like the YouTube
    // desktop player.
    final bool doubleTapToggleFullScreen =
        chewieController.allowDoubleTapToggleFullScreen &&
        chewieController.allowFullScreen;

    return GestureDetector(
      onTap: () {
        if (_latestValue.isPlaying) {
          if (_chewieController?.pauseOnBackgroundTap ?? false) {
            _playPause();
            _cancelAndRestartTimer();
          } else {
            if (_displayTapped) {
              setState(() {
                notifier.hideStuff = true;
              });
            } else {
              _cancelAndRestartTimer();
            }
          }
        } else {
          _playPause();

          setState(() {
            notifier.hideStuff = true;
          });
        }
      },
      onDoubleTap: doubleTapToggleFullScreen ? _onExpandCollapse : null,
      child: CenterPlayButton(
        backgroundColor: Colors.black54,
        iconColor: Colors.white,
        isFinished: isFinished,
        isPlaying: _latestValue.isPlaying,
        show: showPlayButton,
        onPressed: _playPause,
      ),
    );
  }

  Future<void> _onSpeedButtonTap() async {
    _hideTimer?.cancel();

    final chosenSpeed = await showModalBottomSheet<double>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: chewieController.useRootNavigator,
      builder: (context) => PlaybackSpeedDialog(
        speeds: chewieController.playbackSpeeds,
        selected: _latestValue.playbackSpeed,
      ),
    );

    if (chosenSpeed != null) {
      _playback.setPlaybackSpeed(chosenSpeed);
    }

    if (_latestValue.isPlaying) {
      _startHideTimer();
    }
  }

  Future<void> _onQualityButtonTap() async {
    _hideTimer?.cancel();

    final chosenQuality = await showModalBottomSheet<VideoQuality>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: chewieController.useRootNavigator,
      builder: (context) => VideoQualityDialog(
        qualities: chewieController.videoQualities,
        selectedId: chewieController.activeVideoQualityId,
      ),
    );

    if (chosenQuality != null) {
      chewieController.selectVideoQuality(chosenQuality);
    }

    if (_latestValue.isPlaying) {
      _startHideTimer();
    }
  }

  /// The mute button, plus a volume slider that slides out next to it while
  /// the pointer hovers it, a drag on it is still in progress, or it has
  /// keyboard focus.
  Widget _buildMuteButton(VideoPlayerController controller) {
    final volume = _volumeDragging ? _dragVolume : _latestValue.volume;
    final expanded = _volumeHovered || _volumeDragging || _volumeFocused;

    return MouseRegion(
      onEnter: (_) => setState(() => _volumeHovered = true),
      onExit: (_) {
        setState(() => _volumeHovered = false);
        if (!_volumeDragging) _cancelAndRestartTimer();
      },
      child: AnimatedOpacity(
        opacity: notifier.hideStuff ? 0.0 : 1.0,
        duration: const Duration(milliseconds: 300),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            GestureDetector(
              onTap: () {
                _cancelAndRestartTimer();
                final playback = _playback;

                if (_latestValue.volume == 0) {
                  playback.setVolume(_latestVolume ?? 0.5);
                } else {
                  _latestVolume = playback.value.volume;
                  playback.setVolume(0.0);
                }
              },
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: SizedBox(
                  height: barHeight,
                  child: Icon(
                    volume == 0
                        ? Icons.volume_off
                        : volume < 0.5
                        ? Icons.volume_down
                        : Icons.volume_up,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
            ClipRect(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOut,
                width: expanded ? _volumeSliderWidth : 0,
                height: barHeight,
                child: OverflowBox(
                  alignment: AlignmentDirectional.centerStart,
                  minWidth: _volumeSliderWidth,
                  maxWidth: _volumeSliderWidth,
                  child: _buildVolumeSlider(volume),
                ),
              ),
            ),
            const SizedBox(width: 15.0),
          ],
        ),
      ),
    );
  }

  static const _volumeSliderWidth = 72.0;

  Widget _buildVolumeSlider(double volume) {
    return SliderTheme(
      data: SliderTheme.of(context).copyWith(
        trackHeight: 3,
        activeTrackColor: Colors.white,
        inactiveTrackColor: Colors.white30,
        thumbColor: Colors.white,
        overlayColor: Colors.white24,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
        trackShape: const RoundedRectSliderTrackShape(),
        showValueIndicator: ShowValueIndicator.never,
      ),
      // Tab can reach the slider even while it is collapsed: open it while it
      // holds focus so the keyboard user sees what the arrow keys change.
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (focused) {
          setState(() => _volumeFocused = focused);
          if (focused) {
            _cancelAndRestartTimer();
          } else if (_latestValue.isPlaying) {
            _hideTimer?.cancel();
            _startHideTimer();
          }
        },
        child: Slider(
          value: volume.clamp(0.0, 1.0),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          onChangeStart: (value) {
            _hideTimer?.cancel();
            // Remember the level before the drag, so unmuting after dragging
            // down to zero brings it back instead of the 0.5 fallback.
            if (_latestValue.volume > 0) _latestVolume = _latestValue.volume;
            setState(() {
              _volumeDragging = true;
              _dragVolume = value;
            });
          },
          onChanged: (value) {
            setState(() => _dragVolume = value);
            _playback.setVolume(value);
          },
          onChangeEnd: (value) {
            setState(() => _volumeDragging = false);
            _cancelAndRestartTimer();
          },
        ),
      ),
    );
  }

  GestureDetector _buildPlayPause(VideoPlayerController controller) {
    return GestureDetector(
      onTap: _playPause,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Container(
          height: barHeight,
          color: Colors.transparent,
          margin: const EdgeInsets.only(left: 8.0, right: 4.0),
          padding: const EdgeInsets.only(left: 12.0, right: 12.0),
          child: AnimatedPlayPause(
            playing: _latestValue.isPlaying,
            color: Colors.white,
          ),
        ),
      ),
    );
  }

  Widget _buildPosition(Color? iconColor) {
    final position = _latestValue.position;
    final duration = _latestValue.duration;

    return Text(
      '${formatDuration(position)} / ${formatDuration(duration)}',
      style: const TextStyle(fontSize: 14.0, color: Colors.white),
    );
  }

  void _onSubtitleTap() {
    final controller = chewieController;
    // With selectable tracks, toggling also drives the track selection so the
    // host can start/stop producing cues.
    if (controller.hasSubtitleTracks) {
      if (_subtitleOn) {
        controller.selectSubtitleTrack(null);
        setState(() => _subtitleOn = false);
      } else {
        controller.selectSubtitleTrack(_activeTrackOrDefault());
        setState(() => _subtitleOn = true);
      }
      return;
    }
    setState(() {
      _subtitleOn = !_subtitleOn;
    });
  }

  Future<void> _onAudioTrackButtonTap() async {
    _hideTimer?.cancel();

    final track = await showModalBottomSheet<AudioTrack>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: chewieController.useRootNavigator,
      builder: (context) => AudioTrackDialog(
        tracks: chewieController.audioTracks,
        selectedId: chewieController.activeAudioTrackId,
      ),
    );

    if (track != null) {
      chewieController.selectAudioTrack(track);
    }

    if (_latestValue.isPlaying) {
      _startHideTimer();
    }
  }

  SubtitleTrack? _activeTrackOrDefault() {
    final tracks = chewieController.subtitleTracks;
    if (tracks.isEmpty) return null;
    final activeId = chewieController.activeSubtitleTrackId;
    for (final track in tracks) {
      if (track.id == activeId) return track;
    }
    return tracks.first;
  }

  Future<void> _onSubtitleTrackButtonTap() async {
    _hideTimer?.cancel();

    final choice = await showModalBottomSheet<SubtitleTrackChoice>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: chewieController.useRootNavigator,
      builder: (context) => SubtitleTrackDialog(
        tracks: chewieController.subtitleTracks,
        selectedId: chewieController.activeSubtitleTrackId,
        offLabel:
            chewieController.optionsTranslation?.subtitlesButtonText != null
            ? '${chewieController.optionsTranslation!.subtitlesButtonText} — off'
            : 'Off',
      ),
    );

    if (choice != null) {
      chewieController.selectSubtitleTrack(choice.track);
      setState(() => _subtitleOn = choice.track != null);
    }

    if (_latestValue.isPlaying) {
      _startHideTimer();
    }
  }

  void _cancelAndRestartTimer() {
    _hideTimer?.cancel();
    _startHideTimer();

    setState(() {
      notifier.hideStuff = false;
      _displayTapped = true;
    });
  }

  Future<void> _initialize() async {
    _subtitleOn =
        (chewieController.showSubtitles &&
            (chewieController.subtitle?.isNotEmpty ?? false)) ||
        chewieController.activeSubtitleTrackId != null;
    controller.addListener(_updateState);
    // Follow the receiver too: while casting it, not the local player, is what
    // reports position and play state.
    _subscribedCast = chewieController.castController
      ?..addListener(_updateState);
    // And whatever else took the video off this device, so the controls stop
    // drawing over a surface the viewer is not watching.
    _subscribedExternalPlayback = chewieController.externalPlayback
      ?..addListener(_updateState);
    chewieController.addListener(_onChewieControllerChanged);

    _updateState();

    if (controller.value.isPlaying || chewieController.autoPlay) {
      _startHideTimer();
    }

    if (chewieController.showControlsOnInitialize) {
      _initTimer = Timer(const Duration(milliseconds: 200), () {
        setState(() {
          notifier.hideStuff = false;
        });
      });
    }
  }

  void _onExpandCollapse() {
    setState(() {
      notifier.hideStuff = true;
    });

    chewieController.toggleFullScreen();

    _showAfterExpandCollapseTimer = Timer(
      const Duration(milliseconds: 300),
      () {
        setState(() {
          _cancelAndRestartTimer();
        });
      },
    );
  }

  void _playPause() {
    final playback = _playback;

    if (playback.value.isPlaying) {
      setState(() {
        notifier.hideStuff = false;
      });

      _hideTimer?.cancel();
      playback.pause();
    } else {
      _cancelAndRestartTimer();

      // Only the local player has an uninitialized state to recover from — a
      // receiver is either loaded or there is no session.
      if (!playback.isRemote && !controller.value.isInitialized) {
        controller.initialize().then((_) {
          //[VideoPlayerController.play] If the video is at the end, this method starts playing from the beginning
          controller.play();
        });
      } else {
        //[VideoPlayerController.play] If the video is at the end, this method starts playing from the beginning
        playback.play();
      }
    }
  }

  void _startHideTimer() {
    // While casting the phone is a remote control, not a video surface: there
    // is nothing behind the controls worth revealing, and hiding them costs the
    // user a tap, because the first one only brings them back.
    if (chewieController.isPlaybackRemote) return;
    final hideControlsTimer = chewieController.hideControlsTimer.isNegative
        ? ChewieController.defaultHideControlsTimer
        : chewieController.hideControlsTimer;
    _hideTimer = Timer(hideControlsTimer, () {
      // Keep the bar up while the volume slider is open and in use.
      if (_volumeHovered || _volumeDragging || _volumeFocused) return;
      setState(() {
        notifier.hideStuff = true;
      });
    });
  }

  void _bufferingTimerTimeout() {
    _displayBufferingIndicator = true;
    if (mounted) {
      setState(() {});
    }
  }

  /// Shows the controls without marking widgets dirty in the middle of a build.
  ///
  /// [_updateState] runs from `didChangeDependencies` as well as from player
  /// notifications, and the [PlayerNotifier] lives above this widget: setting
  /// it during a build marks an ancestor dirty, which the framework rejects.
  /// Reachable whenever a cast session is already live when this widget is
  /// built, which happens because senders outlive the screens that make them.
  void _revealControls() {
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) notifier.hideStuff = false;
      });
      return;
    }

    notifier.hideStuff = false;
  }

  void _updateState() {
    if (!mounted) return;

    final playback = _playback;
    // A session starting must not leave the controls hidden behind an
    // AbsorbPointer that swallows the next tap.
    if (playback.isRemote && notifier.hideStuff) {
      _revealControls();
    }

    // The Android buffering workaround in getIsBuffering only applies to the
    // local plugin; a receiver reports its own state honestly.
    final bool buffering = playback.isRemote
        ? playback.value.isBuffering
        : getIsBuffering(controller);

    // display the progress bar indicator only after the buffering delay if it has been set
    if (chewieController.progressIndicatorDelay != null) {
      if (buffering) {
        _bufferingDisplayTimer ??= Timer(
          chewieController.progressIndicatorDelay!,
          _bufferingTimerTimeout,
        );
      } else {
        _bufferingDisplayTimer?.cancel();
        _bufferingDisplayTimer = null;
        _displayBufferingIndicator = false;
      }
    } else {
      _displayBufferingIndicator = buffering;
    }

    // Play/pause can also come from outside these controls (hardware media
    // keys handled by the browser, MediaSession): reveal the controls the same
    // way _playPause does, so the state change is visible either way.
    if (_latestValue.isPlaying != playback.value.isPlaying) {
      if (playback.value.isPlaying) {
        _cancelAndRestartTimer();
      } else {
        _revealControls();
        _hideTimer?.cancel();
      }
    }

    setState(() {
      _latestValue = playback.value;
      _subtitlesPosition = playback.value.position;
    });
  }

  // Keeps the subtitle toggle in sync when the host drives track selection
  // programmatically (e.g. selectSubtitleTrack / setSubtitleTracks) rather than
  // through the UI: those notify [chewieController], not the video controller.
  void _onChewieControllerChanged() {
    if (!mounted || !chewieController.hasSubtitleTracks) return;
    final bool shouldBeOn = chewieController.activeSubtitleTrackId != null;
    if (shouldBeOn != _subtitleOn) {
      setState(() => _subtitleOn = shouldBeOn);
    }
  }

  void _seekBackward() {
    _seekRelative(-chewieController.keyboardSeekDuration);
    _bumpSeekIndicator(forward: false);
  }

  void _seekForward() {
    _seekRelative(chewieController.keyboardSeekDuration);
    _bumpSeekIndicator(forward: true);
  }

  /// Shows the YouTube-style seek indicator and accumulates the seeked amount
  /// while the user keeps pressing in the same direction. Pressing the opposite
  /// direction (or after it has faded out) resets the counter.
  void _bumpSeekIndicator({required bool forward}) {
    if (!chewieController.showSeekIndicator) return;

    bumpSeekIndicator(
      forward: forward,
      stepSeconds: chewieController.keyboardSeekDuration.inSeconds,
    );
  }

  void _seekRelative(Duration relativeSeek) {
    _cancelAndRestartTimer();
    final playback = _playback;
    final position = _latestValue.position + relativeSeek;
    final duration = _latestValue.duration;

    if (position < Duration.zero) {
      playback.seekTo(Duration.zero);
    } else if (position > duration) {
      playback.seekTo(duration);
    } else {
      playback.seekTo(position);
    }
  }

  Widget _buildProgressBar() {
    return Expanded(
      child: MaterialVideoProgressBar(
        controller,
        chapters: chewieController.chapters,
        playback: _playback,
        onDragStart: () {
          setState(() {
            _dragging = true;
          });

          _hideTimer?.cancel();
        },
        onDragUpdate: () {
          _hideTimer?.cancel();
        },
        onDragEnd: () {
          setState(() {
            _dragging = false;
          });

          _startHideTimer();
        },
        colors:
            chewieController.materialProgressColors ??
            ChewieProgressColors(
              playedColor: Theme.of(context).colorScheme.secondary,
              handleColor: Theme.of(context).colorScheme.secondary,
              bufferedColor: Theme.of(
                context,
              ).colorScheme.surface.withValues(alpha: 0.5),
              backgroundColor: Theme.of(
                context,
              ).disabledColor.withValues(alpha: 0.5),
            ),
        draggableProgressBar: chewieController.draggableProgressBar,
      ),
    );
  }
}
