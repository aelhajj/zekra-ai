import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../main.dart' show modelsReadyFuture;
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
              SizedBox(
                width: 32,
                height: 32,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  valueColor: AlwaysStoppedAnimation<Color>(
                    _splashTitle.withValues(alpha: 0.4),
                  ),
                ),
              ),
              const SizedBox(height: 48),
            ],
          ),
        ),
      ),
    );
  }
}
