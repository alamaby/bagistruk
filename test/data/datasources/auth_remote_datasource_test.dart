import 'dart:async';

import 'package:bagistruk/core/config/app_constants.dart';
import 'package:bagistruk/data/datasources/auth_remote_datasource.dart';
import 'package:bagistruk/data/services/password_recovery_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _FakeRpcResult<T> extends Fake implements PostgrestFilterBuilder<T> {
  _FakeRpcResult(this._value);

  final T _value;

  @override
  Future<R> then<R>(
    FutureOr<R> Function(T value) onValue, {
    Function? onError,
  }) {
    return Future<T>.value(_value).then(onValue, onError: onError);
  }

  @override
  Future<T> catchError(Function onError, {bool Function(Object error)? test}) {
    return Future<T>.value(_value).catchError(onError, test: test);
  }

  @override
  Future<T> timeout(Duration timeLimit, {FutureOr<T> Function()? onTimeout}) {
    return Future<T>.value(_value).timeout(timeLimit, onTimeout: onTimeout);
  }

  @override
  Future<T> whenComplete(FutureOr<void> Function() action) {
    return Future<T>.value(_value).whenComplete(action);
  }

  @override
  Stream<T> asStream() => Stream<T>.value(_value);
}

class _RpcCall {
  _RpcCall(this.fn, this.params);
  final String fn;
  final Map<String, dynamic>? params;
}

class _FakeFunctionsClient extends Fake implements FunctionsClient {
  FunctionResponse nextResponse = const FunctionResponse(status: 200, data: {'ok': true});
  String? lastFunctionName;
  int invokeCalls = 0;

  @override
  Future<FunctionResponse> invoke(
    String functionName, {
    Map<String, String>? headers,
    Object? body,
    Iterable<MultipartFile>? files,
    Map<String, dynamic>? queryParameters,
    HttpMethod method = HttpMethod.post,
    String? region,
    Future<void>? abortSignal,
  }) async {
    invokeCalls++;
    lastFunctionName = functionName;
    return nextResponse;
  }
}

class _FakeGoTrueClient extends Fake implements GoTrueClient {
  Session? session;
  User? user;

  int signInAnonymouslyCalls = 0;
  AuthResponse Function()? onSignInAnonymously;

  AuthResponse Function({String? email, required String password})?
  onSignInWithPassword;

  int verifyOtpCalls = 0;
  String? lastVerifyEmail;
  String? lastVerifyToken;
  OtpType? lastVerifyType;
  AuthResponse Function()? onVerifyOtp;

  int getSessionFromUrlCalls = 0;
  Future<AuthSessionUrlResponse> Function(Uri uri)? onGetSessionFromUrl;

  final List<SignOutScope> signOutScopes = [];
  Object? globalSignOutError;

  @override
  Session? get currentSession => session;

  @override
  User? get currentUser => user;

  @override
  Future<AuthResponse> signInAnonymously({
    Map<String, dynamic>? data,
    String? captchaToken,
  }) async {
    signInAnonymouslyCalls++;
    if (onSignInAnonymously != null) return onSignInAnonymously!();
    final newUser = _makeUser('anon-new', isAnonymous: true);
    user = newUser;
    session = _makeSession(newUser);
    return AuthResponse(session: session, user: newUser);
  }

  @override
  Future<AuthResponse> signInWithPassword({
    String? email,
    String? phone,
    required String password,
    String? captchaToken,
  }) async {
    if (onSignInWithPassword != null) {
      return onSignInWithPassword!(email: email, password: password);
    }
    final newUser = _makeUser('perm-1', isAnonymous: false);
    user = newUser;
    session = _makeSession(newUser);
    return AuthResponse(session: session, user: newUser);
  }

  @override
  Future<AuthResponse> verifyOTP({
    String? email,
    String? phone,
    String? token,
    required OtpType type,
    String? redirectTo,
    String? captchaToken,
    String? tokenHash,
  }) async {
    verifyOtpCalls++;
    lastVerifyEmail = email;
    lastVerifyToken = token;
    lastVerifyType = type;
    if (onVerifyOtp != null) return onVerifyOtp!();
    final newUser = _makeUser('verified-1', isAnonymous: false);
    user = newUser;
    session = _makeSession(newUser);
    return AuthResponse(session: session, user: newUser);
  }

  @override
  Future<AuthSessionUrlResponse> getSessionFromUrl(
    Uri uri, {
    bool storeSession = true,
  }) async {
    getSessionFromUrlCalls++;
    if (onGetSessionFromUrl != null) return onGetSessionFromUrl!(uri);
    final nextUser = _makeUser('recovered-1', isAnonymous: false);
    user = nextUser;
    session = _makeSession(nextUser);
    return AuthSessionUrlResponse(session: session!, redirectType: 'recovery');
  }

  @override
  Future<void> signOut({SignOutScope scope = SignOutScope.local}) async {
    signOutScopes.add(scope);
    if (scope == SignOutScope.global && globalSignOutError != null) {
      throw globalSignOutError!;
    }
    session = null;
    user = null;
  }
}

class _FakeSupabaseClient extends Fake implements SupabaseClient {
  _FakeSupabaseClient(this._auth, this._functions);

  final _FakeGoTrueClient _auth;
  final _FakeFunctionsClient _functions;
  final List<_RpcCall> rpcCalls = [];

  @override
  GoTrueClient get auth => _auth;

  @override
  FunctionsClient get functions => _functions;

  @override
  PostgrestFilterBuilder<T> rpc<T>(
    String fn, {
    Map<String, dynamic>? params,
    dynamic get = false,
  }) {
    rpcCalls.add(_RpcCall(fn, params));
    return _FakeRpcResult<T>(null as T);
  }
}

User _makeUser(String id, {required bool isAnonymous, String? email}) => User(
  id: id,
  appMetadata: const {},
  userMetadata: const {},
  aud: 'authenticated',
  createdAt: '2026-01-01T00:00:00Z',
  isAnonymous: isAnonymous,
  email: email,
);

Session _makeSession(User user, {String accessToken = 'valid-token'}) =>
    Session(accessToken: accessToken, tokenType: 'bearer', user: user);

void main() {
  late _FakeGoTrueClient fakeAuth;
  late _FakeFunctionsClient fakeFunctions;
  late _FakeSupabaseClient fakeClient;
  late PasswordRecoverySession recovery;
  late AuthRemoteDataSource ds;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    recovery = await PasswordRecoverySession.create();
    fakeAuth = _FakeGoTrueClient();
    fakeFunctions = _FakeFunctionsClient();
    fakeClient = _FakeSupabaseClient(fakeAuth, fakeFunctions);
    ds = AuthRemoteDataSource(fakeClient, recovery);
  });

  group('ensureSignedIn', () {
    test('returns existing user id when accessToken is non-empty without calling signInAnonymously', () async {
      final existing = _makeUser('u-1', isAnonymous: true);
      fakeAuth.user = existing;
      fakeAuth.session = _makeSession(existing, accessToken: 'tok-123');

      final uid = await ds.ensureSignedIn();

      expect(uid, 'u-1');
      expect(fakeAuth.signInAnonymouslyCalls, 0);
    });

    test('calls signInAnonymously when currentSession is null even if currentUser is non-null', () async {
      fakeAuth.user = _makeUser('stale-u', isAnonymous: true);
      fakeAuth.session = null;

      final uid = await ds.ensureSignedIn();

      expect(uid, 'anon-new');
      expect(fakeAuth.signInAnonymouslyCalls, 1);
    });

    test('throws AuthException when signInAnonymously returns user == null', () async {
      fakeAuth.onSignInAnonymously = () => AuthResponse(session: null, user: null);

      expect(
        () => ds.ensureSignedIn(),
        throwsA(isA<AuthException>()),
      );
    });
  });

  group('signInWithPassword', () {
    test('migrates anon data when prior user was anonymous with different uid', () async {
      final anon = _makeUser('anon-1', isAnonymous: true);
      fakeAuth.user = anon;
      fakeAuth.session = _makeSession(anon);
      fakeAuth.onSignInWithPassword = ({email, required password}) {
        final perm = _makeUser('perm-1', isAnonymous: false, email: email);
        fakeAuth.user = perm;
        fakeAuth.session = _makeSession(perm);
        return AuthResponse(session: fakeAuth.session, user: perm);
      };

      await ds.signInWithPassword(email: 'a@b.com', password: 'secret');

      expect(fakeClient.rpcCalls, hasLength(1));
      expect(fakeClient.rpcCalls.single.fn, 'migrate_anon_data');
      expect(fakeClient.rpcCalls.single.params, {'p_old_uid': 'anon-1'});
    });

    test('does not migrate when prior user was not anonymous', () async {
      final permOld = _makeUser('perm-old', isAnonymous: false);
      fakeAuth.user = permOld;
      fakeAuth.session = _makeSession(permOld);

      await ds.signInWithPassword(email: 'a@b.com', password: 'secret');

      expect(fakeClient.rpcCalls, isEmpty);
    });

    test('does not migrate when prior anon uid equals new uid', () async {
      final anon = _makeUser('same-uid', isAnonymous: true);
      fakeAuth.user = anon;
      fakeAuth.session = _makeSession(anon);
      fakeAuth.onSignInWithPassword = ({email, required password}) {
        final same = _makeUser('same-uid', isAnonymous: false, email: email);
        fakeAuth.user = same;
        fakeAuth.session = _makeSession(same);
        return AuthResponse(session: fakeAuth.session, user: same);
      };

      await ds.signInWithPassword(email: 'a@b.com', password: 'secret');

      expect(fakeClient.rpcCalls, isEmpty);
    });
  });

  group('verifyEmailOtp', () {
    test('verifies OTP, records registered email identity, and migrates anon data', () async {
      final anon = _makeUser('anon-otp', isAnonymous: true);
      fakeAuth.user = anon;
      fakeAuth.session = _makeSession(anon);
      fakeAuth.onVerifyOtp = () {
        final perm = _makeUser(
          'perm-otp',
          isAnonymous: false,
          email: 'user@example.com',
        );
        fakeAuth.user = perm;
        fakeAuth.session = _makeSession(perm);
        return AuthResponse(session: fakeAuth.session, user: perm);
      };

      await ds.verifyEmailOtp(email: 'user@example.com', token: '123456');

      expect(fakeAuth.verifyOtpCalls, 1);
      expect(fakeAuth.lastVerifyEmail, 'user@example.com');
      expect(fakeAuth.lastVerifyToken, '123456');
      expect(fakeAuth.lastVerifyType, OtpType.email);

      expect(fakeClient.rpcCalls.map((c) => c.fn).toList(), [
        'record_registered_email_identity',
        'migrate_anon_data',
      ]);
      expect(fakeClient.rpcCalls[0].params, {
        'p_user_id': 'perm-otp',
        'p_email': 'user@example.com',
      });
      expect(fakeClient.rpcCalls[1].params, {'p_old_uid': 'anon-otp'});
    });
  });

  group('recoverSessionFromUri', () {
    final recoveryUri = Uri.parse('bagistruk://auth/callback?type=recovery&code=abc');

    test('type=recovery success marks PasswordRecoverySession active', () async {
      await ds.recoverSessionFromUri(recoveryUri);

      expect(fakeAuth.getSessionFromUrlCalls, 1);
      expect(ds.isPasswordRecovery, isTrue);
      expect(recovery.isActive, isTrue);
    });

    test('otp_expired clears active recovery flag and rethrows', () async {
      await recovery.markActive();
      fakeAuth.onGetSessionFromUrl = (_) async =>
          throw const AuthException('otp_expired');

      await expectLater(
        () => ds.recoverSessionFromUri(recoveryUri),
        throwsA(isA<AuthException>()),
      );
      expect(recovery.isActive, isFalse);
      expect(ds.isPasswordRecovery, isFalse);
    });

    test('flow_state_not_found swallows when isRecovery, recovery active, and session exists', () async {
      await recovery.markActive();
      final user = _makeUser('u-rec', isAnonymous: false);
      fakeAuth.user = user;
      fakeAuth.session = _makeSession(user);
      fakeAuth.onGetSessionFromUrl = (_) async =>
          throw const AuthException('flow_state_not_found');

      await ds.recoverSessionFromUri(recoveryUri);

      expect(recovery.isActive, isTrue);
    });

    test('flow_state_not_found rethrows when currentSession is null', () async {
      await recovery.markActive();
      fakeAuth.session = null;
      fakeAuth.onGetSessionFromUrl = (_) async =>
          throw const AuthException('flow_state_not_found');

      await expectLater(
        () => ds.recoverSessionFromUri(recoveryUri),
        throwsA(isA<AuthException>()),
      );
    });

    test('flow_state_not_found rethrows when recovery flag is inactive', () async {
      final user = _makeUser('u-rec', isAnonymous: false);
      fakeAuth.user = user;
      fakeAuth.session = _makeSession(user);
      fakeAuth.onGetSessionFromUrl = (_) async =>
          throw const AuthException('flow_state_not_found');

      await expectLater(
        () => ds.recoverSessionFromUri(recoveryUri),
        throwsA(isA<AuthException>()),
      );
    });
  });

  group('signOut', () {
    test('clears recovery flag on normal sign-out', () async {
      await recovery.markActive();

      await ds.signOut();

      expect(fakeAuth.signOutScopes, [SignOutScope.local]);
      expect(recovery.isActive, isFalse);
    });

    test('falls back to SignOutScope.local when default signOut throws and still clears recovery', () async {
      await recovery.markActive();
      var attempts = 0;
      fakeAuth.onSignInAnonymously = null;
      // Override behavior: throw only on the first call (default signOut).
      final failingAuth = _ThrowOnceSignOutAuth();
      final client = _FakeSupabaseClient(failingAuth, fakeFunctions);
      final localDs = AuthRemoteDataSource(client, recovery);

      await localDs.signOut();

      attempts = failingAuth.calls;
      expect(attempts, 2);
      expect(failingAuth.scopes, [SignOutScope.local, SignOutScope.local]);
      expect(recovery.isActive, isFalse);
    });
  });

  group('deleteAccount', () {
    test('on HTTP 200 calls local signOut and clears recovery', () async {
      await recovery.markActive();
      fakeFunctions.nextResponse = const FunctionResponse(status: 200, data: {'ok': true});

      await ds.deleteAccount();

      expect(fakeFunctions.invokeCalls, 1);
      expect(
        fakeFunctions.lastFunctionName,
        AppConstants.deleteAccountEdgeFunctionName,
      );
      expect(fakeAuth.signOutScopes, [SignOutScope.local]);
      expect(recovery.isActive, isFalse);
    });

    test('on HTTP 500 throws FunctionException(status: 500) without calling signOut', () async {
      await recovery.markActive();
      fakeFunctions.nextResponse = const FunctionResponse(
        status: 500,
        data: {'error': 'boom'},
      );

      await expectLater(
        () => ds.deleteAccount(),
        throwsA(
          isA<FunctionException>().having((e) => e.status, 'status', 500),
        ),
      );
      expect(fakeAuth.signOutScopes, isEmpty);
      expect(recovery.isActive, isTrue);
    });
  });
}

class _ThrowOnceSignOutAuth extends _FakeGoTrueClient {
  int calls = 0;
  final List<SignOutScope> scopes = [];

  @override
  Future<void> signOut({SignOutScope scope = SignOutScope.local}) async {
    calls++;
    scopes.add(scope);
    if (calls == 1) {
      throw Exception('network offline');
    }
    session = null;
    user = null;
  }
}
