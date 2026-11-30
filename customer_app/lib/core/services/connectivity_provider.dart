import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final connectivityProvider = StreamProvider<List<ConnectivityResult>>((ref) {
  return Connectivity().onConnectivityChanged;
});

final isOnlineProvider = Provider<bool>((ref) {
  return ref.watch(connectivityProvider).whenOrNull(
        data: (results) => results.any((r) => r != ConnectivityResult.none),
      ) ??
      true;
});
