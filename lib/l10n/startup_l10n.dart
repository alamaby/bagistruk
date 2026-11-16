import 'package:intl/intl.dart';

import 'generated/app_l10n.dart';
import 'generated/app_l10n_en.dart';
import 'generated/app_l10n_id.dart';

/// Resolves the app's localization without a `BuildContext`.
///
/// Needed before `runApp` (startup failure screen) and from global error
/// handlers, which can fire while no widget tree is mounted. Mirrors the
/// runtime locale rule: Indonesian locale → `id`, everything else → `en`.
AppL10n resolveStartupL10n({String? localeCode}) {
  final code = (localeCode ?? Intl.defaultLocale ?? '').toLowerCase();
  return code.startsWith('id') ? AppL10nId() : AppL10nEn();
}
