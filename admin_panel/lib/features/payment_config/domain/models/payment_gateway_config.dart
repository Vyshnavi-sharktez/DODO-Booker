class PaymentGatewayConfig {
  final String gateway;
  final bool isEnabled;
  final String mode;
  final String displayName;
  final String publicKey;
  final String testPublicKey;
  final String livePublicKey;
  final Map<String, dynamic> extraConfig;

  const PaymentGatewayConfig({
    required this.gateway,
    required this.isEnabled,
    required this.mode,
    required this.displayName,
    required this.publicKey,
    this.testPublicKey = '',
    this.livePublicKey = '',
    required this.extraConfig,
  });

  factory PaymentGatewayConfig.empty(String gateway) => PaymentGatewayConfig(
        gateway: gateway,
        isEnabled: false,
        mode: 'test',
        displayName: '',
        publicKey: '',
        testPublicKey: '',
        livePublicKey: '',
        extraConfig: const {},
      );

  factory PaymentGatewayConfig.fromJson(Map<String, dynamic> json) {
    final mode = (json['mode'] as String?) ?? 'test';
    final pubKey = (json['public_key'] as String?) ?? '';
    final rawTestKey = (json['test_public_key'] as String?) ?? '';
    final rawLiveKey = (json['live_public_key'] as String?) ?? '';

    final testKey = rawTestKey.isNotEmpty
        ? rawTestKey
        : (pubKey.startsWith('rzp_test_') || (mode == 'test' && !pubKey.startsWith('rzp_live_'))
            ? pubKey
            : '');
    final liveKey = rawLiveKey.isNotEmpty
        ? rawLiveKey
        : (pubKey.startsWith('rzp_live_') || (mode == 'live' && !pubKey.startsWith('rzp_test_'))
            ? pubKey
            : '');

    return PaymentGatewayConfig(
      gateway: json['gateway'] as String,
      isEnabled: (json['is_enabled'] as bool?) ?? false,
      mode: mode,
      displayName: (json['display_name'] as String?) ?? '',
      publicKey: pubKey,
      testPublicKey: testKey,
      livePublicKey: liveKey,
      extraConfig:
          (json['extra_config'] as Map<String, dynamic>?) ?? const {},
    );
  }

  Map<String, dynamic> toJson() => {
        'gateway': gateway,
        'is_enabled': isEnabled,
        'mode': mode,
        'display_name': displayName,
        'public_key': mode == 'live' ? livePublicKey : testPublicKey,
        'test_public_key': testPublicKey,
        'live_public_key': livePublicKey,
        'extra_config': extraConfig,
      };

  PaymentGatewayConfig copyWith({
    bool? isEnabled,
    String? mode,
    String? displayName,
    String? publicKey,
    String? testPublicKey,
    String? livePublicKey,
    Map<String, dynamic>? extraConfig,
  }) =>
      PaymentGatewayConfig(
        gateway: gateway,
        isEnabled: isEnabled ?? this.isEnabled,
        mode: mode ?? this.mode,
        displayName: displayName ?? this.displayName,
        publicKey: publicKey ?? this.publicKey,
        testPublicKey: testPublicKey ?? this.testPublicKey,
        livePublicKey: livePublicKey ?? this.livePublicKey,
        extraConfig: extraConfig ?? this.extraConfig,
      );
}
