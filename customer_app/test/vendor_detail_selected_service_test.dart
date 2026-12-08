import 'dart:async';

import 'package:customer_app/features/address/services/address_providers.dart';
import 'package:customer_app/features/address/services/address_service.dart';
import 'package:customer_app/features/amc/providers/amc_provider.dart';
import 'package:customer_app/features/catalog/providers/catalog_providers.dart';
import 'package:customer_app/features/category/services/category_providers.dart';
import 'package:customer_app/features/reviews/services/review_providers.dart';
import 'package:customer_app/features/vendor_catalog/models/vcs_category_model.dart';
import 'package:customer_app/features/vendor_catalog/models/vcs_vendor_model.dart';
import 'package:customer_app/features/vendor_catalog/providers/vcs_providers.dart';
import 'package:customer_app/features/vendor_catalog/screens/vendor_detail_screen.dart';
import 'package:customer_app/features/vendor_custom_service/models/vendor_custom_service_model.dart';
import 'package:customer_app/features/vendor_custom_service/widgets/vendor_custom_service_sheet.dart';
import 'package:customer_app/models/address_model.dart';
import 'package:customer_app/routes/app_router.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubAddressService extends Fake implements AddressService {
  @override
  Future<List<AddressModel>> fetchAddresses() async => const [];
}

const _vendorId = 'vendor-1';

const _vendorProfile = VcsVendorModel(
  id: _vendorId,
  businessName: 'Aqua Care Experts',
  serviceCount: 3,
  isOnline: true,
);

const _tankFull = VendorCustomServiceModel(
  id: 'svc-tank',
  serviceName: 'Tank',
  activePrice: 799,
  vendorId: _vendorId,
  vendorName: 'Aqua Care Experts',
  vendorNodeId: 'vn-water-tank',
  vendorRootCategoryName: 'Plumbing',
  categoryName: 'Water Tank',
);

const _pipeFixFull = VendorCustomServiceModel(
  id: 'svc-pipe',
  serviceName: 'Pipe Fix',
  activePrice: 399,
  vendorId: _vendorId,
  vendorName: 'Aqua Care Experts',
  vendorNodeId: 'vn-water-tank',
  vendorRootCategoryName: 'Plumbing',
  categoryName: 'Water Tank',
);

const _wiringFull = VendorCustomServiceModel(
  id: 'svc-wiring',
  serviceName: 'Wiring Check',
  activePrice: 499,
  vendorId: _vendorId,
  vendorName: 'Aqua Care Experts',
  vendorNodeId: 'vn-electrical',
  vendorRootCategoryName: 'Electrical',
  categoryName: 'Electrical',
);

/// Minimal model returned by `search_vendor_custom_services` RPC (no vendorNodeId,
/// no sourceCatalogNodeId, no categoryName, no vendorRootCategoryName).
const _tankFromSearch = VendorCustomServiceModel(
  id: 'svc-tank',
  serviceName: 'Tank',
  activePrice: 799,
  vendorId: _vendorId,
  vendorName: 'Aqua Care Experts',
);

final _vendorTree = <String, VcsTreeNode>{
  'vn-plumbing': const VcsTreeNode(
    id: 'vn-plumbing',
    name: 'Plumbing',
    parentId: null,
    sortOrder: 0,
  ),
  'vn-water-tank': const VcsTreeNode(
    id: 'vn-water-tank',
    name: 'Water Tank',
    parentId: 'vn-plumbing',
    sortOrder: 0,
  ),
  'vn-electrical': const VcsTreeNode(
    id: 'vn-electrical',
    name: 'Electrical',
    parentId: null,
    sortOrder: 1,
  ),
};

List<Override> _baseOverrides({
  required List<VendorCustomServiceModel> services,
  Future<Map<String, VcsTreeNode>>? vendorTreeFuture,
  Map<String, VcsTreeNode> dodoTree = const {},
}) {
  return [
    vendorVcsProvider((vendorId: _vendorId, categoryId: null))
        .overrideWith((ref) => Stream.value(services)),
    vendorNodeTreeProvider(_vendorId).overrideWith(
      (ref) => vendorTreeFuture ?? Future.value(_vendorTree),
    ),
    vcsCatalogTreeProvider.overrideWith((ref) => Future.value(dodoTree)),
    allVcsVendorsProvider
        .overrideWith((ref) => Stream.value(const [_vendorProfile])),
    vcsCategoriesProvider
        .overrideWith((ref) => Stream.value(const <VcsCategoryModel>[])),
    addressNotifierProvider.overrideWith(
      (ref) => AddressNotifier(_StubAddressService(), autoLoad: false),
    ),
    for (final s in services) ...[
      serviceAttributesProvider(s.id)
          .overrideWith((ref) => Stream.value(const [])),
      customServiceFaqsProvider(s.id)
          .overrideWith((ref) => Future.value(const [])),
      vendorServiceAddonsProvider(s.id)
          .overrideWith((ref) => Stream.value(const [])),
      reviewsForCustomServiceProvider(s.id)
          .overrideWith((ref) => Future.value(const [])),
      vcsShowcasePhotosProvider(s.id)
          .overrideWith((ref) => Future.value(const [])),
      vcsAmcPlansProvider(s.id)
          .overrideWith((ref) => Future.value(const [])),
      vcsAvailabilityProvider((serviceId: s.id, vendorId: null, lat: null, lng: null))
          .overrideWith((ref) => Future.value((status: 'active', message: null))),
    ],
  ];
}

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
    'Directly opening VendorDetailScreen (selectedService == null) shows root categories and does not open View Details dialog',
    (tester) async {
      tester.view.physicalSize = const Size(640, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final services = [_tankFull, _pipeFixFull, _wiringFull];

      await tester.pumpWidget(
        ProviderScope(
          overrides: _baseOverrides(services: services),
          child: const MaterialApp(
            home: VendorDetailScreen(
              vendorId: _vendorId,
              vendorName: 'Aqua Care Experts',
              initialVendor: _vendorProfile,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Root categories are displayed in the main grid + chip row.
      expect(find.text('Plumbing'), findsWidgets);
      expect(find.text('Electrical'), findsWidgets);

      // Leaf service cards and View Details dialog are NOT shown at root level.
      expect(find.text('View Details'), findsNothing);
      expect(find.text('Add to Cart'), findsNothing);
      expect(find.text('Tank'), findsNothing);
      expect(find.byType(VendorCustomServiceScreen), findsNothing);
    },
  );

  testWidgets(
    'Opening VendorDetailScreen from search initializes main content to selected service, opens View Details dialog, and Back steps to previous page (not Home)',
    (tester) async {
      tester.view.physicalSize = const Size(640, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final services = [_tankFull, _pipeFixFull, _wiringFull];
      final vendorTreeCompleter = Completer<Map<String, VcsTreeNode>>();
      final navKey = GlobalKey<NavigatorState>();

      await tester.pumpWidget(
        ProviderScope(
          overrides: _baseOverrides(
            services: services,
            vendorTreeFuture: vendorTreeCompleter.future,
          ),
          child: MaterialApp(
            navigatorKey: navKey,
            home: Builder(
              builder: (ctx) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () {
                      Navigator.of(ctx).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const VendorDetailScreen(
                            vendorId: _vendorId,
                            vendorName: 'Aqua Care Experts',
                            selectedService: _tankFromSearch,
                          ),
                        ),
                      );
                    },
                    child: const Text('Home Screen Sentinel'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      // Push VendorDetailScreen from Home Screen.
      await tester.tap(find.text('Home Screen Sentinel'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      // While vendorNodeTreeProvider is still loading, shows spinner and does NOT
      // flash root categories or open dialog prematurely.
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('Electrical'), findsNothing);
      expect(find.byType(VendorCustomServiceScreen), findsNothing);

      // Resolve vendorNodeTreeProvider.
      vendorTreeCompleter.complete(_vendorTree);
      await tester.pumpAndSettle();

      // 1. View Details dialog opened automatically for the full resolved service.
      expect(find.byType(VendorCustomServiceScreen), findsOneWidget);

      // 2. Dismiss the View Details dialog to inspect the background main content.
      navKey.currentState!.pop();
      await tester.pumpAndSettle();
      expect(find.byType(VendorCustomServiceScreen), findsNothing);

      // Background main content directly displays ONLY the selected service (Tank).
      expect(find.text('View Details'), findsOneWidget);
      expect(find.text('Add to Cart'), findsOneWidget);
      expect(find.text('₹799'), findsOneWidget);
      expect(find.text('Tank'), findsNWidgets(2)); // chip + card
      expect(find.text('Pipe Fix'), findsOneWidget); // chip only
      expect(find.text('₹399'), findsNothing);
      expect(find.text('Electrical'), findsNothing);
      expect(find.text('Water Tank'), findsOneWidget); // breadcrumb

      // 3. First Back nav click goes to previous level (Plumbing -> Water Tank subcategory),
      //    NOT back to Home Screen!
      await tester.tap(find.byIcon(Icons.arrow_back_rounded).first);
      await tester.pumpAndSettle();
      expect(find.text('Home Screen Sentinel'), findsNothing);
      expect(find.byType(VendorDetailScreen), findsOneWidget);
      expect(find.text('Water Tank'), findsWidgets);
      expect(find.text('Electrical'), findsNothing);

      // 4. Second Back nav click goes to vendor root categories (Plumbing + Electrical),
      //    STILL NOT back to Home Screen!
      await tester.tap(find.byIcon(Icons.arrow_back_rounded).first);
      await tester.pumpAndSettle();
      expect(find.text('Home Screen Sentinel'), findsNothing);
      expect(find.byType(VendorDetailScreen), findsOneWidget);
      expect(find.text('Plumbing'), findsWidgets);
      expect(find.text('Electrical'), findsWidgets);
      expect(find.text('View Details'), findsNothing);
    },
  );

  testWidgets(
    'Opening VendorDetailScreen from search works for hybrid node with both child subcategories and direct leaf services',
    (tester) async {
      tester.view.physicalSize = const Size(640, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      const directTank = VendorCustomServiceModel(
        id: 'svc-direct-tank',
        serviceName: 'Tank',
        activePrice: 899,
        vendorId: _vendorId,
        vendorName: 'Aqua Care Experts',
        vendorNodeId: 'vn-plumbing',
        vendorRootCategoryName: 'Plumbing',
        categoryName: 'Plumbing',
      );
      const directTap = VendorCustomServiceModel(
        id: 'svc-direct-tap',
        serviceName: 'Tap Repair',
        activePrice: 249,
        vendorId: _vendorId,
        vendorName: 'Aqua Care Experts',
        vendorNodeId: 'vn-plumbing',
        vendorRootCategoryName: 'Plumbing',
        categoryName: 'Plumbing',
      );
      const nestedPipe = VendorCustomServiceModel(
        id: 'svc-nested-pipe',
        serviceName: 'Pipe Fix',
        activePrice: 399,
        vendorId: _vendorId,
        vendorName: 'Aqua Care Experts',
        vendorNodeId: 'vn-water-tank',
        vendorRootCategoryName: 'Plumbing',
        categoryName: 'Water Tank',
      );

      final services = [directTank, directTap, nestedPipe];
      final navKey = GlobalKey<NavigatorState>();

      await tester.pumpWidget(
        ProviderScope(
          overrides: _baseOverrides(services: services),
          child: MaterialApp(
            navigatorKey: navKey,
            home: const VendorDetailScreen(
              vendorId: _vendorId,
              vendorName: 'Aqua Care Experts',
              selectedService: VendorCustomServiceModel(
                id: 'svc-direct-tank',
                serviceName: 'Tank',
                activePrice: 899,
                vendorId: _vendorId,
                vendorName: 'Aqua Care Experts',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // View Details dialog opened automatically.
      expect(find.byType(VendorCustomServiceScreen), findsOneWidget);

      // Dismiss dialog and check background content.
      navKey.currentState!.pop();
      await tester.pumpAndSettle();

      expect(find.text('View Details'), findsOneWidget);
      expect(find.text('₹899'), findsOneWidget);
      expect(find.text('₹249'), findsNothing);
      expect(find.text('Tank'), findsNWidgets(2)); // chip + card

      // Tapping All restores the full Plumbing category view.
      await tester.tap(find.text('All'));
      await tester.pumpAndSettle();
      expect(find.text('View Details'), findsNWidgets(2));
      expect(find.text('₹899'), findsOneWidget);
      expect(find.text('₹249'), findsOneWidget);
    },
  );

  testWidgets(
    'Opening VendorDetailScreen from search resolves DODO catalog hierarchy (sourceCatalogNodeId)',
    (tester) async {
      tester.view.physicalSize = const Size(640, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      const dodoTank = VendorCustomServiceModel(
        id: 'svc-dodo-tank',
        serviceName: 'Tank',
        activePrice: 650,
        vendorId: _vendorId,
        vendorName: 'Aqua Care Experts',
        sourceCatalogNodeId: 'cn-tank-leaf',
        vendorRootCategoryName: 'Cleaning',
        categoryName: 'Tank Cleaning',
      );
      const dodoSofa = VendorCustomServiceModel(
        id: 'svc-dodo-sofa',
        serviceName: 'Sofa Clean',
        activePrice: 999,
        vendorId: _vendorId,
        vendorName: 'Aqua Care Experts',
        sourceCatalogNodeId: 'cn-sofa-leaf',
        vendorRootCategoryName: 'Furniture',
        categoryName: 'Sofa',
      );
      const dodoTree = <String, VcsTreeNode>{
        'cn-cleaning': VcsTreeNode(id: 'cn-cleaning', name: 'Cleaning', parentId: null, sortOrder: 0),
        'cn-tank-sub': VcsTreeNode(id: 'cn-tank-sub', name: 'Tank Cleaning', parentId: 'cn-cleaning', sortOrder: 0),
        'cn-tank-leaf': VcsTreeNode(id: 'cn-tank-leaf', name: 'Tank', parentId: 'cn-tank-sub', sortOrder: 0),
        'cn-furniture': VcsTreeNode(id: 'cn-furniture', name: 'Furniture', parentId: null, sortOrder: 1),
        'cn-sofa-leaf': VcsTreeNode(id: 'cn-sofa-leaf', name: 'Sofa Clean', parentId: 'cn-furniture', sortOrder: 0),
      };
      final navKey = GlobalKey<NavigatorState>();

      await tester.pumpWidget(
        ProviderScope(
          overrides: _baseOverrides(
            services: [dodoTank, dodoSofa],
            vendorTreeFuture: Future.value(const {}),
            dodoTree: dodoTree,
          ),
          child: MaterialApp(
            navigatorKey: navKey,
            home: const VendorDetailScreen(
              vendorId: _vendorId,
              vendorName: 'Aqua Care Experts',
              selectedService: VendorCustomServiceModel(
                id: 'svc-dodo-tank',
                serviceName: 'Tank',
                activePrice: 650,
                vendorId: _vendorId,
                vendorName: 'Aqua Care Experts',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(VendorCustomServiceScreen), findsOneWidget);
      navKey.currentState!.pop();
      await tester.pumpAndSettle();

      expect(find.text('View Details'), findsOneWidget);
      expect(find.text('₹650'), findsOneWidget);
      expect(find.text('Furniture'), findsNothing);
      expect(find.text('Tank Cleaning'), findsOneWidget);
    },
  );

  testWidgets(
    'GoRouter flow (Home -> Search -> vcVendorDirect with selectedService): opens View Details dialog, shows selected service behind it, and Back steps through previous vendor pages then back to Search (never jumping to Home)',
    (tester) async {
      tester.view.physicalSize = const Size(640, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final services = [_tankFull, _pipeFixFull, _wiringFull];
      final rootNavKey = GlobalKey<NavigatorState>();

      final router = GoRouter(
        navigatorKey: rootNavKey,
        initialLocation: '/',
        routes: [
          GoRoute(
            path: '/',
            builder: (ctx, _) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => ctx.push('/search'),
                  child: const Text('HOME_SENTINEL'),
                ),
              ),
            ),
          ),
          GoRoute(
            path: '/search',
            builder: (ctx, _) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => ctx.push(
                    AppRoutes.vcVendorDirect.replaceFirst(':vendorId', _vendorId),
                    extra: {
                      'vendorName': _tankFromSearch.vendorName,
                      'selectedService': _tankFromSearch,
                    },
                  ),
                  child: const Text('SEARCH_RESULT_TANK'),
                ),
              ),
            ),
          ),
          GoRoute(
            path: AppRoutes.vcVendorDirect,
            builder: (_, state) {
              final vendorId = state.pathParameters['vendorId']!;
              final extra = state.extra as Map<String, dynamic>?;
              return VendorDetailScreen(
                vendorId: vendorId,
                vendorName: extra?['vendorName'] as String?,
                selectedService:
                    extra?['selectedService'] as VendorCustomServiceModel?,
              );
            },
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: _baseOverrides(services: services),
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      // Home -> Search -> Tap Tank search result.
      await tester.tap(find.text('HOME_SENTINEL'));
      await tester.pumpAndSettle();
      expect(find.text('SEARCH_RESULT_TANK'), findsOneWidget);

      await tester.tap(find.text('SEARCH_RESULT_TANK'));
      await tester.pumpAndSettle();

      // View Details dialog opened automatically.
      expect(find.byType(VendorCustomServiceScreen), findsOneWidget);

      // Dismiss View Details dialog -> main content shows Tank.
      rootNavKey.currentState!.pop();
      await tester.pumpAndSettle();
      expect(find.byType(VendorCustomServiceScreen), findsNothing);
      expect(find.text('₹799'), findsOneWidget);
      expect(find.text('View Details'), findsOneWidget);
      expect(find.text('Electrical'), findsNothing);

      // Back #1 -> previous page (Plumbing subcategories), NOT Home, NOT Search.
      await tester.tap(find.byIcon(Icons.arrow_back_rounded).first);
      await tester.pumpAndSettle();
      expect(find.byType(VendorDetailScreen), findsOneWidget);
      expect(find.text('Water Tank'), findsWidgets);
      expect(find.text('HOME_SENTINEL'), findsNothing);
      expect(find.text('SEARCH_RESULT_TANK'), findsNothing);

      // Back #2 -> vendor root categories, STILL NOT Home, NOT Search.
      await tester.tap(find.byIcon(Icons.arrow_back_rounded).first);
      await tester.pumpAndSettle();
      expect(find.byType(VendorDetailScreen), findsOneWidget);
      expect(find.text('Plumbing'), findsWidgets);
      expect(find.text('Electrical'), findsWidgets);
      expect(find.text('HOME_SENTINEL'), findsNothing);
      expect(find.text('SEARCH_RESULT_TANK'), findsNothing);

      // Back #3 from vendor root -> pops back to Search (previous route), NOT Home!
      await tester.tap(find.byIcon(Icons.arrow_back_rounded).first);
      await tester.pumpAndSettle();
      expect(find.text('SEARCH_RESULT_TANK'), findsOneWidget);
      expect(find.text('HOME_SENTINEL'), findsNothing);
    },
  );
}
