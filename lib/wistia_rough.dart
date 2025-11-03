//
// library wistia_enforce;
//
// import 'dart:async';
// import 'dart:convert';
// import 'package:better_player_plus/better_player_plus.dart';
// import 'package:flutter/material.dart';
// import 'package:http/http.dart' as http;
//
//
// /// A Flutter widget that plays Wistia videos with enforced watch time.
// ///
// /// This player fetches a video from Wistia using its [mediaId], enforces
// /// watch-time rules based on [enforceType], and provides callbacks for
// /// tracking progress and events.
// class WistiaEnforcePlayer extends StatefulWidget {
//   /// The unique identifier for the Wistia media.
//   final String mediaId;
//
//   /// The ID of the lesson or content being watched. Passed to callbacks.
//   final int lessonId;
//
//   /// The minimum time in seconds the user must watch the video.
//   final double enforceTime;
//
//   /// The number of seconds the user has already watched.
//   final double timeSpent;
//
//   /// The type of enforcement rule to apply.
//   /// '0': No enforcement. User can seek freely.
//   /// '1': Soft enforcement. Progress is tracked, seeking forward is blocked.
//   /// '2': Hard enforcement. Progress is tracked, seeking forward is blocked.
//   final String enforceType;
//
//   /// A callback that fires periodically as the video plays.
//   /// Provides the remaining time to watch and whether the user can move to the next lesson.
//   final void Function(int remainingTime, bool canMoveToNextLesson)? onProgress;
//
//   /// A callback that fires at 5-second intervals of new watch time.
//   /// Use this to update the backend with the user's progress.
//   /// Returns the number of seconds watched in the interval (always 5).
//   final Future<void> Function(int secondsWatched)? onIntervalUpdate;
//
//   /// A callback that fires when the `enforceTime` has been reached.
//   final VoidCallback? onEnforceTimeReached;
//
//
//   const WistiaEnforcePlayer({
//     super.key,
//     required this.mediaId,
//     required this.lessonId,
//     required this.enforceTime,
//     required this.timeSpent,
//     required this.enforceType,
//     this.onProgress,
//     this.onIntervalUpdate,
//     this.onEnforceTimeReached,
//   });
//
//   @override
//   State<WistiaEnforcePlayer> createState() => _WistiaEnforcePlayerState();
// }
//
// class _WistiaEnforcePlayerState extends State<WistiaEnforcePlayer> {
//   late BetterPlayerController _betterPlayerController;
//   final GlobalKey _betterPlayerKey = GlobalKey();
//
//   // State variables
//   late Future<String?> _videoUrlFuture;
//   double _watchedSeconds = 0;
//   double _lastAllowedSecond = 0;
//   double _previousMaxWatched = 0;
//   double? _videoDuration;
//   int _lastApiCallSecond = -1;
//   int _furthestApiCallSecond = 0; // Track furthest API call point
//   bool _canGoNext = false;
//   bool _isPlaying = false;
//   bool _countdownFrozen = false;
//   bool _askResume = false;
//   bool _showVideo = false;
//
//
//   @override
//   void initState() {
//     super.initState();
//     _initializeState();
//     _videoUrlFuture = _fetchWistiaPlayableUrl(widget.mediaId);
//   }
//
//   /// Sets up the initial state of the player based on widget properties.
//   void _initializeState() {
//     _watchedSeconds = widget.timeSpent;
//     _lastAllowedSecond = _watchedSeconds;
//     _previousMaxWatched = _watchedSeconds;
//     _furthestApiCallSecond = _watchedSeconds.floor();
//
//     // Determine initial UI state based on enforcement type and time spent.
//     if (widget.enforceType != "0") {
//       if (widget.timeSpent >= widget.enforceTime) {
//         _canGoNext = true;
//         _showVideo = true;
//       } else if (widget.timeSpent > 0) {
//         _askResume = true; // Show resume dialog
//       } else {
//         _showVideo = true; // Start from beginning
//       }
//     } else {
//       _showVideo = true; // No enforcement, just show the video
//     }
//
//     // Fire initial progress event.
//     WidgetsBinding.instance.addPostFrameCallback((_) {
//       final initialRemaining =
//       ((widget.enforceTime - _watchedSeconds).clamp(0, widget.enforceTime))
//           .ceil();
//       widget.onProgress?.call(initialRemaining, _canGoNext);
//     });
//   }
//
//   /// Fetches the playable video URL from Wistia's public API.
//   ///
//   /// It prefers HLS (m3u8) streams for adaptive bitrate but falls back to MP4.
//   Future<String?> _fetchWistiaPlayableUrl(String mediaId) async {
//     try {
//       final response = await http.get(
//         Uri.parse("https://fast.wistia.net/embed/medias/$mediaId.json"),
//       );
//       if (response.statusCode != 200) {
//         throw Exception("Failed to load Wistia metadata: ${response.statusCode}");
//       }
//       final jsonData = jsonDecode(response.body);
//       final assets = jsonData["media"]["assets"] as List<dynamic>;
//
//       // Prefer HLS (m3u8) URL for better streaming quality.
//       for (var asset in assets) {
//         if (asset["type"] == "hls" && asset["url"] != null) {
//           return asset["url"] as String;
//         }
//       }
//       // Fallback to the first available MP4 URL.
//       for (var asset in assets) {
//         if (asset["type"] == "mp4" && asset["url"] != null) {
//           return asset["url"] as String;
//         }
//       }
//
//       return null; // No playable URL found.
//     } catch (e) {
//       debugPrint("Error fetching Wistia video URL: $e");
//       return null;
//     }
//   }
//
//   /// Initializes the BetterPlayerController with the given video URL.
//   void _initPlayer(String videoUrl, {double startFrom = 0}) {
//     final dataSource = BetterPlayerDataSource(
//       BetterPlayerDataSourceType.network,
//       videoUrl,
//     );
//
//     _betterPlayerController = BetterPlayerController(
//       BetterPlayerConfiguration(
//         startAt: Duration(seconds: startFrom.toInt()),
//         autoPlay: false,
//         allowedScreenSleep: false,
//         autoDispose: true,
//         controlsConfiguration: BetterPlayerControlsConfiguration(
//           // Disable seeking forward if enforcement is active.
//           enableSkips: widget.enforceType == "0",
//           enableProgressBar: true,
//           // Customize other controls as needed.
//         ),
//         showPlaceholderUntilPlay: true,
//       ),
//       betterPlayerDataSource: dataSource,
//     );
//
//     _betterPlayerController.addEventsListener(_handlePlayerEvent);
//     _betterPlayerController.setBetterPlayerGlobalKey(_betterPlayerKey);
//   }
//
//   /// Main event handler for the BetterPlayer.
//   void _handlePlayerEvent(BetterPlayerEvent event) {
//     switch (event.betterPlayerEventType) {
//       case BetterPlayerEventType.play:
//         _isPlaying = true;
//         break;
//       case BetterPlayerEventType.pause:
//       case BetterPlayerEventType.finished:
//         _isPlaying = false;
//         break;
//       case BetterPlayerEventType.progress:
//         _handleProgressEvent(event);
//         break;
//       case BetterPlayerEventType.exception:
//         debugPrint("BetterPlayer Exception: ${event.parameters}");
//         // Optionally, add a user-facing error callback.
//         break;
//       default:
//         break;
//     }
//   }
//
//   /// Handles the video progress event to enforce watch time and track progress.
//   void _handleProgressEvent(BetterPlayerEvent event) {
//     final position = event.parameters?["progress"] as Duration?;
//     final duration = event.parameters?["duration"] as Duration?;
//     if (position == null || duration == null) return;
//
//     _videoDuration = duration.inSeconds.toDouble();
//     final currentSecond = position.inSeconds.toDouble();
//
//     // Block seeking forward if enforcement is active.
//     if (widget.enforceType != "0" && currentSecond > _lastAllowedSecond + 1) {
//       _betterPlayerController.seekTo(Duration(seconds: _lastAllowedSecond.toInt()));
//       return;
//     }
//
//     // Update max watched time. If the user seeks backward, freeze the countdown.
//     if (currentSecond > _previousMaxWatched) {
//       _previousMaxWatched = currentSecond;
//       _countdownFrozen = false;
//     } else if (currentSecond < _previousMaxWatched - 1) {
//       _countdownFrozen = true;
//     }
//
//     // The furthest point the user is allowed to seek to.
//     if (currentSecond > _lastAllowedSecond) {
//       _lastAllowedSecond = currentSecond;
//     }
//
//     // If playing forward, update total watched seconds and call the interval callback.
//     if (_isPlaying) {
//       _watchedSeconds = currentSecond;
//       int intSec = _watchedSeconds.floor();
//
//       // Trigger interval update every 5 seconds of new watch time.
//       if (widget.enforceType != "0" &&
//           intSec % 5 == 0 &&
//           intSec != _lastApiCallSecond &&
//           intSec > _furthestApiCallSecond) {
//         _lastApiCallSecond = intSec;
//         _furthestApiCallSecond = intSec; // Mark this second as "called".
//         widget.onIntervalUpdate?.call(5);
//       }
//     }
//
//     // Unlock the "next" lesson when the enforce time is reached.
//     if (!_canGoNext && widget.enforceType != "0" && _watchedSeconds >= widget.enforceTime) {
//       _canGoNext = true;
//       widget.onEnforceTimeReached?.call();
//     }
//
//     // Update the parent widget with the latest progress.
//     widget.onProgress?.call(_remainingSeconds, _canGoNext);
//   }
//
//   /// Calculates the remaining seconds to watch.
//   int get _remainingSeconds {
//     if (_canGoNext) return 0;
//     // If the user seeks back, base the remaining time on their max progress.
//     double base = _countdownFrozen ? _previousMaxWatched : _watchedSeconds;
//     double remain = widget.enforceTime - base;
//     return remain > 0 ? remain.ceil() : 0;
//   }
//
//   /// Resets the player to start from a specific time.
//   void _reloadVideo(double startFrom) {
//     _betterPlayerController.seekTo(Duration(seconds: startFrom.toInt()));
//     if(mounted) {
//       _betterPlayerController.play();
//     }
//     setState(() {});
//   }
//
//   @override
//   void dispose() {
//     _betterPlayerController.dispose();
//     super.dispose();
//   }
//
//   @override
//   Widget build(BuildContext context) {
//     // Show a resume dialog if needed.
//     if (_askResume && !_showVideo) {
//       return _buildResumeDialog(context);
//     }
//
//     // Main video player view.
//     return FutureBuilder<String?>(
//       future: _videoUrlFuture,
//       builder: (context, snapshot) {
//         if (snapshot.connectionState == ConnectionState.waiting) {
//           return const Center(child: CircularProgressIndicator());
//         }
//         if (snapshot.hasError || !snapshot.hasData || snapshot.data == null) {
//           return const Center(
//             child: Text(
//               "Failed to load video. Please try again.",
//               style: TextStyle(color: Colors.white),
//             ),
//           );
//         }
//
//         final videoUrl = snapshot.data!;
//         // Initialize the player only once the URL is available.
//         if (_betterPlayerController.betterPlayerDataSource == null) {
//           _initPlayer(videoUrl, startFrom: _watchedSeconds);
//         }
//
//         return AspectRatio(
//           aspectRatio: 16 / 9,
//           child: BetterPlayer(
//             key: _betterPlayerKey,
//             controller: _betterPlayerController,
//           ),
//         );
//       },
//     );
//   }
//
//   /// Builds the dialog asking the user to resume or restart the video.
//   Widget _buildResumeDialog(BuildContext context) {
//     return AlertDialog(
//       title: const Text("Resume Video"),
//       content: Text(
//           "You previously watched up to ${_formatDuration(widget.timeSpent)}. Would you like to resume?"),
//       actions: [
//         TextButton(
//           onPressed: () {
//             setState(() {
//               // Reset all progress state.
//               _watchedSeconds = 0;
//               _lastAllowedSecond = 0;
//               _previousMaxWatched = 0;
//               _furthestApiCallSecond = 0;
//               _countdownFrozen = false;
//               _askResume = false;
//               _showVideo = true;
//               _canGoNext = false;
//             });
//             widget.onProgress?.call(widget.enforceTime.toInt(), false);
//             _reloadVideo(0);
//           },
//           child: const Text("Start Over"),
//         ),
//         TextButton(
//           onPressed: () {
//             setState(() {
//               // Keep existing progress state.
//               _askResume = false;
//               _showVideo = true;
//             });
//             final resumeRemaining = ((widget.enforceTime - widget.timeSpent)
//                 .clamp(0, widget.enforceTime))
//                 .ceil();
//             widget.onProgress?.call(
//                 resumeRemaining, resumeRemaining == 0);
//             _reloadVideo(_watchedSeconds);
//           },
//           child: const Text("Resume"),
//         ),
//       ],
//     );
//   }
//
//   /// Formats duration in seconds to a more readable format (e.g., 1m 25s).
//   String _formatDuration(double seconds) {
//     final duration = Duration(seconds: seconds.toInt());
//     final minutes = duration.inMinutes;
//     final remainingSeconds = duration.inSeconds % 60;
//     if (minutes > 0) {
//       return "${minutes}m ${remainingSeconds}s";
//     }
//     return "${remainingSeconds}s";
//   }
// }
//
