import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../l10n/generated/app_l10n.dart';
import '../../l10n/startup_l10n.dart';
import '../utils/app_logger.dart';

/// Messenger key shared by `MaterialApp.router` and the global async-error
/// handler. Kept here (not in `app.dart`) so the handler never imports the
/// whole app widget tree.
final GlobalKey<ScaffoldMessengerState> appScaffoldMessengerKey =
    GlobalKey<ScaffoldMessengerState>();

/// Installs the app-wide error boundary. Call once, after
/// `WidgetsFlutterBinding.ensureInitialized()` and before the first frame.
void installGlobalErrorHandlers() {
  FlutterError.onError = (details) {
    AppLogger.error('FlutterError', details.exception, details.stack);
    // Debug/profile keeps the red screen and console output so bugs stay
    // loud; release falls through to ErrorWidget.builder's readable fallback.
    if (kDebugMode) FlutterError.presentError(details);
  };

  PlatformDispatcher.instance.onError = (error, stack) {
    AppLogger.error('Uncaught async error', error, stack);
    _showGlobalErrorSnackBar();
    return shouldSwallowUncaughtError();
  };

  ErrorWidget.builder = buildGlobalErrorWidget;
}

/// Release suppresses uncaught async errors so a background failure (e.g. a
/// best-effort notification sync) cannot take down the whole app. Debug and
/// profile rethrow so the failure is impossible to miss during development.
bool shouldSwallowUncaughtError({bool? releaseMode}) =>
    releaseMode ?? kReleaseMode;

/// Dependency-free fallback for a failed widget build. It can be rendered
/// outside `MaterialApp` (no Theme/Localizations/ScreenUtil), which is exactly
/// the situation that triggers `ErrorWidget.builder`.
Widget buildGlobalErrorWidget(FlutterErrorDetails details, {bool? releaseMode}) {
  // In debug keep Flutter's default red box: swallowing template/build errors
  // silently makes them much harder to debug.
  if (!(releaseMode ?? kReleaseMode)) return ErrorWidget(details.exception);
  return buildFallbackErrorWidget(resolveStartupL10n());
}

/// The fallback UI itself, split out so it can be widget-tested in any mode.
Widget buildFallbackErrorWidget(AppL10n l10n, {String? detail}) {
  return Directionality(
    textDirection: TextDirection.ltr,
    child: ColoredBox(
      color: const Color(0xFFF7F7F7),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.appUnexpectedErrorTitle,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF1A1A1A),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                l10n.appUnexpectedErrorBody,
                style: const TextStyle(
                  fontSize: 14,
                  color: Color(0xFF444444),
                ),
              ),
              if (detail != null) ...[
                const SizedBox(height: 8),
                Text(
                  detail,
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFF8A8A8A),
                  ),
                ),
              ],
              const SizedBox(height: 20),
              Text(
                l10n.appUnexpectedErrorAction,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF1A1A1A),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

void _showGlobalErrorSnackBar() {
  final messenger = appScaffoldMessengerKey.currentState;
  if (messenger == null) return;
  try {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(resolveStartupL10n().appUnexpectedErrorBody),
        ),
      );
  } catch (e, st) {
    // The messenger may be mid-teardown; logging is the most we can do without
    // recursing into another global error.
    AppLogger.error('Global error snackbar failed', e, st);
  }
}
