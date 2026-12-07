// Tests for vendor deactivation enforcement in the auth layer.
//
// These are unit tests for the pure-Dart logic in AuthController and AuthState.
// They use a fake IAuthRepository so no network or Supabase connection is needed.
//
// DB-level enforcement (triggers, RLS policies) is verified by the comments
// in the migration file; SQL tests would require a live Postgres instance which
// is outside the scope of the Flutter test suite.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide AuthState;
import 'package:vendor_app/features/auth/domain/entities/vendor_user.dart';
import 'package:vendor_app/features/auth/domain/repositories/i_auth_repository.dart';
import 'package:vendor_app/features/auth/presentation/providers/auth_controller.dart';
import 'package:vendor_app/features/auth/presentation/providers/auth_state.dart';

// ── Fake repository ────────────────────────────────────────────────────────────

class _FakeAuthRepository implements IAuthRepository {
  VendorUser? currentUser;
  bool signedOut = false;

  // When true: simulates a vendor whose row was permanently deleted by admin.
  // getCurrentUser returns null (row gone → session cleared).
  // signInWithOtp and verifyOtp succeed as re-registration — the deleted vendor
  // is no longer blocked and receives a fresh profile.
  bool isDeletedVendor = false;

  @override
  Future<VendorUser?> getCurrentUser() async {
    if (isDeletedVendor) {
      // Row gone from vendors table — treat as invalid session.
      signedOut = true;
      currentUser = null;
      return null;
    }
    return currentUser;
  }

  @override
  Future<void> signInWithOtp(String phone) async {
    // No longer blocks deleted vendors; OTP is sent regardless.
  }

  @override
  Future<VendorUser> verifyOtp(
      {required String phone, required String token}) async {
    if (isDeletedVendor) {
      // Previously-deleted vendor: ensure_vendor_created creates a fresh row.
      // Return a minimal profile matching what a new vendor row looks like.
      return VendorUser(
        id: 'vendor-fresh',
        phone: phone,
        name: '',
        isActive: true,
        userType: 'vendor',
      );
    }
    if (currentUser != null) return currentUser!;
    throw UnimplementedError();
  }

  @override
  Future<void> signOut() async {
    signedOut = true;
    currentUser = null;
  }

  @override
  Stream<VendorUser?> authStateChanges() async* {
    yield await getCurrentUser();
  }
}

// ── Helpers ────────────────────────────────────────────────────────────────────

VendorUser _vendor({required bool isActive}) => VendorUser(
      id: 'vendor-1',
      phone: '+911234567890',
      name: 'Test Vendor',
      isActive: isActive,
      userType: 'vendor',
    );

ProviderContainer _makeContainer(_FakeAuthRepository repo) {
  return ProviderContainer(
    overrides: [
      authRepositoryProvider.overrideWithValue(repo),
    ],
  );
}

/// Waits until the auth state exits AuthLoading / AuthInitial.
Future<void> _waitForRestore(ProviderContainer container) async {
  for (var i = 0; i < 50; i++) {
    final s = container.read(authControllerProvider);
    if (s is! AuthLoading && s is! AuthInitial) return;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

// ── Tests ──────────────────────────────────────────────────────────────────────

void main() {
  group('AuthController — session restore', () {
    test('active vendor → AuthAuthenticated', () async {
      final repo = _FakeAuthRepository()..currentUser = _vendor(isActive: true);
      final container = _makeContainer(repo);
      addTearDown(container.dispose);

      // Wait for _restoreSession to complete.
      await _waitForRestore(container);

      final state = container.read(authControllerProvider);
      expect(state, isA<AuthAuthenticated>());
      expect((state as AuthAuthenticated).user.isActive, isTrue);
    });

    test('inactive vendor → AuthAccountInactive (not AuthAuthenticated)', () async {
      final repo = _FakeAuthRepository()
        ..currentUser = _vendor(isActive: false);
      final container = _makeContainer(repo);
      addTearDown(container.dispose);

      await _waitForRestore(container);

      expect(container.read(authControllerProvider), isA<AuthAccountInactive>());
    });

    test('no saved session → AuthUnauthenticated', () async {
      final repo = _FakeAuthRepository(); // currentUser = null
      final container = _makeContainer(repo);
      addTearDown(container.dispose);

      await _waitForRestore(container);

      expect(container.read(authControllerProvider), isA<AuthUnauthenticated>());
    });
  });

  group('AuthController — recheckActiveStatus', () {
    test('active → inactive transition sets AuthAccountInactive without signing out',
        () async {
      final repo = _FakeAuthRepository()
        ..currentUser = _vendor(isActive: true);
      final container = _makeContainer(repo);
      addTearDown(container.dispose);

      // Wait for initial restore to AuthAuthenticated.
      await _waitForRestore(container);
      expect(container.read(authControllerProvider), isA<AuthAuthenticated>());

      // Simulate admin deactivating the vendor.
      repo.currentUser = _vendor(isActive: false);
      await container
          .read(authControllerProvider.notifier)
          .recheckActiveStatus();

      expect(container.read(authControllerProvider), isA<AuthAccountInactive>());
      // Phone is NOT cleared — kept so reactivation restores access seamlessly.
      expect(repo.signedOut, isFalse);
      // vendorId is stored in the inactive state for the Realtime status channel.
      final inactive =
          container.read(authControllerProvider) as AuthAccountInactive;
      expect(inactive.vendorId, equals('vendor-1'));
    });

    test('inactive → active transition (reactivation) restores AuthAuthenticated',
        () async {
      final repo = _FakeAuthRepository()
        ..currentUser = _vendor(isActive: false);
      final container = _makeContainer(repo);
      addTearDown(container.dispose);

      await _waitForRestore(container);
      expect(container.read(authControllerProvider), isA<AuthAccountInactive>());

      // Simulate admin reactivating the vendor.
      repo.currentUser = _vendor(isActive: true);
      await container
          .read(authControllerProvider.notifier)
          .recheckActiveStatus();

      final state = container.read(authControllerProvider);
      expect(state, isA<AuthAuthenticated>());
      expect((state as AuthAuthenticated).user.isActive, isTrue);
    });

    test('recheck when already active makes no state change', () async {
      final repo = _FakeAuthRepository()
        ..currentUser = _vendor(isActive: true);
      final container = _makeContainer(repo);
      addTearDown(container.dispose);

      await _waitForRestore(container);

      final before = container.read(authControllerProvider);
      await container
          .read(authControllerProvider.notifier)
          .recheckActiveStatus();
      final after = container.read(authControllerProvider);

      // State object should still be AuthAuthenticated; user unchanged.
      expect(after, isA<AuthAuthenticated>());
      expect((after as AuthAuthenticated).user.id,
          equals((before as AuthAuthenticated).user.id));
    });

    test('recheck when session disappears → AuthUnauthenticated', () async {
      final repo = _FakeAuthRepository()
        ..currentUser = _vendor(isActive: true);
      final container = _makeContainer(repo);
      addTearDown(container.dispose);

      await _waitForRestore(container);

      // Session removed (e.g. SharedPreferences cleared externally).
      repo.currentUser = null;
      await container
          .read(authControllerProvider.notifier)
          .recheckActiveStatus();

      expect(
          container.read(authControllerProvider), isA<AuthUnauthenticated>());
    });
  });

  group('AuthController — dodo_team members never go inactive', () {
    test('dodo_team with isActive=false is still AuthAuthenticated', () async {
      final dodoTeamUser = VendorUser(
        id: 'team-1',
        phone: '+919999999999',
        isActive: false,
        userType: 'dodo_team',
        dodoTeamId: 'team-1',
      );
      final repo = _FakeAuthRepository()..currentUser = dodoTeamUser;
      final container = _makeContainer(repo);
      addTearDown(container.dispose);

      await _waitForRestore(container);

      // dodo_team members use a different is_active column (dodo_teams.is_active)
      // and are not subject to vendor deactivation flow.
      expect(container.read(authControllerProvider), isA<AuthAuthenticated>());
    });
  });

  group('AuthController — permanent vendor deletion & reactivation', () {
    test('deleted vendor during active session is logged out to AuthUnauthenticated',
        () async {
      final repo = _FakeAuthRepository()
        ..currentUser = _vendor(isActive: true);
      final container = _makeContainer(repo);
      addTearDown(container.dispose);

      await _waitForRestore(container);
      expect(container.read(authControllerProvider), isA<AuthAuthenticated>());

      // Simulate admin permanently deleting the vendor.
      repo.isDeletedVendor = true;
      await container
          .read(authControllerProvider.notifier)
          .recheckActiveStatus();

      expect(
          container.read(authControllerProvider), isA<AuthUnauthenticated>());
      expect(repo.signedOut, isTrue);
      expect(repo.currentUser, isNull);
    });

    test('deleted vendor cannot restore session on cold start', () async {
      final repo = _FakeAuthRepository()
        ..currentUser = _vendor(isActive: true)
        ..isDeletedVendor = true;
      final container = _makeContainer(repo);
      addTearDown(container.dispose);

      await _waitForRestore(container);

      expect(
          container.read(authControllerProvider), isA<AuthUnauthenticated>());
      expect(repo.signedOut, isTrue);
    });

    test('deleted vendor can send OTP and proceed to re-registration', () async {
      final repo = _FakeAuthRepository()..isDeletedVendor = true;
      final container = _makeContainer(repo);
      addTearDown(container.dispose);

      await _waitForRestore(container);
      // Cold-start with no active row → unauthenticated.
      expect(container.read(authControllerProvider), isA<AuthUnauthenticated>());

      // sendOtp must succeed — no longer blocked for deleted vendors.
      await container
          .read(authControllerProvider.notifier)
          .sendOtp('+911234567890');

      expect(container.read(authControllerProvider), isA<AuthOtpSent>());
    });

    test('deleted vendor who verifies OTP gets a fresh profile, not an error',
        () async {
      final repo = _FakeAuthRepository()..isDeletedVendor = true;
      final container = _makeContainer(repo);
      addTearDown(container.dispose);

      await _waitForRestore(container);

      await container
          .read(authControllerProvider.notifier)
          .sendOtp('+911234567890');
      expect(container.read(authControllerProvider), isA<AuthOtpSent>());

      await container
          .read(authControllerProvider.notifier)
          .verifyOtp(phone: '+911234567890', token: '123456');

      // Fresh account: AuthAuthenticated with an empty business name.
      final state = container.read(authControllerProvider);
      expect(state, isA<AuthAuthenticated>());
      final user = (state as AuthAuthenticated).user;
      expect(user.isActive, isTrue);
      expect(user.name, equals(''));
    });

    test('deleted vendor mid-flight (deleted after OTP sent) still re-registers',
        () async {
      // Vendor starts with an active session, is deleted while OTP is in-flight.
      final repo = _FakeAuthRepository()
        ..currentUser = _vendor(isActive: true);
      final container = _makeContainer(repo);
      addTearDown(container.dispose);

      await _waitForRestore(container);

      // Temporarily leave active state to simulate a fresh OTP send.
      repo.currentUser = null;
      await container.read(authControllerProvider.notifier).signOut();
      await container
          .read(authControllerProvider.notifier)
          .sendOtp('+911234567890');
      expect(container.read(authControllerProvider), isA<AuthOtpSent>());

      // Admin deletes vendor before OTP verification completes.
      repo.isDeletedVendor = true;
      await container
          .read(authControllerProvider.notifier)
          .verifyOtp(phone: '+911234567890', token: '123456');

      // Should re-register, not error.
      final state = container.read(authControllerProvider);
      expect(state, isA<AuthAuthenticated>());
      expect((state as AuthAuthenticated).user.isActive, isTrue);
    });
  });
}
