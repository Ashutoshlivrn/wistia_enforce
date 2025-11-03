library wistia_enforce;

import 'dart:async';
import 'dart:convert';
import 'package:better_player_plus/better_player_plus.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

// Enum for managing the player's state more cleanly.
enum _PlayerStatus {
  loading,
  awaitingResume,
  playing,
  error,
}

/// A Flutter widget that plays Wistia videos with enforced watch time.
///
/// This player fetches video data from Wistia, enforces watch-time rules,
/// and provides callbacks for tracking progress and handling events.
class WistiaEnforcePlayer extends StatefulWidget {
  /// The unique identifier for the Wistia media.
  final String mediaId;

  /// The minimum time in seconds the user must watch the video.
  final double requiredWatchTime;

  /// The number of seconds the user has already watched.
  final double previouslyWatchedTime;

  /// Determines if playback restrictions are active.
  /// If `true`, seeking forward is disabled until the required watch time is met.
  final bool stopSeeking;

  /// The interval in seconds for the `onProgressUpdate` callback. Defaults to 5.
  final int progressUpdateInterval;

  /// A callback that fires periodically as the video plays.
  /// Provides the remaining time to watch and whether the enforcement condition is met.
  final void Function(int remainingTime, bool isEnforcementMet)? onProgress;

  /// A callback that fires at `progressUpdateInterval` of new watch time.
  /// Use this to save the user's progress to a backend.
  final Future<void> Function(int secondsWatched)? onProgressUpdate;

  /// A callback that fires once when the `requiredWatchTime` has been reached.
  final VoidCallback? onEnforcementTimeReached;

  /// A callback for handling exceptions during video fetching or playback.
  final void Function(String error)? onError;

  const WistiaEnforcePlayer({
    super.key,
    required this.mediaId,
    this.requiredWatchTime = 0,
    this.previouslyWatchedTime = 0,
    this.stopSeeking = false,
    this.progressUpdateInterval = 5,
    this.onProgress,
    this.onProgressUpdate,
    this.onEnforcementTimeReached,
    this.onError,
  });

  @override
  State<WistiaEnforcePlayer> createState() => _WistiaEnforcePlayerState();
}

class _WistiaEnforcePlayerState extends State<WistiaEnforcePlayer> {
  late BetterPlayerController _betterPlayerController;
  final GlobalKey _betterPlayerKey = GlobalKey();

  // State Management
  _PlayerStatus _status = _PlayerStatus.loading;
  late Future<Map<String, dynamic>?> _videoDataFuture;
  double _aspectRatio = 16 / 9;

  // Progress Tracking
  double _currentWatchedSeconds = 0;
  double _seekableHeadSeconds = 0;
  double _furthestWatchedSeconds = 0;
  int _lastProgressUpdateSecond = -1;
  int _furthestProgressUpdateSecond = 0;

  // Flags
  bool _isEnforcementMet = false;
  bool _isPlaying = false;
  bool _isProgressFrozen = false;

  @override
  void initState() {
    super.initState();
    _initializeState();
    _videoDataFuture = _WistiaApiService.fetchVideoData(widget.mediaId, _handleError);
  }

  /// Initializes the component's state from the widget properties.
  void _initializeState() {
    _currentWatchedSeconds = widget.previouslyWatchedTime;
    _seekableHeadSeconds = _currentWatchedSeconds;
    _furthestWatchedSeconds = _currentWatchedSeconds;
    _furthestProgressUpdateSecond = _currentWatchedSeconds.floor();

    // Determine the initial player status.
    if (widget.stopSeeking) {
      if (widget.previouslyWatchedTime >= widget.requiredWatchTime) {
        _isEnforcementMet = true;
        _status = _PlayerStatus.playing;
      } else if (widget.previouslyWatchedTime > 0) {
        _status = _PlayerStatus.awaitingResume;
      } else {
        _status = _PlayerStatus.playing;
      }
    } else {
      _status = _PlayerStatus.playing;
    }

    // Fire the initial progress event.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final initialRemaining = ((widget.requiredWatchTime - _currentWatchedSeconds)
              .clamp(0, widget.requiredWatchTime))
          .ceil();
      widget.onProgress?.call(initialRemaining, _isEnforcementMet);
    });
  }

  void _handleError(String error) {
    if (mounted) {
      setState(() {
        _status = _PlayerStatus.error;
      });
      widget.onError?.call(error);
      debugPrint("WistiaEnforcePlayer Error: $error");
    }
  }

  /// Initializes the BetterPlayerController with the video data.
  void _initPlayer(Map<String, dynamic> videoData, {double startAt = 0}) {
    final String videoUrl = videoData['url'];
    _aspectRatio = videoData['aspectRatio'];

    final dataSource = BetterPlayerDataSource(
      BetterPlayerDataSourceType.network,
      videoUrl,
    );

    _betterPlayerController = BetterPlayerController(
      BetterPlayerConfiguration(
        startAt: Duration(seconds: startAt.toInt()),
        autoPlay: false,
        allowedScreenSleep: false,
        autoDispose: true,
        aspectRatio: _aspectRatio,
        controlsConfiguration: BetterPlayerControlsConfiguration(
          enableSkips: !widget.stopSeeking,
          enableProgressBar: true,
        ),
        showPlaceholderUntilPlay: true,
      ),
      betterPlayerDataSource: dataSource,
    );

    _betterPlayerController.addEventsListener(_handlePlayerEvent);
    _betterPlayerController.setBetterPlayerGlobalKey(_betterPlayerKey);
  }

  /// Main event handler for the BetterPlayer.
  void _handlePlayerEvent(BetterPlayerEvent event) {
    switch (event.betterPlayerEventType) {
      case BetterPlayerEventType.play:
        _isPlaying = true;
        break;
      case BetterPlayerEventType.pause:
      case BetterPlayerEventType.finished:
        _isPlaying = false;
        break;
      case BetterPlayerEventType.progress:
        _handleProgressEvent(event);
        break;
      case BetterPlayerEventType.exception:
        _handleError("Playback error: ${event.parameters}");
        break;
      default:
        break;
    }
  }

  /// Handles video progress to enforce watch time and track progress.
  void _handleProgressEvent(BetterPlayerEvent event) {
    final position = event.parameters?["progress"] as Duration?;
    if (position == null) return;

    final currentSecond = position.inSeconds.toDouble();

    // Block seeking forward if enforcement is active.
    if (widget.stopSeeking && currentSecond > _seekableHeadSeconds + 1) {
      _betterPlayerController
          .seekTo(Duration(seconds: _seekableHeadSeconds.toInt()));
      return;
    }

    // Update max watched time. Freeze progress if the user seeks backward.
    if (currentSecond > _furthestWatchedSeconds) {
      _furthestWatchedSeconds = currentSecond;
      _isProgressFrozen = false;
    } else if (currentSecond < _furthestWatchedSeconds - 1) {
      _isProgressFrozen = true;
    }

    // The furthest point the user is allowed to seek to.
    if (currentSecond > _seekableHeadSeconds) {
      _seekableHeadSeconds = currentSecond;
    }

    // If playing, update total watched seconds and trigger progress updates.
    if (_isPlaying) {
      _currentWatchedSeconds = currentSecond;
      final int intSec = _currentWatchedSeconds.floor();

      // Trigger interval update at the specified interval of new watch time.
      if (widget.stopSeeking &&
          intSec % widget.progressUpdateInterval == 0 &&
          intSec != _lastProgressUpdateSecond &&
          intSec > _furthestProgressUpdateSecond) {
        _lastProgressUpdateSecond = intSec;
        _furthestProgressUpdateSecond = intSec;
        widget.onProgressUpdate?.call(widget.progressUpdateInterval);
      }
    }

    // Check if the enforcement condition has been met.
    if (!_isEnforcementMet &&
        widget.stopSeeking &&
        _currentWatchedSeconds >= widget.requiredWatchTime) {
      _isEnforcementMet = true;
      widget.onEnforcementTimeReached?.call();
    }

    // Update the parent widget with the latest progress.
    widget.onProgress?.call(_remainingSeconds, _isEnforcementMet);
  }

  /// Calculates the remaining seconds required to watch.
  int get _remainingSeconds {
    if (_isEnforcementMet) return 0;
    // Base the remaining time on the furthest watched point if progress is frozen.
    final base = _isProgressFrozen ? _furthestWatchedSeconds : _currentWatchedSeconds;
    final remaining = widget.requiredWatchTime - base;
    return remaining > 0 ? remaining.ceil() : 0;
  }

  /// Resumes playback from the previously watched time.
  void _resumePlayback() {
    setState(() => _status = _PlayerStatus.playing);
    _reloadVideo(widget.previouslyWatchedTime);
  }

  /// Starts the video from the beginning, resetting progress.
  void _startOver() {
    setState(() {
      _currentWatchedSeconds = 0;
      _seekableHeadSeconds = 0;
      _furthestWatchedSeconds = 0;
      _furthestProgressUpdateSecond = 0;
      _isProgressFrozen = false;
      _isEnforcementMet = false;
      _status = _PlayerStatus.playing;
    });
    widget.onProgress?.call(widget.requiredWatchTime.toInt(), false);
    _reloadVideo(0);
  }

  /// Seeks the video to a specific time and starts playing.
  void _reloadVideo(double startFrom) {
    _betterPlayerController.seekTo(Duration(seconds: startFrom.toInt()));
    if (mounted) {
      _betterPlayerController.play();
    }
  }

  @override
  void dispose() {
    _betterPlayerController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_status == _PlayerStatus.awaitingResume) {
      return _buildResumeDialog(context);
    }

    return FutureBuilder<Map<String, dynamic>?>(
      future: _videoDataFuture,
      builder: (context, snapshot) {
        if (_status == _PlayerStatus.loading ||
            snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }

        if (_status == _PlayerStatus.error || snapshot.hasError || !snapshot.hasData || snapshot.data == null) {
          return const Center(
            child: Text(
              "Failed to load video. Please try again.",
              style: TextStyle(color: Colors.white),
            ),
          );
        }

        final videoData = snapshot.data!;
        if (_betterPlayerController.betterPlayerDataSource == null) {
          _initPlayer(videoData, startAt: _currentWatchedSeconds);
        }

        return AspectRatio(
          aspectRatio: _aspectRatio,
          child: BetterPlayer(
            key: _betterPlayerKey,
            controller: _betterPlayerController,
          ),
        );
      },
    );
  }

  Widget _buildResumeDialog(BuildContext context) {
    return AlertDialog(
      title: const Text("Resume Video"),
      content: Text(
          "You previously watched up to ${_formatDuration(widget.previouslyWatchedTime)}. Would you like to resume?"),
      actions: [
        TextButton(
          onPressed: _startOver,
          child: const Text("Start Over"),
        ),
        TextButton(
          onPressed: _resumePlayback,
          child: const Text("Resume"),
        ),
      ],
    );
  }

  String _formatDuration(double seconds) {
    final duration = Duration(seconds: seconds.toInt());
    final minutes = duration.inMinutes;
    final remainingSeconds = duration.inSeconds % 60;
    if (minutes > 0) {
      return "${minutes}m ${remainingSeconds}s";
    }
    return "${remainingSeconds}s";
  }
}

/// A service class to abstract the Wistia API data fetching.
class _WistiaApiService {
  static Future<Map<String, dynamic>?> fetchVideoData(
      String mediaId, Function(String) onError) async {
    try {
      final response = await http.get(
        Uri.parse("https://fast.wistia.net/embed/medias/$mediaId.json"),
      );
      if (response.statusCode != 200) {
        throw Exception("Failed to load metadata: ${response.statusCode}");
      }
      final jsonData = jsonDecode(response.body);
      final assets = jsonData["media"]["assets"] as List<dynamic>;
      final media = jsonData["media"];

      String? url;
      // Prefer HLS for adaptive streaming.
      for (var asset in assets) {
        if (asset["type"] == "hls" && asset["url"] != null) {
          url = asset["url"] as String;
          break;
        }
      }
      // Fallback to MP4 if HLS is not available.
      url ??= assets
          .firstWhere((asset) => asset["type"] == "mp4" && asset["url"] != null,
              orElse: () => null)
          ?["url"] as String?;

      if (url == null) {
        throw Exception("No playable video URL found.");
      }

      final double width = (media["width"] ?? 16).toDouble();
      final double height = (media["height"] ?? 9).toDouble();
      final double aspectRatio = (width > 0 && height > 0) ? width / height : 16 / 9;

      return {
        'url': url,
        'aspectRatio': aspectRatio,
      };
    } catch (e) {
      onError(e.toString());
      return null;
    }
  }
}
