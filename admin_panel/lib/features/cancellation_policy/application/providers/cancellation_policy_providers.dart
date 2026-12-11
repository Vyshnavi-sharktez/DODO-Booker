import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../data/cancellation_policy_repository.dart';
import '../../domain/models/cancellation_policy.dart';

final _repoProvider = Provider<CancellationPolicyRepository>(
  (ref) => CancellationPolicyRepository(Supabase.instance.client),
);

final cancellationPoliciesProvider =
    StreamProvider<List<CancellationPolicy>>((ref) {
  final repo = ref.watch(_repoProvider);
  final client = Supabase.instance.client;
  final controller = StreamController<List<CancellationPolicy>>();

  Future<void> reload() async {
    if (controller.isClosed) return;
    try {
      controller.add(await repo.fetchPolicies());
    } catch (e, st) {
      if (!controller.isClosed) controller.addError(e, st);
    }
  }

  reload();

  final channel = client
      .channel('cancellation_policy_realtime')
      .onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'cancellation_policies',
        callback: (_) => reload(),
      )
      .onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'cancellation_policy_slabs',
        callback: (_) => reload(),
      )
      .subscribe();

  ref.onDispose(() async {
    await channel.unsubscribe();
    await controller.close();
  });

  return controller.stream;
});
