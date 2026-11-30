import 'dart:convert';

import 'package:bed_space/data/models/app_reminders.dart';
import 'package:bed_space/data/models/booking_model.dart';
import 'package:bed_space/data/models/payment_model.dart';
import 'package:bed_space/data/models/tenant_model.dart';
import 'package:bed_space/data/repositories/management_repository.dart';
import 'package:bed_space/data/services/push_service.dart';
import 'package:bed_space/data/services/reminder_store.dart';
import 'package:bed_space/data/services/subscription_service.dart';
import 'package:bed_space/presentation/blocs/management/management_bloc.dart';
import 'package:bed_space/presentation/screens/notifications_screen.dart';
import 'package:bed_space/presentation/widgets/reminders.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

TenantModel tenant(String id, String name, {int dueDay = 5}) => TenantModel(
    tenantId: id,
    tenantName: name,
    phone: '+971500000000',
    buildingId: 'b',
    roomId: 'r',
    bedId: 'bed-$id',
    rentAmount: 1000,
    advanceAmount: 0,
    joiningDate: DateTime(2026, 1, 1),
    rentDueDay: dueDay,
    active: true);

PaymentModel pay(String id, double amount, String month) => PaymentModel(
    tenantId: id,
    amount: amount,
    paymentMonth: month,
    paidDate: DateTime(2026));

AccountAccess access(Map<String, dynamic> extra) => AccountAccess.fromJson({
      'allowed': true,
      'suspended': false,
      'server_now': '2026-11-20T08:00:00Z',
      'trial_ends_at': '2026-11-22T00:00:00Z',
      'access_until': '2026-11-22T00:00:00Z',
      ...extra,
    });

class _Repository extends Fake implements ManagementRepository {}

class _Bloc extends ManagementBloc {
  _Bloc(ManagementLoaded data) : super(repository: _Repository()) {
    emit(data);
  }
}

class _FakePush extends PushService {
  _FakePush(String state)
      : super(
            state: () async => state,
            enable: (_) async => '',
            disable: () async => '',
            call: (_) async => {});
}

void main() {
  group('reminders', () {
    final now = DateTime(2026, 11, 20, 9);

    test('rent is grouped by how urgent it is', () {
      final reminders = buildReminders(
        tenants: [
          tenant('a', 'Ali'),
          tenant('b', 'Bea'),
          tenant('c', 'Cem', dueDay: 20),
          tenant('d', 'Dev', dueDay: 22),
          tenant('e', 'Eve', dueDay: 28),
        ],
        payments: [
          pay('b', 400, '2026-11'),
          // October paid by everyone but Ali.
          for (final id in ['b', 'c', 'd', 'e']) pay(id, 1000, '2026-10'),
        ],
        rooms: const [],
        buildings: const [],
        now: now,
      );
      final kinds = {
        for (final r in reminders)
          '${r.kind.name}:${r.tenant?.tenantName}:${r.month}'
      };
      expect(kinds, {
        'rentOverdue:Ali:2026-10',
        'rentOverdue:Ali:2026-11',
        'rentPartial:Bea:2026-11',
        'rentDueToday:Cem:2026-11',
        'rentDueSoon:Dev:2026-11',
      });
      // Urgent first.
      expect(reminders.first.level, ReminderLevel.urgent);
      expect(reminders.last.kind, ReminderKind.rentDueSoon);
      expect(
          reminders.firstWhere((r) => r.kind == ReminderKind.rentPartial).body,
          contains('AED 600 still to pay'));
    });

    test('how early to remind is adjustable', () {
      List<AppReminder> withDays(int days) => buildReminders(
          tenants: [tenant('d', 'Dev', dueDay: 25)],
          payments: [pay('d', 1000, '2026-10')],
          rooms: const [],
          buildings: const [],
          daysBefore: days,
          now: now);
      expect(withDays(3), isEmpty);
      expect(withDays(5).single.title, 'Rent due in 5 days · Dev');
    });

    test('bookings, membership and Google are included', () {
      final reminders = buildReminders(
        tenants: const [],
        payments: const [],
        rooms: const [],
        buildings: const [],
        bookings: [
          BookingModel(
              bookingId: 'k1',
              tenantName: 'Moe',
              phone: '',
              buildingId: 'b',
              roomId: 'r',
              bedId: 'x',
              moveInDate: DateTime(2026, 11, 21),
              rentAmount: 900,
              advanceAmount: 0,
              rentPaid: 0,
              paymentDate: DateTime(2026, 11, 1),
              rentDueDay: 21),
        ],
        access: access({}),
        googleReconnect: true,
        now: now,
      );
      expect(reminders.map((r) => r.kind), [
        ReminderKind.googleReconnect,
        ReminderKind.trialEnding,
        ReminderKind.moveIn,
      ]);
      expect(reminders[1].title, 'Free trial ends in 2 days');
      expect(reminders[2].title, 'Moe moves in tomorrow');
    });

    test('a failed card payment is urgent', () {
      final reminders = buildReminders(
          tenants: const [],
          payments: const [],
          rooms: const [],
          buildings: const [],
          access: access({
            'in_grace': true,
            'grace_until': '2026-11-25T00:00:00Z',
            'subscription_status': 'past_due',
            'paid_until': '2026-11-18T00:00:00Z',
          }),
          now: now);
      expect(reminders.single.kind, ReminderKind.paymentFailed);
      expect(reminders.single.level, ReminderLevel.urgent);
    });
  });

  group('in-app', () {
    late ManagementLoaded data;
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      ReminderStore.reset();
      final month = DateTime.now();
      final key = '${month.year}-${month.month.toString().padLeft(2, '0')}';
      final last = DateTime(month.year, month.month - 1);
      final lastKey =
          '${last.year}-${last.month.toString().padLeft(2, '0')}';
      // Due on the 1st and unpaid: overdue (or due today on the 1st).
      data = ManagementLoaded(tenants: [
        tenant('a', 'Ali', dueDay: 1),
        tenant('b', 'Bea', dueDay: 1)
      ], payments: [
        pay('b', 1000, key),
        pay('a', 1000, lastKey),
        pay('b', 1000, lastKey),
      ]);
    });

    Widget app(Widget child) => BlocProvider<ManagementBloc>(
        create: (_) => _Bloc(data), child: MaterialApp(home: child));

    testWidgets('the bell shows unread reminders and clears once seen',
        (tester) async {
      await tester.pumpWidget(app(Scaffold(
          appBar: AppBar(actions: [
        NotificationBell(loadAccess: () async => null),
      ]))));
      await tester.pump();
      expect(find.text('1'), findsOneWidget);
      expect(find.byTooltip('Notifications, 1 unread'), findsOneWidget);

      await tester.pumpWidget(app(NotificationsScreen(
          loadAccess: () async => null, pushService: _FakePush('off'))));
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('Ali'), findsWidgets);
      expect(find.byKey(const ValueKey('new-dot')), findsOneWidget);
      expect(find.text('Remind on WhatsApp'), findsOneWidget);
      // Push invitation.
      expect(find.text('Turn on'), findsOneWidget);

      await tester.pumpWidget(app(Scaffold(
          appBar: AppBar(actions: [
        NotificationBell(loadAccess: () async => null),
      ]))));
      await tester.pump();
      expect(find.byTooltip('Notifications'), findsOneWidget);
    });

    testWidgets('fits a small phone with large text', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(BlocProvider<ManagementBloc>(
          create: (_) => _Bloc(data),
          child: MaterialApp(
              home: MediaQuery(
                  data: const MediaQueryData(
                      size: Size(320, 640), textScaler: TextScaler.linear(1.5)),
                  child: NotificationsScreen(
                      loadAccess: () async => null,
                      pushService: _FakePush('off'))))));
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(find.text('Remind on WhatsApp'), 200,
          scrollable: find.byType(Scrollable).first);
      expect(tester.takeException(), isNull);
    });

    testWidgets('nothing due shows an all caught up message', (tester) async {
      data = const ManagementLoaded();
      await tester.pumpWidget(app(NotificationsScreen(
          loadAccess: () async => null,
          pushService: _FakePush('unsupported'))));
      await tester.pump();
      expect(find.text("You're all caught up"), findsOneWidget);
      expect(find.text('Turn on'), findsNothing);
    });

    testWidgets('iPhone users are told to add the app to the Home Screen',
        (tester) async {
      await tester.pumpWidget(app(NotificationsScreen(
          loadAccess: () async => null, pushService: _FakePush('install'))));
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('Add to Home Screen'), findsOneWidget);
    });
  });

  group('push', () {
    test('turning on registers this device with the reminder setting',
        () async {
      final calls = <Map<String, dynamic>>[];
      final service = PushService(
        state: () async => 'off',
        enable: (key) async {
          expect(key, 'public-key');
          return jsonEncode({
            'endpoint': 'https://push.example/1',
            'keys': {'p256dh': 'p', 'auth': 'a'}
          });
        },
        disable: () async => 'https://push.example/1',
        call: (body) async {
          calls.add(body);
          return body['action'] == 'config' ? {'public_key': 'public-key'} : {};
        },
      );
      expect(await service.turnOn(daysBefore: 5), PushState.on);
      expect(calls.map((c) => c['action']), ['config', 'subscribe']);
      expect(calls.last['days_before'], 5);
      expect(calls.last['subscription']['endpoint'], 'https://push.example/1');

      expect(await service.turnOff(), PushState.off);
      expect(calls.last,
          {'action': 'unsubscribe', 'endpoint': 'https://push.example/1'});
    });

    test('declining the browser prompt leaves it off', () async {
      final service = PushService(
          state: () async => 'denied',
          enable: (_) async => '',
          disable: () async => '',
          call: (_) async => {'public_key': 'k'});
      expect(await service.turnOn(daysBefore: 3), PushState.denied);
    });

    test('a missing server is explained', () async {
      final service = PushService(
          state: () async => 'off',
          enable: (_) async => '',
          disable: () async => '',
          call: (_) async => {});
      await expectLater(
          service.turnOn(daysBefore: 3), throwsA(isA<StateError>()));
    });
  });
}
