import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:familycare/core/constants/app_colors.dart';
import 'package:familycare/widgets/family_care_logo.dart';
import 'package:familycare/screens/login_screen.dart';
import 'package:familycare/screens/home_screen.dart';
import 'package:familycare/screens/onboarding_screen.dart';
import 'package:familycare/services/auth_service.dart';
import 'package:familycare/features/notifications/data/services/notification_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late AnimationController _animController;
  late Animation<double> _scaleAnimation;
  late Animation<double> _fadeAnimation;
  Timer? _splashTimer;
  Timer? _statusTimer;
  bool _isNavigated = false;
  String _loadingStatus = 'Initializing Secure Health Vault...';

  @override
  void initState() {
    super.initState();

    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );

    _scaleAnimation = Tween<double>(begin: 0.85, end: 1.0).animate(
      CurvedAnimation(parent: _animController, curve: Curves.easeOutBack),
    );

    _fadeAnimation = CurvedAnimation(
      parent: _animController,
      curve: const Interval(0.0, 0.7, curve: Curves.easeIn),
    );

    _animController.forward();

    // Staggered status message for authentic mobile feel
    _statusTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) {
        setState(() {
          _loadingStatus = 'Synchronizing Family Telemetry...';
        });
      }
    });

    _checkSessionAndNavigate();
  }

  Future<bool> _verifySession() async {
    try {
      return await AuthService.restoreSession();
    } catch (e) {
      debugPrint('SplashScreen: session verification error: $e');
      return false;
    }
  }

  void _checkSessionAndNavigate() {
    final timerCompleter = Completer<void>();
    _splashTimer = Timer(const Duration(milliseconds: 2200), () {
      if (!timerCompleter.isCompleted) {
        timerCompleter.complete();
      }
    });

    Future.wait([_verifySession(), timerCompleter.future])
        .then((results) {
          if (!mounted || _isNavigated) return;
          _isNavigated = true;

          final bool isAuthenticated = results[0] as bool;
          _navigateToNextScreen(isAuthenticated: isAuthenticated);
        })
        .catchError((e) {
          debugPrint('SplashScreen: navigation error: $e');
          if (!mounted || _isNavigated) return;
          _isNavigated = true;
          _navigateToNextScreen(isAuthenticated: false);
        });
  }

  Future<void> _navigateToNextScreen({required bool isAuthenticated}) async {
    if (!mounted) return;

    HapticFeedback.lightImpact();

    Widget nextScreen;
    if (isAuthenticated) {
      nextScreen = const HomeScreen();
    } else {
      final prefs = await SharedPreferences.getInstance();
      final bool onboardingDone = prefs.getBool('fc_onboarding_done') ?? false;
      if (!onboardingDone) {
        nextScreen = const OnboardingScreen();
      } else {
        nextScreen = const LoginScreen();
      }
    }

    if (!mounted) return;

    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 550),
        pageBuilder: (context, animation, secondaryAnimation) => nextScreen,
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          return FadeTransition(
            opacity: CurvedAnimation(
              parent: animation,
              curve: Curves.easeInOut,
            ),
            child: child,
          );
        },
      ),
    );
    if (isAuthenticated) {
      NotificationService.handlePendingLaunchPayload();
    }
  }

  @override
  void dispose() {
    _statusTimer?.cancel();
    _splashTimer?.cancel();
    _animController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.darkBg,
      body: Container(
        width: double.infinity,
        height: double.infinity,
        decoration: const BoxDecoration(
          gradient: RadialGradient(
            center: Alignment(0, -0.25),
            radius: 1.25,
            colors: [
              Color(0xFF0E2142),
              Color(0xFF091326),
              Color(0xFF050811),
            ],
            stops: [0.0, 0.52, 1.0],
          ),
        ),
        child: SafeArea(
          child: AnimatedBuilder(
            animation: _animController,
            builder: (context, child) {
              return FadeTransition(
                opacity: _fadeAnimation,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24.0),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Spacer(flex: 3),

                      // Animated Pulsing Dual-Tone Halo + Brand Hero Logo
                      Transform.scale(
                        scale: _scaleAnimation.value,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            // Outer subtle teal-sapphire ring
                            Container(
                              width: 162,
                              height: 162,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: AppColors.secondaryTealDark
                                      .withValues(alpha: 0.16),
                                  width: 1.2,
                                ),
                                gradient: RadialGradient(
                                  colors: [
                                    AppColors.primaryBlue
                                        .withValues(alpha: 0.18),
                                    AppColors.secondaryTeal
                                        .withValues(alpha: 0.06),
                                    Colors.transparent,
                                  ],
                                ),
                              ),
                            ),
                            // Inner luminous glow
                            Container(
                              width: 132,
                              height: 132,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: AppColors.primaryBlue
                                    .withValues(alpha: 0.16),
                                boxShadow: [
                                  BoxShadow(
                                    color: AppColors.primaryBlue
                                        .withValues(alpha: 0.28),
                                    blurRadius: 48,
                                    spreadRadius: 8,
                                  ),
                                  BoxShadow(
                                    color: AppColors.secondaryTeal
                                        .withValues(alpha: 0.18),
                                    blurRadius: 36,
                                    spreadRadius: 4,
                                  ),
                                ],
                              ),
                            ),
                            // Brand Logo
                            const FamilyCareLogo(size: 108),
                          ],
                        ),
                      ),

                      const SizedBox(height: 28),

                      // Platform Badge
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [
                              AppColors.primaryBlue.withValues(alpha: 0.22),
                              AppColors.secondaryTeal.withValues(alpha: 0.18),
                            ],
                          ),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: AppColors.primaryBlueDark
                                .withValues(alpha: 0.35),
                            width: 1,
                          ),
                        ),
                        child: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.verified_user_rounded,
                                size: 13,
                                color: AppColors.secondaryTealDark,
                              ),
                              SizedBox(width: 6),
                              Text(
                                'HEALTHSPHERE PLATFORM',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFFBAE6FD),
                                  letterSpacing: 1.0,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),

                      const SizedBox(height: 14),

                      // App Name
                      const Text(
                        'FamilyCare',
                        style: TextStyle(
                          fontSize: 36,
                          fontWeight: FontWeight.w900,
                          color: AppColors.textLight,
                          letterSpacing: 0.8,
                          height: 1.1,
                        ),
                      ),

                      const SizedBox(height: 8),

                      // Tagline
                      const Text(
                        'Smart Family Health Management — Everywhere You Need It',
                        style: TextStyle(
                          fontSize: 13.5,
                          color: AppColors.textMutedDark,
                          fontWeight: FontWeight.w400,
                          letterSpacing: 0.2,
                          height: 1.4,
                        ),
                        textAlign: TextAlign.center,
                      ),

                      const Spacer(flex: 2),

                      // Sleek Glassmorphic Loading Capsule
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 11,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.darkCard.withValues(alpha: 0.78),
                          borderRadius: BorderRadius.circular(30),
                          border: Border.all(
                            color: AppColors.darkBorder,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.25),
                              blurRadius: 16,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.4,
                                valueColor: AlwaysStoppedAnimation<Color>(
                                  AppColors.secondaryTealDark,
                                ),
                                backgroundColor: Colors.white12,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Flexible(
                              child: Text(
                                _loadingStatus,
                                style: const TextStyle(
                                  color: Color(0xFFE2E8F0),
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w500,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),

                      const Spacer(flex: 2),

                      // Security & Version Stamp (Guaranteed zero overflow)
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 7,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.04),
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.06),
                            ),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.lock_outline_rounded,
                                size: 12,
                                color: AppColors.textMutedDark,
                              ),
                              SizedBox(width: 6),
                              Text(
                                'Family Health Platform  •  Secure Health Vault  •  v1.0.0',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: AppColors.textMutedDark,
                                  letterSpacing: 0.35,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),

                      const SizedBox(height: 16),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
