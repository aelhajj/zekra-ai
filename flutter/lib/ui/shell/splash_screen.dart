import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../main.dart' show modelsReadyFuture;
import 'zekra_shell.dart';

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
    final background = Theme.of(context).colorScheme.primary;
    return Scaffold(
      backgroundColor: background,
      body: Center(
        child: SvgPicture.asset(
          'assets/icons/main_logo.svg',
          width: 200,
          height: 200,
        ),
      ),
    );
  }
}
