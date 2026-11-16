import '../../../core/error/failure.dart';
import '../../../l10n/generated/app_l10n.dart';

/// Maps a history-load [Failure] to a user-facing message.
///
/// The list previously collapsed every failure into `errorGeneric`, so an
/// offline device and a 500 from PostgREST looked identical. Network and auth
/// failures have distinct recovery steps, so they get their own copy.
String historyFailureMessage(Failure failure, AppL10n l10n) {
  return switch (failure) {
    NetworkFailure() => l10n.historyErrorNetwork,
    AuthFailure() => l10n.historyErrorAuth,
    ServerFailure() => l10n.historyErrorServer,
    ParsingFailure() => l10n.historyErrorServer,
    UnknownFailure() => l10n.errorGeneric,
  };
}
