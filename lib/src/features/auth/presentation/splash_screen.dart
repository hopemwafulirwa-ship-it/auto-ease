import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:auto_ease/src/common/services/local_storage_service.dart';
import 'package:auto_ease/src/common/supabase_config.dart';
import 'package:auto_ease/src/features/auth/data/auth_repository.dart';
import 'package:auto_ease/src/features/auth/domain/app_user.dart';

class SplashScreen extends ConsumerStatefulWidget {
  const SplashScreen({super.key});

  @override
  ConsumerState<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends ConsumerState<SplashScreen>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _fadeAnimation;
  late Animation<double> _scaleAnimation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(milliseconds: 1500),
      vsync: this,
    );

    _fadeAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.0, 0.6, curve: Curves.easeIn),
      ),
    );

    _scaleAnimation = Tween<double>(begin: 0.8, end: 1.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.0, 0.6, curve: Curves.easeOutBack),
      ),
    );

    _controller.forward();

    _handleNavigation();
  }

  bool get _isStillOnSplashRoute {
    if (!mounted) return false;
    try {
      return GoRouterState.of(context).matchedLocation == '/';
    } catch (_) {
      return true;
    }
  }

  Future<void> _handleNavigation() async {
    // Run animation delay and Supabase initialization (with 5s timeout) in parallel
    await Future.wait([
      Future.delayed(const Duration(milliseconds: 1500)),
      ensureSupabaseInitialized(),
    ]);

    if (!mounted || !_isStillOnSplashRoute) return;

    try {
      final currentUser = ref.read(authRepositoryProvider).currentUser;
      if (currentUser != null) {
        final target = currentUser.role == AppUserRole.mechanic
            ? '/mechanic/home'
            : '/home';
        if (mounted && _isStillOnSplashRoute) context.go(target);
        return;
      }

      final localStorage = await LocalStorageService.init();
      final isFirstTime = localStorage.getIsFirstTime();

      if (!mounted || !_isStillOnSplashRoute) return;

      if (isFirstTime) {
        context.go('/onboarding');
      } else {
        context.go('/login');
      }
    } catch (e) {
      // Fallback in case of error
      if (mounted && _isStillOnSplashRoute) context.go('/login');
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              colorScheme.primary,
              Color.lerp(colorScheme.primary, Colors.black, 0.2)!,
            ],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: AnimatedBuilder(
                animation: _controller,
                builder: (context, child) {
                  return FadeTransition(
                    opacity: _fadeAnimation,
                    child: ScaleTransition(
                      scale: _scaleAnimation,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: colorScheme.onPrimary,
                              borderRadius: BorderRadius.circular(24),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.2),
                                  blurRadius: 20,
                                  offset: const Offset(0, 10),
                                ),
                              ],
                            ),
                            child: Image.asset(
                              'assets/images/logo_icon.png',
                              width: 150,
                              height: 150,
                            ),
                          ),
                          const SizedBox(height: 24),
                          Text(
                            'AutoEase',
                            textAlign: TextAlign.center,
                            style: Theme.of(context)
                                .textTheme
                                .displaySmall
                                ?.copyWith(
                                  color: colorScheme.onPrimary,
                                  fontWeight: FontWeight.bold,
                                  letterSpacing: 1.2,
                                ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Premium Car Service',
                            textAlign: TextAlign.center,
                            style:
                                Theme.of(context).textTheme.bodyLarge?.copyWith(
                                      color: colorScheme.onPrimary
                                          .withValues(alpha: 0.8),
                                      letterSpacing: 2,
                                    ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
