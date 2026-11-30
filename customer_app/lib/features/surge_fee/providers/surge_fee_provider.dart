import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/surge_fee_model.dart';
import '../services/surge_fee_service.dart';

final surgeFeeSettingsProvider = FutureProvider<SurgeFeeModel>(
  (ref) => SurgeFeeService().getSettings(),
);

/// Scoped surge resolution: global master switch → relationship-scoped → node-scoped → global fallback.
/// If the global surge fee is disabled, returns the global (disabled) model immediately
/// without consulting catalog overrides.
/// Key: ({serviceId, parentNodeId?, customServiceId?}).
/// Set customServiceId for vendor custom services; parentNodeId for DODO catalog services.
final resolvedSurgeFeeProvider = FutureProvider.family<SurgeFeeModel,
    ({String serviceId, String? parentNodeId, String? customServiceId})>(
  (ref, key) async {
    final global = await ref.watch(surgeFeeSettingsProvider.future);
    // VCS services may have their own surge config independent of the global switch.
    if (!global.isEnabled && key.customServiceId == null) return global;
    return SurgeFeeService().getResolvedSurgeFeeForService(
      key.serviceId,
      key.parentNodeId,
      customServiceId: key.customServiceId,
    );
  },
);
