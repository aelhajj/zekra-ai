import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../main.dart' show modelDownloader, modelsReadyFuture;
import '../../services/model_downloader.dart';
import 'zekra_shell.dart';

// Pale lavender wash; the logo's deep purple (#43135A) and teal (#A3C8C9)
// paths stay readable instead of disappearing into a saturated brand-purple
// background.
const _splashBackground = Color(0xFFF7F1FA);
const _splashTitle = Color(0xFF43135A);
const _splashSubtitle = Color(0xFF6B5577);

class SplashScreen extends StatefulWidget {
  final String? coldTapPayload;

  const SplashScreen({super.key, this.coldTapPayload});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  @override
  void initState() {
    super.initState();
    _waitForModelsAndNavigate();
  }

  Future<void> _waitForModelsAndNavigate() async {
    await modelsReadyFuture;
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      PageRouteBuilder<void>(
        pageBuilder: (context, animation, secondaryAnimation) =>
            ZekraShell(coldTapPayload: widget.coldTapPayload),
        transitionsBuilder: (context, animation, secondaryAnimation, child) =>
            FadeTransition(opacity: animation, child: child),
        transitionDuration: const Duration(milliseconds: 600),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _splashBackground,
      body: SafeArea(
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Spacer(flex: 2),
              SvgPicture.asset(
                'assets/icons/main_logo.svg',
                width: 220,
                height: 220,
              ),
              const SizedBox(height: 32),
              const Text(
                'Zekra',
                style: TextStyle(
                  fontSize: 48,
                  fontWeight: FontWeight.w700,
                  color: _splashTitle,
                  letterSpacing: 1.5,
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'A gentle memory companion',
                style: TextStyle(
                  fontSize: 18,
                  color: _splashSubtitle,
                  fontStyle: FontStyle.italic,
                ),
              ),
              const Spacer(flex: 3),
              ValueListenableBuilder<ModelDownloadStatus>(
                valueListenable: modelDownloader.status,
                builder: (context, status, _) => _ProgressBlock(status: status),
              ),
              const SizedBox(height: 48),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProgressBlock extends StatelessWidget {
  final ModelDownloadStatus status;
  const _ProgressBlock({required this.status});

  @override
  Widget build(BuildContext context) {
    if (status.error != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          children: [
            const Icon(Icons.cloud_off, color: _splashTitle, size: 36),
            const SizedBox(height: 12),
            const Text(
              'Could not download the care model.\nCheck your connection and reopen the app.',
              textAlign: TextAlign.center,
              style: TextStyle(color: _splashSubtitle, fontSize: 14),
            ),
            const SizedBox(height: 8),
            Text(
              '${status.error}',
              textAlign: TextAlign.center,
              style: const TextStyle(color: _splashSubtitle, fontSize: 11),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      );
    }

    final current = status.current;
    if (current == null) {
      return SizedBox(
        width: 32,
        height: 32,
        child: CircularProgressIndicator(
          strokeWidth: 2.5,
          valueColor: AlwaysStoppedAnimation<Color>(
            _splashTitle.withValues(alpha: 0.4),
          ),
        ),
      );
    }

    final percent = (status.fraction * 100).clamp(0, 100).toStringAsFixed(0);
    final downloadedMb = (status.bytesDownloaded / 1024 / 1024).toStringAsFixed(0);
    final totalMb = (status.totalBytes / 1024 / 1024).toStringAsFixed(0);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32),
      child: Column(
        children: [
          Text(
            'Preparing ${current.label.toLowerCase()}…',
            style: const TextStyle(
              color: _splashTitle,
              fontSize: 15,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: status.fraction == 0 ? null : status.fraction,
              minHeight: 6,
              backgroundColor: _splashTitle.withValues(alpha: 0.12),
              valueColor: const AlwaysStoppedAnimation<Color>(_splashTitle),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '$percent%  ·  $downloadedMb / $totalMb MB',
            style: const TextStyle(color: _splashSubtitle, fontSize: 12),
          ),
          if (status.pending.length > 1) ...[
            const SizedBox(height: 4),
            Text(
              'First-time setup — runs once.',
              style: TextStyle(
                color: _splashSubtitle.withValues(alpha: 0.7),
                fontSize: 11,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
