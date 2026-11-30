import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../auth/application/providers/auth_provider.dart';
import '../../../auth/domain/models/admin_user.dart';
import '../../data/notifications_repository.dart';
import '../../domain/models/app_notification.dart';

final notificationsRepositoryProvider =
    Provider<NotificationsRepository>((ref) {
  return NotificationsRepository(ref.watch(supabaseClientProvider));
});

class NotificationsNotifier
    extends StateNotifier<AsyncValue<List<AppNotification>>> {
  final NotificationsRepository _repo;
  final Ref _ref;

  NotificationsNotifier(this._repo, this._ref)
      : super(const AsyncValue.loading()) {
    _load();
  }

  bool _isVisibleToCurrentAdmin(AppNotification n) {
    final user = _ref.read(currentAdminUserProvider);
    if (user == null) return false;
    return user.canViewNotification(
      userType: n.userType,
      targetUserId: n.userId,
      notificationType: n.notificationType,
      entityType: n.entityType,
    );
  }

  Future<void> _load() async {
    final user = _ref.read(currentAdminUserProvider);
    if (user == null) {
      state = const AsyncValue.data([]);
      return;
    }
    state = const AsyncValue.loading();
    state = await AsyncValue.guard(() async {
      final fetched = await _repo.fetchNotifications();
      return fetched.where(_isVisibleToCurrentAdmin).toList();
    });
  }

  Future<void> refresh() => _load();

  Future<void> createNotification({
    required String userType,
    required String userId,
    required String title,
    required String message,
    required String notificationType,
    String? entityType,
    String? entityId,
  }) async {
    final created = await _repo.createNotification(
      userType: userType,
      userId: userId,
      title: title,
      message: message,
      notificationType: notificationType,
      entityType: entityType,
      entityId: entityId,
    );
    if (!_isVisibleToCurrentAdmin(created)) return;
    final current = state.valueOrNull ?? [];
    state = AsyncValue.data([created, ...current]);
  }

  // ── Realtime payload handlers (no DB round-trip, no stale-read race) ───────

  void applyRealtimeInsert(Map<String, dynamic> record) {
    if ((record['user_type'] as String?) != 'admin') return;
    final inserted = AppNotification.fromMap(record);
    if (!_isVisibleToCurrentAdmin(inserted)) return;
    final current = state.valueOrNull;
    if (current == null) {
      _load();
      return;
    }
    if (current.any((n) => n.id == inserted.id)) return;
    state = AsyncValue.data([inserted, ...current]);
  }

  void applyRealtimeUpdate(Map<String, dynamic> record) {
    final id = record['id'] as String?;
    if (id == null) return;
    final current = state.valueOrNull;
    if (current == null) return;
    final updated = AppNotification.fromMap(record);
    if (!_isVisibleToCurrentAdmin(updated)) {
      state = AsyncValue.data(current.where((n) => n.id != id).toList());
      return;
    }
    final idx = current.indexWhere((n) => n.id == id);
    if (idx == -1) {
      state = AsyncValue.data([updated, ...current]);
      return;
    }
    final newList = List<AppNotification>.from(current);
    newList[idx] = updated;
    state = AsyncValue.data(newList);
  }

  void applyRealtimeDelete(String id) {
    final current = state.valueOrNull;
    if (current == null) return;
    state = AsyncValue.data(current.where((n) => n.id != id).toList());
  }

  // ─────────────────────────────────────────────────────────────────────────────

  Future<void> toggleRead(String id, {required bool currentIsRead}) async {
    final newIsRead = !currentIsRead;
    final current = state.valueOrNull;
    if (current != null) {
      state = AsyncValue.data(
        current
            .map((n) => n.id == id ? n.copyWith(isRead: newIsRead) : n)
            .toList(),
      );
    }
    try {
      await _repo.updateReadStatus(id, isRead: newIsRead);
    } catch (e) {
      await _load();
      rethrow;
    }
  }

  Future<void> bulkMarkAsRead(List<String> ids) async {
    final current = state.valueOrNull;
    if (current != null) {
      final idSet = ids.toSet();
      state = AsyncValue.data(
        current
            .map((n) => idSet.contains(n.id) ? n.copyWith(isRead: true) : n)
            .toList(),
      );
    }
    try {
      await _repo.bulkMarkAsRead(ids);
    } catch (e) {
      await _load();
      rethrow;
    }
  }

  Future<void> deleteNotification(String id) async {
    await _repo.deleteNotification(id);
    final current = state.valueOrNull;
    if (current != null) {
      state = AsyncValue.data(current.where((n) => n.id != id).toList());
    }
  }

  Future<void> bulkDelete(List<String> ids) async {
    await _repo.bulkDelete(ids);
    final current = state.valueOrNull;
    if (current != null) {
      final idSet = ids.toSet();
      state = AsyncValue.data(
          current.where((n) => !idSet.contains(n.id)).toList());
    }
  }
}

final notificationsNotifierProvider = StateNotifierProvider<
    NotificationsNotifier, AsyncValue<List<AppNotification>>>((ref) {
  final notifier = NotificationsNotifier(
    ref.watch(notificationsRepositoryProvider),
    ref,
  );
  ref.listen<AdminUser?>(currentAdminUserProvider, (prev, next) {
    if (prev?.id != next?.id ||
        prev?.isSuperAdmin != next?.isSuperAdmin ||
        prev?.permissions.length != next?.permissions.length ||
        (prev != null &&
            next != null &&
            !prev.permissions.containsAll(next.permissions))) {
      notifier.refresh();
    }
  });
  return notifier;
});

/// Unread count — useful for badge indicators.
final unreadCountProvider = Provider<int>((ref) {
  final notifications =
      ref.watch(notificationsNotifierProvider).valueOrNull ?? [];
  return notifications.where((n) => !n.isRead).length;
});
