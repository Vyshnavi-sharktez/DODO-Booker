import 'dart:async';

import 'package:customer_app/features/auth/providers/auth_provider.dart';
import 'package:customer_app/features/profile/screens/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';

void main() {
  testWidgets(
    'SettingsScreen displays dynamic version from PackageInfo.fromPlatform()',
    (WidgetTester tester) async {
      PackageInfo.setMockInitialValues(
        appName: 'DODO Booker',
        packageName: 'com.dodobookerapp.customer',
        version: '2.4.1',
        buildNumber: '12',
        buildSignature: '',
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            isAuthenticatedProvider.overrideWithValue(false),
          ],
          child: const MaterialApp(home: SettingsScreen()),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('DODO Booker v2.4.1'), findsOneWidget);
      expect(find.text('DODO Booker v1.0.0'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'SettingsScreen handles loading state gracefully before version resolves',
    (WidgetTester tester) async {
      final completer = Completer<PackageInfo>();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            isAuthenticatedProvider.overrideWithValue(false),
            appPackageInfoProvider.overrideWith((ref) => completer.future),
          ],
          child: const MaterialApp(home: SettingsScreen()),
        ),
      );

      expect(find.text('DODO Booker'), findsOneWidget);
      expect(find.textContaining('v1.0.0'), findsNothing);

      completer.complete(
        PackageInfo(
          appName: 'DODO Booker',
          packageName: 'com.dodobookerapp.customer',
          version: '3.1.0',
          buildNumber: '20',
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('DODO Booker v3.1.0'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'SettingsScreen handles PackageInfo errors gracefully without hardcoded version',
    (WidgetTester tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            isAuthenticatedProvider.overrideWithValue(false),
            appPackageInfoProvider.overrideWith(
              (ref) => Future<PackageInfo>.error(
                Exception('Platform metadata unavailable'),
              ),
            ),
          ],
          child: const MaterialApp(home: SettingsScreen()),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('DODO Booker'), findsOneWidget);
      expect(find.textContaining('v1.0.0'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'SettingsScreen handles empty version string gracefully',
    (WidgetTester tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            isAuthenticatedProvider.overrideWithValue(false),
            appPackageInfoProvider.overrideWith(
              (ref) async => PackageInfo(
                appName: 'DODO Booker',
                packageName: 'com.dodobookerapp.customer',
                version: '   ',
                buildNumber: '',
              ),
            ),
          ],
          child: const MaterialApp(home: SettingsScreen()),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('DODO Booker'), findsOneWidget);
      expect(find.text('DODO Booker v'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
