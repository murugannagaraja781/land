import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:real_estate_app/data/local/local_storage_service.dart';
import 'package:real_estate_app/features/admin/admin_ad_alert_service.dart';
import 'package:real_estate_app/features/admin/admin_dashboard_screen.dart';
import 'package:real_estate_app/features/admin/admin_users_screen.dart';
import 'package:real_estate_app/state/app_state_providers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Admin App Tests', () {
    late LocalStorageService storage;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      storage = await LocalStorageService.init();
    });

    test('AdminAdAlertService singleton and markHandled', () async {
      final service = AdminAdAlertService();
      await service.markHandled('prop_test_admin_1');
      expect(service, same(AdminAdAlertService()));
    });

    testWidgets('AdminDashboardScreen builds without errors', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localStorageServiceProvider.overrideWithValue(storage),
          ],
          child: const MaterialApp(
            home: AdminDashboardScreen(),
          ),
        ),
      );

      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(AdminDashboardScreen), findsOneWidget);
    });

    testWidgets('AdminUsersScreen builds without errors', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: AdminUsersScreen(),
        ),
      );

      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(AdminUsersScreen), findsOneWidget);
    });
  });
}
