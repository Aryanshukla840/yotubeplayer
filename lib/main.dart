import 'dart:io';
import 'package:flutter/material.dart';
import 'package:youtube_player_flutter/youtube_player_flutter.dart';
import 'package:flutter/services.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:path_provider/path_provider.dart';

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      debugShowCheckedModeBanner: false,
      home: YouTubePlayerScreen(),
    );
  }
}

class YouTubePlayerScreen extends StatefulWidget {
  const YouTubePlayerScreen({super.key});

  @override
  State<YouTubePlayerScreen> createState() => _YouTubePlayerScreenState();
}

class _YouTubePlayerScreenState extends State<YouTubePlayerScreen>
    with SingleTickerProviderStateMixin {
  final TextEditingController _urlController = TextEditingController();
  YoutubePlayerController? _controller;

  bool _showOverlayButtons = true;
  final YoutubeExplode _yt = YoutubeExplode();

  late AnimationController _animationController;
  late Animation<double> _scaleAnimation;

  @override
  void initState() {
    super.initState();
    _animationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 400),
    );
    _scaleAnimation = Tween<double>(begin: 1.0, end: 1.8)
        .animate(CurvedAnimation(parent: _animationController, curve: Curves.easeOutBack));
  }

  void _playVideo() {
    final url = _urlController.text.trim();
    final videoId = YoutubePlayer.convertUrlToId(url);

    if (videoId == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Invalid YouTube link')));
      return;
    }

    _controller?.dispose();

    _controller = YoutubePlayerController(
      initialVideoId: videoId,
      flags: const YoutubePlayerFlags(
        autoPlay: true,
        mute: false,
        hideControls: false,
        enableCaption: false,
        forceHD: false,
        controlsVisibleAtStart: true,
        useHybridComposition: true,
      ),
    );

    setState(() {});
  }

  void _seekForward() {
    if (_controller != null && _controller!.value.isReady) {
      final current = _controller!.value.position;
      final duration = _controller!.metadata.duration;
      final target = current + const Duration(seconds: 10);
      _controller!.seekTo(target < duration ? target : duration);
    }
  }

  void _seekBackward() {
    if (_controller != null && _controller!.value.isReady) {
      final current = _controller!.value.position;
      final target = current - const Duration(seconds: 10);
      _controller!.seekTo(target > Duration.zero ? target : Duration.zero);
    }
  }

  void _toggleOverlay() {
    if (_showOverlayButtons) return;
    setState(() => _showOverlayButtons = true);
    Future.delayed(const Duration(seconds: 3), () {
      if (mounted) setState(() => _showOverlayButtons = false);
    });
  }

  Future<void> _enterFullScreen() async {
    if (_controller == null || !_controller!.value.isReady) return;

    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);

    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _controller!.toggleFullScreenMode();
  }

  Future<bool> _requestStoragePermission() async {
    final status = await Permission.storage.request();
    if (status.isGranted) return true;

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Storage permission is required to download videos')),
    );
    return false;
  }

  Future<void> _showQualityOptions() async {
    if (_controller == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Play a video first')),
      );
      return;
    }

    try {
      final videoId = _controller!.initialVideoId;
      final manifest = await _yt.videos.streamsClient.getManifest(videoId);

      final muxed = manifest.muxed.toList();
      final videoOnly = manifest.videoOnly.where((s) => s.videoCodec.contains('avc1')).toList();

      final allStreams = [...muxed, ...videoOnly];

      if (allStreams.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No quality options available')),
        );
        return;
      }

      showModalBottomSheet(
        backgroundColor: Colors.grey[900],
        context: context,
        builder: (context) => ListView.builder(
          itemCount: allStreams.length,
          itemBuilder: (context, index) {
            final streamInfo = allStreams[index];
            final qualityLabel = streamInfo is MuxedStreamInfo
                ? "${streamInfo.videoQualityLabel} (${(streamInfo.size.totalMegaBytes).toStringAsFixed(1)} MB)"
                : "${streamInfo.videoQualityLabel} (Video only)";

            return ListTile(
              title: Text(qualityLabel, style: const TextStyle(color: Colors.white)),
              onTap: () async {
                Navigator.pop(context);
                await _downloadVideo(streamInfo);
              },
            );
          },
        ),
      );
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error loading qualities: $e')),
      );
    }
  }


  Future<void> _downloadVideo(dynamic streamInfo) async {
    if (Platform.isAndroid) {
      if (await Permission.manageExternalStorage.isDenied) {
        final status = await Permission.manageExternalStorage.request();
        if (!status.isGranted) {
          openAppSettings();
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Please grant all file access permission')),
          );
          return;
        }
      }
    }

    final yt = YoutubeExplode();
    final video = await yt.videos.get(_controller!.initialVideoId);

    final dir = Directory('/storage/emulated/0/Download');
    final sanitizedTitle = video.title.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final filePath = '${dir.path}/$sanitizedTitle.mp4';
    final file = File(filePath);

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Downloading ${video.title}...')),
    );

    final stream = yt.videos.streamsClient.get(streamInfo);
    final fileStream = file.openWrite();
    await stream.pipe(fileStream);
    await fileStream.flush();
    await fileStream.close();
    yt.close();

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(' Download completed: $filePath')),
    );
  }

  @override
  void dispose() {
    _controller?.dispose();
    _urlController.dispose();
    _animationController.dispose();
    _yt.close();

    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
    ]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              _controller == null
                  ? const SizedBox(
                height: 220,
                child: Center(
                  child: Text(
                    "Paste a YouTube link and press Play",
                    style: TextStyle(color: Colors.white70, fontSize: 16),
                  ),
                ),
              )
                  : Stack(
                alignment: Alignment.center,
                children: [
                  GestureDetector(
                    onTap: _toggleOverlay,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: YoutubePlayerBuilder(
                        player: YoutubePlayer(
                          controller: _controller!,
                          showVideoProgressIndicator: true,
                          progressIndicatorColor: Colors.redAccent,
                        ),
                        builder: (context, player) => player,
                      ),
                    ),
                  ),
                  if (_showOverlayButtons)
                    Positioned.fill(
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.replay_10),
                            color: Colors.white30,
                            iconSize: 48,
                            onPressed: _seekBackward,
                          ),
                          IconButton(
                            icon: const Icon(Icons.forward_10),
                            color: Colors.white30,
                            iconSize: 48,
                            onPressed: _seekForward,
                          ),
                        ],
                      ),
                    ),
                ],
              ),

              const SizedBox(height: 20),

              if (_controller != null)
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    ElevatedButton.icon(
                      onPressed: _showQualityOptions,
                      icon: const Icon(Icons.high_quality),
                      label: const Text("Quality"),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.white12,
                        foregroundColor: Colors.white,
                      ),
                    ),
                    ElevatedButton.icon(
                      onPressed: () async {
                        final manifest = await _yt.videos.streamsClient
                            .getManifest(_controller!.initialVideoId);
                        final streamInfo = manifest.muxed.withHighestBitrate();
                        await _downloadVideo(streamInfo);
                      },
                      icon: const Icon(Icons.download),
                      label: const Text("Download"),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.redAccent,
                        foregroundColor: Colors.white,
                      ),
                    ),
                  ],
                ),

              const SizedBox(height: 20),

              TextField(
                controller: _urlController,
                decoration: InputDecoration(
                  filled: true,
                  fillColor: Colors.white12,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  labelText: "YouTube URL",
                  labelStyle: const TextStyle(color: Colors.white70),
                ),
                style: const TextStyle(color: Colors.white),
              ),
              const SizedBox(height: 10),

              ElevatedButton.icon(
                onPressed: _playVideo,
                icon: const Icon(Icons.play_arrow),
                label: const Text("Play Video"),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.redAccent,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(double.infinity, 48),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
