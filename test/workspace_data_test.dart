import 'dart:convert';
import 'dart:typed_data';

import 'package:bed_space/data/repositories/management_repository.dart';
import 'package:bed_space/data/services/workspace_data_service.dart';
import 'package:bed_space/data/services/workspace_recovery.dart';
import 'package:bed_space/presentation/widgets/workspace_data_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

WorkspaceTabs sampleTabs({int rooms = 2}) => {
      for (final tab in WorkspaceRecovery.tabNames)
        tab: [
          WorkspaceRecovery.headers[tab]!.split(' ').cast<Object>(),
          if (tab == 'Rooms')
            for (var i = 0; i < rooms; i++) ['room-$i', 'b1', '$i', 2, true],
          if (tab == 'Buildings') ['b1', 'Marina', '', 1],
        ]
    };

class _Repository extends Fake implements ManagementRepository {
  int restores = 0;
  @override
  Future<bool> restoreWorkspace(Future<void> Function() replace) async {
    restores++;
    await replace();
    return true;
  }
}

class _Service extends WorkspaceDataService {
  final WorkspaceTabs current;
  WorkspaceTabs? replaced;
  bool hasBackup;
  _Service(this.current, {this.hasBackup = true})
      : super('sheet', owner: 'owner', token: () async => 'token');

  @override
  Future<WorkspaceTabs> currentTabs() async => current;
  @override
  Future<WorkspaceTabs> weeklyBackupTabs() async {
    if (!hasBackup) {
      throw const WorkspaceDataException('There is no weekly Backup yet.');
    }
    return sampleTabs(rooms: 1);
  }

  @override
  Future<void> replace(WorkspaceTabs tabs) async => replaced = tabs;
}

void main() {
  group('recovery files', () {
    test('a downloaded file can be read back after JSON round trip', () {
      final file = jsonDecode(
          jsonEncode(WorkspaceRecovery.recoveryFile('owner', sampleTabs())));
      final tabs = WorkspaceRecovery.readRecoveryFile('owner', file);
      expect(WorkspaceRecovery.counts(tabs)['Rooms'], 2);
      expect(WorkspaceRecovery.counts(tabs)['Tenants'], 0);
    });

    test('files from another account or app are refused clearly', () {
      final file = WorkspaceRecovery.recoveryFile('someone-else', sampleTabs());
      expect(
          () => WorkspaceRecovery.readRecoveryFile('owner', file),
          throwsA(isA<RecoveryException>().having(
              (e) => e.message, 'message', contains('different account'))));
      expect(() => WorkspaceRecovery.readRecoveryFile('owner', {'a': 1}),
          throwsA(isA<RecoveryException>()));
      final broken = sampleTabs()
        ..['Beds'] = [
          ['wrong']
        ];
      expect(
          () => WorkspaceRecovery.readRecoveryFile(
              'owner', WorkspaceRecovery.recoveryFile('owner', broken)),
          throwsA(isA<RecoveryException>()
              .having((e) => e.message, 'message', contains('Beds'))));
    });
  });

  group('Google Sheets', () {
    final metadata = {
      'sheets': [
        for (final (i, tab) in WorkspaceRecovery.tabNames
            .where((tab) => tab != 'Bookings')
            .indexed)
          {
            'properties': {
              'sheetId': i,
              'title': tab,
              'sheetType': 'GRID',
              'gridProperties': {'rowCount': 1000, 'columnCount': 20},
            }
          }
      ]
    };

    test('reads every tab, filling Bookings for older workspaces', () async {
      final client = MockClient((request) async {
        expect(request.headers['Authorization'], 'Bearer token');
        if (request.url.path.endsWith('values:batchGet')) {
          final ranges = request.url.queryParametersAll['ranges']!;
          expect(ranges, hasLength(6));
          return http.Response(
              jsonEncode({
                'valueRanges': [
                  for (final range in ranges)
                    {
                      'values': [
                        WorkspaceRecovery.headers[range.replaceAll("'", '')]!
                            .split(' ')
                      ]
                    }
                ]
              }),
              200);
        }
        return http.Response(jsonEncode(metadata), 200);
      });
      final tabs = await http.runWithClient(
          () => const WorkspaceRecovery('token').readTabs('sheet'),
          () => client);
      expect(tabs.keys, unorderedEquals(WorkspaceRecovery.tabNames));
      expect(tabs['Bookings']!.first.first, 'booking_id');
    });

    test('restores every tab in one request and adds a missing tab', () async {
      final bodies = <Map<String, dynamic>>[];
      final client = MockClient((request) async {
        if (request.method == 'POST') {
          bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
          return http.Response('{}', 200);
        }
        return http.Response(jsonEncode(metadata), 200);
      });
      await http.runWithClient(
          () => const WorkspaceRecovery('token')
              .replaceTabs('sheet', sampleTabs()),
          () => client);
      expect(bodies, hasLength(1));
      final requests = bodies.single['requests'] as List;
      expect(requests.where((r) => (r as Map).containsKey('updateCells')),
          hasLength(7));
      expect(requests.where((r) => (r as Map).containsKey('addSheet')),
          hasLength(1));
    });

    test('expired Google access is explained, not shown as a code', () async {
      final client = MockClient((_) async => http.Response('denied', 401));
      expect(
          http.runWithClient(
              () => const WorkspaceRecovery('token').readTabs('sheet'),
              () => client),
          throwsA(isA<RecoveryException>().having(
              (e) => e.message, 'message', contains('Reconnect Google'))));
    });
  });

  Future<void> openSheet(
      WidgetTester tester, _Service service, _Repository repository,
      {List<(String, Uint8List)>? saved, (String, Uint8List)? picked}) async {
    tester.view.physicalSize = const Size(400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: WorkspaceDataSheet(
                service: service,
                repository: repository,
                save: (name, bytes) async {
                  saved?.add((name, bytes));
                  return true;
                },
                pick: () async => picked))));
  }

  testWidgets('downloads a recovery file the app can restore later',
      (tester) async {
    final saved = <(String, Uint8List)>[];
    await openSheet(tester, _Service(sampleTabs()), _Repository(),
        saved: saved);
    await tester.tap(find.text('Download recovery file'));
    await tester.pumpAndSettle();
    expect(saved.single.$1, matches(RegExp(r'^Bedspace-Recovery-.*\.json$')));
    final file = jsonDecode(utf8.decode(saved.single.$2));
    expect(WorkspaceRecovery.readRecoveryFile('owner', file), isNotEmpty);
    expect(find.textContaining('Recovery file downloaded'), findsOneWidget);
  });

  testWidgets('restoring from a file shows the changes before replacing',
      (tester) async {
    final service = _Service(sampleTabs(rooms: 3));
    final repository = _Repository();
    final file = utf8.encode(
        jsonEncode(WorkspaceRecovery.recoveryFile('owner', sampleTabs())));
    await openSheet(tester, service, repository,
        picked: ('backup.json', Uint8List.fromList(file)));
    await tester.tap(find.text('From a recovery file'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Replace workspace data?'), findsOneWidget);
    expect(find.text('3'), findsOneWidget); // rooms now
    expect(find.text('2'), findsOneWidget); // rooms after

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(service.replaced, isNull);

    await tester.tap(find.text('From a recovery file'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Replace data'));
    await tester.pumpAndSettle();
    expect(repository.restores, 1);
    expect(WorkspaceRecovery.counts(service.replaced!)['Rooms'], 2);
    expect(find.text('Workspace restored from backup.json.'), findsOneWidget);
  });

  testWidgets('no weekly Backup yet is explained', (tester) async {
    await openSheet(
        tester, _Service(sampleTabs(), hasBackup: false), _Repository());
    await tester.tap(find.text('From the weekly Backup'));
    await tester.pumpAndSettle();
    expect(find.text('There is no weekly Backup yet.'), findsOneWidget);
    expect(find.text('Replace workspace data?'), findsNothing);
  });

  testWidgets('a wrong file is refused with a clear message', (tester) async {
    await openSheet(tester, _Service(sampleTabs()), _Repository(),
        picked: ('notes.json', Uint8List.fromList(utf8.encode('{"a":1}'))));
    await tester.tap(find.text('From a recovery file'));
    await tester.pumpAndSettle();
    expect(
        find.text('Choose a Bedspace recovery file (.json).'), findsOneWidget);
  });
}
