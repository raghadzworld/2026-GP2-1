import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

import '../services/sign_videos.dart';

/// ارتفاع بوكس لغة الإشارة — غيّره من هنا وينطبق على كل الصفحات
const double kSignVideoCardHeight = 300;

const Color _navy = Color(0xFF181059);
const Color _cardBorder = Color(0xFFA4ACB0);

// ═════════════════════════════════════════════════════════════════════════════
//  الفيديو نفسه + زر التكبير (بدون إطار ولا زر إغلاق)
// ═════════════════════════════════════════════════════════════════════════════
class SignVideoView extends StatefulWidget {
  final String videoAsset;

  const SignVideoView({super.key, required this.videoAsset});

  @override
  State<SignVideoView> createState() => _SignVideoViewState();
}

class _SignVideoViewState extends State<SignVideoView> {
  VideoPlayerController? _video;
  bool _ready = false;
  bool _started = false;
  bool _inFullscreen = false;
  ValueListenable<bool>? _tickerMode;

  // المقطع يشتغل بس لما تكون صفحته ظاهرة (مو تبويب مخفي ولا تحت صفحة ثانية)
  bool get _visible => _tickerMode?.value ?? true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final notifier = TickerMode.getNotifier(context);
    if (notifier != _tickerMode) {
      _tickerMode?.removeListener(_onVisibilityChanged);
      _tickerMode = notifier..addListener(_onVisibilityChanged);
      _onVisibilityChanged();
    }
  }

  void _onVisibilityChanged() {
    if (_inFullscreen) return;
    if (_visible) {
      if (!_started) {
        _started = true;
        _init();
      } else if (_ready) {
        _video?.play();
      }
    } else if (_ready) {
      _video?.pause();
    }
  }

  Future<void> _init() async {
    try {
      final c = await signVideoController(widget.videoAsset);
      if (!mounted) {
        c.dispose();
        return;
      }
      _video = c;
      await c.initialize().timeout(const Duration(seconds: 30));
      await c.setLooping(true);
      await c.setVolume(0);
      if (_visible) await c.play();
      if (mounted) setState(() => _ready = true);
