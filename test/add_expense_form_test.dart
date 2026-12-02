import 'package:bed_space/data/models/building_model.dart';
import 'package:bed_space/data/models/expense_model.dart';
import 'package:bed_space/data/models/room_model.dart';
import 'package:bed_space/data/repositories/management_repository.dart';
import 'package:bed_space/presentation/blocs/management/management_bloc.dart';
import 'package:bed_space/presentation/widgets/add_expense_form.dart';
import 'package:bed_space/presentation/widgets/form_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

class _Repository extends Fake implements ManagementRepository {}

class RecordingBloc extends ManagementBloc {
  final events = <ManagementEvent>[];
  RecordingBloc(ManagementLoaded data) : super(repository: _Repository()) {
    emit(data);
  }
  @override
  void add(ManagementEvent event) => events.add(event);
}

RoomModel _space(String id, String number,
        {RoomType type = RoomType.bedspace,
        String? parent,
        double monthlyRent = 0}) =>
    RoomModel(
        roomId: id,
        roomType: type,
        buildingId: 'b1',
        roomNumber: number,
        parentRoomId: parent,
        totalCapacity: type == RoomType.flat ? 0 : 1,
        lowerBedsCount: type == RoomType.flat ? 0 : 1,
        upperBedsCount: 0,
        lowerBedRent: type == RoomType.flat ? 0 : 500,
        upperBedRent: 0,
        utilityCostMonthly: 0,
        monthlyRent: monthlyRent);

final _data = ManagementLoaded(
  buildings: [
    BuildingModel(
        buildingId: 'b1', buildingName: 'Marina', address: '', totalRooms: 3)
  ],
  rooms: [
    _space('r10', '10'),
    _space('f1', '101', type: RoomType.flat, monthlyRent: 4500),
    _space('p1', 'A', type: RoomType.partition, parent: 'f1'),
    _space('r2', '2'),
  ],
);

Future<RecordingBloc> pumpForm(WidgetTester tester, {String? roomId}) async {
  tester.view.physicalSize = const Size(400, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final bloc = RecordingBloc(_data);
  addTearDown(bloc.close);
  await tester.pumpWidget(BlocProvider<ManagementBloc>.value(
      value: bloc,
      child: MaterialApp(
          home: Builder(
              builder: (context) => Scaffold(
                  body: TextButton(
                      onPressed: () =>
                          showAddExpenseForm(context, roomId: roomId),
                      child: const Text('Open')))))));
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
  return bloc;
}

void main() {
  testWidgets('lists flats with their spaces, in order', (tester) async {
    await pumpForm(tester);
    await tester.tap(find.byType(DropdownButtonFormField<String>).last);
    await tester.pumpAndSettle();
    final labels = tester
        .widgetList<Text>(find.descendant(
            of: find.byType(DropdownMenuItem<String>),
            matching: find.byType(Text)))
        .map((text) => text.data)
        .toList();
    expect(labels,
        containsAllInOrder(['Room 2', 'Room 10', 'Flat 101', 'Partition A']));
  });

  testWidgets('records an expense against a flat', (tester) async {
    final bloc = await pumpForm(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Add expense'));
    await tester.pump();
    expect(find.text('Enter the amount.'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, 'Amount'), '320.50');
    await tester.tap(find.widgetWithText(FilledButton, 'Add expense'));
    await tester.pump();
    expect(find.text('Choose the flat, room or space this was for.'),
        findsOneWidget);

    await tester.tap(find.byType(DropdownButtonFormField<String>).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Flat 101').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('category-sewa')));
    await tester.pump();
    await tester.enterText(find.widgetWithText(TextField, 'Note'), 'Nov bill');
    await tester.pump();
    expect(
        find.textContaining(
            'AED 320.50 · Electricity & water (SEWA) · Flat 101'),
        findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Add expense'));
    await tester.pumpAndSettle();
    final expense = bloc.events.whereType<AddExpense>().single.expense;
    expect(expense.roomId, 'f1');
    expect(expense.expenseType, ExpenseType.sewa);
    expect(expense.amount, 320.5);
    expect(expense.description, 'Nov bill');
    expect(find.textContaining('Expense added'), findsOneWidget);
  });

  testWidgets('save and add another keeps the space for the next bill',
      (tester) async {
    final bloc = await pumpForm(tester, roomId: 'p1');
    await tester.enterText(find.widgetWithText(TextField, 'Amount'), '75');
    await tester.tap(find.text('Save and add another'));
    await tester.pump();
    expect(find.textContaining('Added AED 75'), findsOneWidget);
    expect(
        tester
            .widget<TextField>(find.widgetWithText(TextField, 'Amount'))
            .controller!
            .text,
        isEmpty);
    await tester.enterText(find.widgetWithText(TextField, 'Amount'), '40');
    await tester.tap(find.widgetWithText(FilledButton, 'Add and finish'));
    await tester.pumpAndSettle();
    final saved = bloc.events.whereType<AddExpense>().toList();
    expect(saved.map((e) => e.expense.amount), [75, 40]);
    expect(saved.map((e) => e.expense.roomId).toSet(), {'p1'});
    expect(find.text('2 expenses added.'), findsOneWidget);
  });

  testWidgets('date shortcuts set today or yesterday', (tester) async {
    final bloc = await pumpForm(tester, roomId: 'p1');
    await tester.enterText(find.widgetWithText(TextField, 'Amount'), '10');
    await tester.ensureVisible(find.text('Yesterday'));
    await tester.tap(find.text('Yesterday'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Add expense'));
    await tester.pumpAndSettle();
    final today = DateUtils.dateOnly(DateTime.now());
    expect(bloc.events.whereType<AddExpense>().single.expense.date,
        today.subtract(const Duration(days: 1)));
  });

  testWidgets('opened from a room, the space is already chosen',
      (tester) async {
    final bloc = await pumpForm(tester, roomId: 'p1');
    expect(find.text('Flat 101 / Partition A'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Amount'), '75');
    await tester.tap(find.widgetWithText(FilledButton, 'Add expense'));
    await tester.pumpAndSettle();
    expect(bloc.events.whereType<AddExpense>().single.expense.roomId, 'p1');
  });

  testWidgets('refunds are not offered as a manual category', (tester) async {
    await pumpForm(tester);
    expect(find.byKey(const ValueKey('category-refund')), findsNothing);
    expect(find.byKey(const ValueKey('category-rent')), findsOneWidget);
  });

  Finder amountField() => find.descendant(
      of: find.byType(MoneyField), matching: find.byType(TextField));
  String amountText(WidgetTester tester) =>
      tester.widget<TextField>(amountField()).controller!.text;

  testWidgets('rent fills the amount from the flat\'s monthly rent',
      (tester) async {
    final bloc = await pumpForm(tester, roomId: 'f1');
    await tester.tap(find.byKey(const ValueKey('category-rent')));
    await tester.pump();
    expect(amountText(tester), '4500');
    expect(find.textContaining('monthly rent'), findsOneWidget);

    // Another category takes the filled amount away again.
    await tester.tap(find.byKey(const ValueKey('category-internet')));
    await tester.pump();
    expect(amountText(tester), '');

    await tester.tap(find.byKey(const ValueKey('category-rent')));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Add expense'));
    await tester.pumpAndSettle();
    final expense = bloc.events.whereType<AddExpense>().single.expense;
    expect(expense.expenseType, ExpenseType.rent);
    expect(expense.amount, 4500);
  });

  testWidgets('rent keeps an amount typed by hand', (tester) async {
    await pumpForm(tester, roomId: 'f1');
    await tester.enterText(amountField(), '4200');
    await tester.tap(find.byKey(const ValueKey('category-rent')));
    await tester.pump();
    expect(amountText(tester), '4200');
  });

  testWidgets('rent leaves the amount empty when no rent is set',
      (tester) async {
    await pumpForm(tester, roomId: 'r2');
    await tester.tap(find.byKey(const ValueKey('category-rent')));
    await tester.pump();
    expect(amountText(tester), '');
  });
}
