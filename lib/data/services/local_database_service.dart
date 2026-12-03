import 'dart:convert';
import 'package:uuid/uuid.dart';
import 'dart:developer' as developer;
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';
import '../models/building_model.dart';
import '../models/room_model.dart';
import '../models/tenant_model.dart';
import '../models/payment_model.dart';
import '../models/bed_model.dart';
import '../models/expense_model.dart';
import '../models/booking_model.dart';
import 'saas_service.dart';

class LocalDatabaseService {
  static final Map<String?, LocalDatabaseService> _instances = {};
  Database? _database;
  final String? _scope;
  static String? _activeScope;

  static Future<void> selectWorkspace(String sheetId) async {
    final scope = '${SaasService.userId ?? 'legacy'}_$sheetId';
    _activeScope = scope.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
  }

  factory LocalDatabaseService() => _instances.putIfAbsent(
      _activeScope, () => LocalDatabaseService._internal(_activeScope));

  LocalDatabaseService._internal(this._scope);

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDatabase();
    return _database!;
  }

  Future<Database> _initDatabase() async {
    final name = _scope == null ? 'bed_space.db' : 'bed_space_$_scope.db';
    final path = kIsWeb ? name : join(await getDatabasesPath(), name);
    return await openDatabase(
      path,
      version: 16,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );
  }

  /// Changes Sheets kept rejecting, set aside so later changes can sync.
  /// The payload is kept so the change can be inspected or retried.
  /// Small key/value facts about syncing, e.g. when Sheets was last downloaded.
  static Future<void> _createSyncMeta(DatabaseExecutor db) => db.execute(
      'CREATE TABLE IF NOT EXISTS sync_meta(key TEXT PRIMARY KEY, value TEXT)');

  static Future<void> _createFailedMutations(DatabaseExecutor db) =>
      db.execute('''
        CREATE TABLE IF NOT EXISTS failed_mutations(
          id TEXT PRIMARY KEY,
          type TEXT,
          payload TEXT,
          timestamp TEXT,
          retry_count INTEGER,
          error TEXT,
          failed_at TEXT
        )
      ''');

  /// Adds a column when the table exists and does not have it yet.
  static Future<void> _addColumn(
      Database db, String table, String column, String type) async {
    final columns = await db.rawQuery('PRAGMA table_info($table)');
    if (columns.isEmpty || columns.any((c) => c['name'] == column)) return;
    await db.execute('ALTER TABLE $table ADD COLUMN $column $type');
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion >= 2 && oldVersion < 16) {
      await _addColumn(db, 'tenants', 'customer_id', 'TEXT');
      await _addColumn(
          db, 'tenants', 'room_history', "TEXT NOT NULL DEFAULT '[]'");
      await _addColumn(db, 'bookings', 'customer_id', 'TEXT');
    }
    if (oldVersion >= 2 && oldVersion < 15) {
      await _addColumn(
          db, 'tenants', 'monthly_extras', "TEXT NOT NULL DEFAULT '[]'");
      await _addColumn(db, 'payments', 'label', "TEXT NOT NULL DEFAULT ''");
    }
    if (oldVersion >= 2 && oldVersion < 14) {
      await _addColumn(
          db, 'tenants', 'monthly_discount', 'REAL NOT NULL DEFAULT 0');
      await _addColumn(db, 'payments', 'discount', 'REAL NOT NULL DEFAULT 0');
    }
    if (oldVersion >= 2 && oldVersion < 12) await _createFailedMutations(db);
    if (oldVersion >= 2 && oldVersion < 13) await _createSyncMeta(db);
    if (oldVersion >= 2 && oldVersion < 11) {
      await db.execute(
          "ALTER TABLE rooms ADD COLUMN room_type TEXT NOT NULL DEFAULT 'bedspace'");
    }
    if (oldVersion >= 2 && oldVersion < 10) {
      await db.execute(
          "ALTER TABLE rooms ADD COLUMN media_json TEXT NOT NULL DEFAULT '[]'");
    }
    if (oldVersion >= 2 && oldVersion < 9) await _createBookings(db);
    if (oldVersion >= 2 && oldVersion < 8) {
      await db.execute(
          "ALTER TABLE rooms ADD COLUMN available TEXT NOT NULL DEFAULT 'TRUE'");
    }
    if (oldVersion >= 2 && oldVersion < 7) {
      await db.execute('ALTER TABLE rooms ADD COLUMN parent_room_id TEXT');
    }
    if (oldVersion < 2) {
      await db.execute('DROP TABLE IF EXISTS buildings');
      await db.execute('DROP TABLE IF EXISTS rooms');
      await db.execute('DROP TABLE IF EXISTS tenants');
      await db.execute('DROP TABLE IF EXISTS payments');
      await db.execute('DROP TABLE IF EXISTS beds');
      await _onCreate(db, newVersion);
      return;
    } else if (oldVersion < 3) {
      await db.execute('''
        CREATE TABLE mutation_queue(
          id TEXT PRIMARY KEY,
          type TEXT,
          payload TEXT,
          timestamp TEXT,
          retry_count INTEGER
        )
      ''');
    }

    if (oldVersion < 4) {
      // Add expenses table
      await db.execute('''
        CREATE TABLE expenses(
          id TEXT PRIMARY KEY,
          room_id TEXT,
          expense_type TEXT,
          amount REAL,
          date TEXT,
          description TEXT
        )
      ''');

      // Add monthly_rent to rooms
      try {
        await db.execute(
            'ALTER TABLE rooms ADD COLUMN monthly_rent REAL DEFAULT 0.0');
      } catch (e) {
        developer.log('Error adding monthly_rent column: $e');
      }
    }

    if (oldVersion < 5) {
      // Add checkout_date to tenants
      try {
        await db.execute('ALTER TABLE tenants ADD COLUMN checkout_date TEXT');
      } catch (e) {
        developer.log('Error adding checkout_date column to tenants: $e');
      }
    }

    if (oldVersion < 6) {
      // Add tenant_id to expenses
      try {
        await db.execute('ALTER TABLE expenses ADD COLUMN tenant_id TEXT');
      } catch (e) {
        developer.log('Error adding tenant_id column to expenses: $e');
      }
    }
  }

  Future<void> _onCreate(Database db, int version) async {
    await _createBookings(db);
    await db.execute('''
      CREATE TABLE buildings(
        building_id TEXT PRIMARY KEY,
        building_name TEXT,
        address TEXT,
        total_rooms INTEGER
      )
    ''');

    await db.execute('''
      CREATE TABLE rooms(
        room_id TEXT PRIMARY KEY,
        building_id TEXT,
        room_number TEXT,
        total_capacity INTEGER,
        lower_beds_count INTEGER,
        upper_beds_count INTEGER,
        lower_bed_rent REAL,
        upper_bed_rent REAL,
        utility_cost_monthly REAL,
        monthly_rent REAL,
        parent_room_id TEXT,
        available TEXT NOT NULL DEFAULT 'TRUE',
        media_json TEXT NOT NULL DEFAULT '[]',
        room_type TEXT NOT NULL DEFAULT 'bedspace'
      )
    ''');

    await db.execute('''
      CREATE TABLE tenants(
        tenant_id TEXT PRIMARY KEY,
        tenant_name TEXT,
        phone TEXT,
        building_id TEXT,
        room_id TEXT,
        bed_id TEXT,
        rent_amount REAL,
        advance_amount REAL,
        joining_date TEXT,
        rent_due_day INTEGER,
        active TEXT,
        checkout_date TEXT,
        monthly_discount REAL NOT NULL DEFAULT 0,
        monthly_extras TEXT NOT NULL DEFAULT '[]',
        customer_id TEXT,
        room_history TEXT NOT NULL DEFAULT '[]'
      )
    ''');

    await db.execute('''
      CREATE TABLE payments(
        payment_id TEXT PRIMARY KEY,
        tenant_id TEXT,
        amount REAL,
        payment_month TEXT,
        paid_date TEXT,
        discount REAL NOT NULL DEFAULT 0,
        label TEXT NOT NULL DEFAULT ''
      )
    ''');

    await db.execute('''
      CREATE TABLE beds(
        bed_id TEXT PRIMARY KEY,
        room_id TEXT,
        bed_type TEXT,
        status TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE mutation_queue(
        id TEXT PRIMARY KEY,
        type TEXT,
        payload TEXT,
        timestamp TEXT,
        retry_count INTEGER
      )
    ''');
    await _createFailedMutations(db);
    await _createSyncMeta(db);

    await db.execute('''
      CREATE TABLE expenses(
        id TEXT PRIMARY KEY,
        room_id TEXT,
        tenant_id TEXT,
        expense_type TEXT,
        amount REAL,
        date TEXT,
        description TEXT
      )
    ''');
  }

  // --- Buildings ---

  Future<List<BuildingModel>> getBuildings() async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query('buildings');
    return List.generate(maps.length, (i) => BuildingModel.fromJson(maps[i]));
  }

  // --- Rooms ---
  Future<void> saveRooms(List<RoomModel> rooms) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('rooms');
      for (var room in rooms) {
        await txn.insert(
          'rooms',
          room.toJson(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
  }

  Future<List<RoomModel>> getRooms() async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query('rooms');
    return List.generate(maps.length, (i) => RoomModel.fromJson(maps[i]));
  }

  // --- Tenants ---

  Future<List<TenantModel>> getTenants() async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query('tenants');
    return List.generate(maps.length, (i) => TenantModel.fromJson(maps[i]));
  }

  // --- Payments ---

  Future<List<PaymentModel>> getPayments() async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query('payments');
    return List.generate(maps.length, (i) => PaymentModel.fromJson(maps[i]));
  }

  // --- Beds ---
  Future<void> saveBeds(List<BedModel> beds) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('beds');
      for (var bed in beds) {
        await txn.insert(
          'beds',
          bed.toJson(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
  }

  Future<void> upsertBed(BedModel bed) async {
    final db = await database;
    await db.insert(
      'beds',
      bed.toJson(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<BedModel>> getBeds() async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query('beds');
    return List.generate(maps.length, (i) => BedModel.fromJson(maps[i]));
  }

  // --- Expenses ---

  Future<List<ExpenseModel>> getExpenses() async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query('expenses');
    return List.generate(maps.length, (i) => ExpenseModel.fromJson(maps[i]));
  }

  int revision = 0;

  Future<void> _createBookings(Database db) => db.execute('''
    CREATE TABLE bookings(
      booking_id TEXT PRIMARY KEY, tenant_name TEXT, phone TEXT,
      building_id TEXT, room_id TEXT, bed_id TEXT, move_in_date TEXT,
      rent_amount REAL, advance_amount REAL, rent_paid REAL,
      payment_date TEXT, rent_due_day INTEGER, status TEXT, refund_amount REAL,
      customer_id TEXT
    )
  ''');

  Future<List<BookingModel>> getBookings() async {
    final rows =
        await (await database).query('bookings', orderBy: 'move_in_date ASC');
    return rows.map(BookingModel.fromJson).toList();
  }

  Future<void> _queueBooking(
      Transaction txn, String type, Map<String, dynamic> payload) async {
    await txn.insert('mutation_queue', {
      'id': const Uuid().v4(),
      'type': type,
      'payload': jsonEncode(payload),
      'timestamp': DateTime.now().toIso8601String(),
      'retry_count': 0,
    });
  }

  Future<void> createBooking(BookingModel booking) async {
    booking.validate();
    if (booking.status != BookingStatus.reserved ||
        booking.refundAmount != 0 ||
        BookingModel.day(booking.paymentDate)
            .isAfter(BookingModel.day(DateTime.now()))) {
      throw StateError('Create a reserved booking with a valid payment date.');
    }
    if (BookingModel.day(booking.moveInDate)
        .isBefore(BookingModel.day(DateTime.now()))) {
      throw StateError('Choose today or a future move-in date.');
    }
    final db = await database;
    await db.transaction((txn) async {
      await _ensureBedBookable(txn, booking);
      final payload = booking.toJson();
      payload['customer_id'] =
          TenantModel.parseCustomerId(booking.customerId) ?? booking.bookingId;
      await txn.insert('bookings', payload);
      final payment = booking.rentPayment;
      if (payment != null) await txn.insert('payments', payment.toJson());
      await _queueBooking(txn, 'ADD_BOOKING', payload);
      revision++;
    });
  }

  /// Throws unless [booking]'s bed is in an open room, has no other
  /// reservation, and is empty by its move-in date.
  Future<void> _ensureBedBookable(Transaction txn, BookingModel booking) async {
    final rooms = (await txn.query('rooms')).map(RoomModel.fromJson).toList();
    final room =
        rooms.where((room) => room.roomId == booking.roomId).firstOrNull;
    final beds = await txn
        .query('beds', where: 'bed_id = ?', whereArgs: [booking.bedId]);
    final reservations = await txn.query('bookings',
        where: 'bed_id = ? AND status = ? AND booking_id != ?',
        whereArgs: [booking.bedId, 'reserved', booking.bookingId]);
    final occupants = (await txn.query('tenants',
            where: 'bed_id = ? AND active = ?',
            whereArgs: [booking.bedId, 'TRUE']))
        .map(TenantModel.fromJson)
        .toList();
    if (room == null ||
        !room.isAvailable(rooms) ||
        room.buildingId != booking.buildingId ||
        beds.isEmpty ||
        beds.first['room_id'] != booking.roomId ||
        reservations.isNotEmpty) {
      throw StateError('Choose an available bed without an existing booking.');
    }
    if (occupants.any((tenant) =>
            tenant.checkoutDate == null ||
            BookingModel.day(tenant.checkoutDate!)
                .isAfter(BookingModel.day(booking.moveInDate))) ||
        (occupants.isEmpty && beds.first['status'] == 'OCCUPIED')) {
      throw StateError(
          'Schedule the current tenant’s checkout before the move-in date.');
    }
  }

  /// Keeps the rent paid at booking on the (possibly new) move-in month.
  /// Returns the updated payment, or null when none was taken.
  Future<PaymentModel?> _moveBookingRent(
      Transaction txn, BookingModel booking) async {
    final payment = booking.rentPayment;
    if (payment == null) return null;
    final rows = await txn.query('payments',
        where: 'payment_id = ?', whereArgs: [payment.paymentId]);
    if (rows.isEmpty) return null;
    final updated = PaymentModel.fromJson(
        {...rows.first, 'payment_month': booking.rentMonth});
    await txn.update('payments', updated.toJson(),
        where: 'payment_id = ?', whereArgs: [payment.paymentId]);
    return updated;
  }

  /// Change a reserved booking's move-in date, bed, rent or due day.
  Future<void> changeBooking(String id,
      {required DateTime moveInDate,
      required String bedId,
      required double rentAmount,
      required int rentDueDay}) async {
    if (BookingModel.day(moveInDate)
        .isBefore(BookingModel.day(DateTime.now()))) {
      throw StateError('Choose today or a future move-in date.');
    }
    final db = await database;
    await db.transaction((txn) async {
      final booking = await _reservedBooking(txn, id);
      final beds =
          await txn.query('beds', where: 'bed_id = ?', whereArgs: [bedId]);
      if (beds.isEmpty) throw StateError('That bed no longer exists.');
      final roomId = beds.first['room_id'].toString();
      final rooms =
          await txn.query('rooms', where: 'room_id = ?', whereArgs: [roomId]);
      if (rooms.isEmpty) throw StateError('That room no longer exists.');
      final updated = booking.rescheduled(
          moveInDate: moveInDate,
          buildingId: RoomModel.fromJson(rooms.first).buildingId,
          roomId: roomId,
          bedId: bedId,
          rentAmount: rentAmount,
          rentDueDay: rentDueDay);
      updated.validate();
      await _ensureBedBookable(txn, updated);
      await txn.update('bookings', updated.toJson(),
          where: 'booking_id = ?', whereArgs: [id]);
      final payment = await _moveBookingRent(txn, updated);
      await _queueBooking(txn, 'UPDATE_BOOKING', {
        'booking': updated.toJson(),
        'payment': payment?.toJson(),
      });
      revision++;
    });
  }

  Future<BookingModel> _reservedBooking(Transaction txn, String id) async {
    final rows =
        await txn.query('bookings', where: 'booking_id = ?', whereArgs: [id]);
    if (rows.isEmpty || rows.first['status'] != 'reserved') {
      throw StateError('This booking has already been processed.');
    }
    return BookingModel.fromJson(rows.first);
  }

  /// Turn a reservation into a tenant. With [early], a booking for a later
  /// date checks in today instead, when its bed is already empty; the
  /// move-in date (and a due day that followed it) moves to today.
  Future<void> checkInBooking(String id, {bool early = false}) async {
    final db = await database;
    await db.transaction((txn) async {
      var booking = await _reservedBooking(txn, id);
      final today = BookingModel.day(DateTime.now());
      final movesEarly = BookingModel.day(booking.moveInDate).isAfter(today);
      if (movesEarly && !early) {
        throw StateError('Check-in is available on the booked move-in date.');
      }
      if (movesEarly) {
        booking = booking.rescheduled(
            moveInDate: today,
            rentDueDay: booking.rentDueDay == booking.moveInDate.day
                ? today.day
                : null);
      }
      final beds = await txn
          .query('beds', where: 'bed_id = ?', whereArgs: [booking.bedId]);
      final occupants = await txn.query('tenants',
          where: 'bed_id = ? AND active = ?',
          whereArgs: [booking.bedId, 'TRUE']);
      final rooms = (await txn.query('rooms')).map(RoomModel.fromJson).toList();
      final room =
          rooms.where((room) => room.roomId == booking.roomId).firstOrNull;
      if (room == null ||
          !room.isAvailable(rooms) ||
          beds.isEmpty ||
          beds.first['status'] != 'VACANT' ||
          occupants.isNotEmpty) {
        throw StateError(
            'Confirm the previous tenant’s checkout before checking in.');
      }
      final updated = booking.withStatus(BookingStatus.checkedIn);
      final tenant = booking.toTenant();
      final checkedIn = tenant.copyWith(roomHistory: [
        await _tenantLocation(txn, tenant, tenant.joiningDate),
      ]);
      await txn.insert('tenants', checkedIn.toJson());
      await txn.update('bookings', updated.toJson(),
          where: 'booking_id = ?', whereArgs: [id]);
      await txn.update('beds', {'status': 'OCCUPIED'},
          where: 'bed_id = ?', whereArgs: [booking.bedId]);
      final payment = movesEarly ? await _moveBookingRent(txn, booking) : null;
      await _queueBooking(txn, 'CHECK_IN_BOOKING', {
        'booking': updated.toJson(),
        'tenant': checkedIn.toJson(),
        if (payment != null) 'payment': payment.toJson(),
      });
      revision++;
    });
  }

  Future<void> cancelBooking(String id, double refund) async {
    final db = await database;
    await db.transaction((txn) async {
      final booking = await _reservedBooking(txn, id);
      final updated =
          booking.withStatus(BookingStatus.cancelled, refund: refund);
      updated.validate();
      await txn.update('bookings', updated.toJson(),
          where: 'booking_id = ?', whereArgs: [id]);
      final expense = refund > 0
          ? ExpenseModel(
              id: 'booking_refund_$id',
              roomId: booking.roomId,
              tenantId: id,
              expenseType: ExpenseType.refund,
              amount: refund,
              date: BookingModel.day(DateTime.now()),
              description: 'Booking refund to ${booking.tenantName}')
          : null;
      if (expense != null) await txn.insert('expenses', expense.toJson());
      await _queueBooking(txn, 'CANCEL_BOOKING', {
        'booking': updated.toJson(),
        'expense': expense?.toJson(),
      });
      revision++;
    });
  }

  /// Commit local changes and their retry record together.
  Future<void> updateRoomCapacity(RoomModel room) async {
    final db = await database;
    await db.transaction((txn) async {
      final rooms = (await txn.query('rooms')).map(RoomModel.fromJson).toList();
      room.validateHierarchy(rooms);
      if (!rooms.any((old) => old.roomId == room.roomId)) {
        throw StateError('Room no longer exists. Refresh and retry.');
      }
      final beds = (await txn
              .query('beds', where: 'room_id = ?', whereArgs: [room.roomId]))
          .map(BedModel.fromJson)
          .toList();
      final protected = <String?>{
        for (final row in await txn.query('tenants', where: "active = 'TRUE'"))
          row['bed_id'] as String?,
        for (final row
            in await txn.query('bookings', where: "status = 'reserved'"))
          row['bed_id'] as String?,
      };
      final remove = <BedModel>[];
      final add = <BedModel>[];
      for (final type in BedType.values) {
        final existing = beds.where((bed) => bed.bedType == type).toList();
        final target =
            type == BedType.lower ? room.lowerBedsCount : room.upperBedsCount;
        final disposable = existing
            .where((bed) =>
                bed.status == BedStatus.vacant &&
                !protected.contains(bed.bedId))
            .toList();
        final excess = existing.length - target;
        if (excess > disposable.length) {
          throw StateError(
              'Cannot reduce capacity: some spaces are occupied or reserved. Move or check out tenants and cancel reservations first.');
        }
        if (excess > 0) remove.addAll(disposable.take(excess));
        for (var i = existing.length; i < target; i++) {
          add.add(BedModel(
              bedId: const Uuid().v4(),
              roomId: room.roomId!,
              bedType: type,
              status: BedStatus.vacant));
        }
      }
      await txn.update('rooms', room.toJson(),
          where: 'room_id = ?', whereArgs: [room.roomId]);
      await _queueBooking(txn, 'UPDATE_ROOM', room.toJson());
      for (final bed in remove) {
        await txn.delete('beds', where: 'bed_id = ?', whereArgs: [bed.bedId]);
        await _queueBooking(txn, 'DELETE_BED', {'id': bed.bedId});
      }
      for (final bed in add) {
        await txn.insert('beds', bed.toJson());
        await _queueBooking(txn, 'ADD_BED', bed.toJson());
      }
      revision++;
    });
  }

  Future<TenantLocation> _tenantLocation(
      Transaction txn, TenantModel tenant, DateTime startedOn,
      {bool datesEstimated = false}) async {
    final rooms = (await txn.query('rooms')).map(RoomModel.fromJson).toList();
    final room =
        rooms.where((room) => room.roomId == tenant.roomId).firstOrNull;
    final beds = (await txn.query('beds',
            where: 'room_id = ?', whereArgs: [tenant.roomId], orderBy: 'rowid'))
        .map(BedModel.fromJson)
        .toList();
    final bed = beds.where((bed) => bed.bedId == tenant.bedId).firstOrNull;
    final building = (await txn.query('buildings',
            columns: ['building_name'],
            where: 'building_id = ?',
            whereArgs: [tenant.buildingId],
            limit: 1))
        .firstOrNull;
    String? bedName;
    if (room?.isWholeUnit == true) {
      bedName = room!.roomType.label;
    } else if (bed != null) {
      final sameType = beds.where((value) => value.bedType == bed.bedType);
      final number = sameType.takeWhile((value) => value != bed).length + 1;
      final type = bed.bedType == BedType.lower ? 'Lower' : 'Upper';
      bedName = '$type bed $number';
    }
    return TenantLocation(
      buildingId: tenant.buildingId,
      roomId: tenant.roomId,
      bedId: tenant.bedId,
      buildingName: building?['building_name'] as String?,
      roomName: room?.displayName(rooms),
      bedName: bedName,
      startedOn: BookingModel.day(startedOn),
      datesEstimated: datesEstimated,
    );
  }

  Future<void> _recordTenantLocation(
    Transaction txn,
    Map<String, dynamic> payload,
    Map<String, Object?>? previous,
    String type,
    DateTime changedOn,
  ) async {
    final tenant = TenantModel.fromJson(payload);
    if (previous == null) {
      if (tenant.roomHistory.isEmpty) {
        payload['room_history'] = TenantLocation.encode([
          await _tenantLocation(txn, tenant, tenant.joiningDate,
              datesEstimated: type != 'ADD_TENANT' || !tenant.active),
        ]);
      }
      return;
    }

    final old = TenantModel.fromJson(previous);
    if ('${payload['customer_id'] ?? ''}'.trim().isEmpty) {
      payload['customer_id'] = previous['customer_id'] ?? '';
    }
    final history = [...old.roomHistory];
    final moved = tenant.active &&
        (tenant.buildingId != old.buildingId ||
            tenant.roomId != old.roomId ||
            tenant.bedId != old.bedId);
    final checkedOut = old.active && !tenant.active;
    if (moved || checkedOut) {
      if (history.lastOrNull?.matches(old) != true) {
        history.add(await _tenantLocation(
            txn, old, history.lastOrNull?.startedOn ?? old.joiningDate,
            datesEstimated: true));
      }
      if (moved) {
        final lastAssignment = history.last.startedOn;
        history.add(await _tenantLocation(txn, tenant,
            changedOn.isBefore(lastAssignment) ? lastAssignment : changedOn));
      }
    }
    if (tenant.isCheckedOut) {
      // Checkout uses the assignment that was committed most recently.
      payload['building_id'] = old.buildingId;
      payload['room_id'] = old.roomId;
      payload['bed_id'] = old.bedId;
    }
    payload['room_history'] = TenantLocation.encode(history);
  }

  Future<void> commitMutation(Map<String, dynamic> mutation) async {
    final db = await database;
    final payload =
        jsonDecode(mutation['payload'] as String) as Map<String, dynamic>;
    final type = mutation['type'] as String;
    const tables = {
      'BUILDING': ('buildings', 'building_id'),
      'ROOM': ('rooms', 'room_id'),
      'TENANT': ('tenants', 'tenant_id'),
      'PAYMENT': ('payments', 'payment_id'),
      'BED': ('beds', 'bed_id'),
      'EXPENSE': ('expenses', 'id'),
    };
    await db.transaction((txn) async {
      if (type == 'ADD_BED') {
        final existing = await txn.query('beds',
            where: 'bed_id = ?', whereArgs: [payload['bed_id']], limit: 1);
        if (existing.isNotEmpty) return;
      }
      final previous = type.endsWith('_TENANT')
          ? await txn.query('tenants',
              where: 'tenant_id = ?',
              whereArgs: [payload['tenant_id'] ?? payload['id']])
          : <Map<String, Object?>>[];
      final writesTenant = type == 'ADD_TENANT' || type == 'UPDATE_TENANT';
      if (type.endsWith('_TENANT') && payload['active'] == 'TRUE') {
        final reservations = (await txn.query('bookings',
                where: 'bed_id = ? AND status = ? AND booking_id != ?',
                whereArgs: [
              payload['bed_id'],
              'reserved',
              payload['tenant_id']
            ]))
            .map(BookingModel.fromJson);
        final checkout = DateTime.tryParse('${payload['checkout_date']}');
        if (reservations.any((booking) =>
            checkout == null ||
            BookingModel.day(checkout)
                .isAfter(BookingModel.day(booking.moveInDate)))) {
          throw StateError(
              'This bed has a booking. Checkout must be on or before its move-in date.');
        }
        final conflicts = await txn.query('tenants',
            where: 'bed_id = ? AND active = ? AND tenant_id != ?',
            whereArgs: [payload['bed_id'], 'TRUE', payload['tenant_id']]);
        final beds = await txn
            .query('beds', where: 'bed_id = ?', whereArgs: [payload['bed_id']]);
        if (conflicts.isNotEmpty ||
            beds.isEmpty ||
            beds.first['room_id'] != payload['room_id']) {
          throw StateError('Choose a vacant bed in the selected room.');
        }
      }
      if (type == 'UPDATE_BED_STATUS') {
        await txn.update(
            'beds',
            {
              'status': payload['status'] == 'BedStatus.occupied'
                  ? 'OCCUPIED'
                  : 'VACANT',
            },
            where: 'bed_id = ?',
            whereArgs: [payload['bedId']]);
      } else {
        final entity = type.substring(type.indexOf('_') + 1);
        final (table, key) = tables[entity]!;
        if (type.startsWith('DELETE_')) {
          if (['BED', 'ROOM', 'BUILDING'].contains(entity)) {
            final bookingKey = {
              'BED': 'bed_id',
              'ROOM': 'room_id',
              'BUILDING': 'building_id'
            }[entity]!;
            final reservations = await txn.query('bookings',
                where: '$bookingKey = ? AND status = ?',
                whereArgs: [payload['id'], 'reserved']);
            if (reservations.isNotEmpty) {
              throw StateError(
                  'Cancel the bookings before deleting this space.');
            }
          }
          await txn
              .delete(table, where: '$key = ?', whereArgs: [payload['id']]);
        } else {
          if (writesTenant) {
            final changedOn =
                DateTime.tryParse('${mutation['timestamp']}') ?? DateTime.now();
            await _recordTenantLocation(
                txn, payload, previous.firstOrNull, type, changedOn);
          }
          await txn.insert(table, payload,
              conflictAlgorithm: ConflictAlgorithm.replace);
        }
      }
      await txn.insert('mutation_queue', {
        ...mutation,
        if (writesTenant) 'payload': jsonEncode(payload),
      });
      if (type.endsWith('_TENANT')) {
        final affected = <String>{
          if (previous.isNotEmpty) previous.first['bed_id'] as String,
          if (payload['bed_id'] != null) payload['bed_id'] as String,
        };
        for (final bedId in affected) {
          final occupants = await txn.query('tenants',
              where: 'bed_id = ? AND active = ?', whereArgs: [bedId, 'TRUE']);
          await _saveBedStatus(txn, bedId,
              occupants.isEmpty ? BedStatus.vacant : BedStatus.occupied);
        }
      }
      revision++;
    });
  }

  /// Removes everything recorded against a stay before the stay itself is
  /// deleted: its payments (including rent taken at booking), the expenses
  /// linked to it such as refunds, and the booking it was checked in from.
  /// Each removal is queued so Google Sheets is cleared too.
  Future<void> clearTenantAccounts(String tenantId) async {
    final db = await database;
    await db.transaction((txn) async {
      Future<void> clear(String table, String key, String type,
          {required String where, required List<Object?> args}) async {
        final rows = await txn.query(table, columns: [key], where: where,
            whereArgs: args);
        for (final row in rows) {
          final id = row[key] as String?;
          if (id == null || id.isEmpty) continue;
          await txn.delete(table, where: '$key = ?', whereArgs: [id]);
          await _queueBooking(txn, type, {'id': id});
        }
      }

      await clear('payments', 'payment_id', 'DELETE_PAYMENT',
          where: 'tenant_id = ? OR payment_id = ?',
          args: [tenantId, 'booking_rent_$tenantId']);
      await clear('expenses', 'id', 'DELETE_EXPENSE',
          where: 'tenant_id = ?', args: [tenantId]);
      await clear('bookings', 'booking_id', 'DELETE_BOOKING',
          where: 'booking_id = ?', args: [tenantId]);
      revision++;
    });
  }

  Future<void> _saveBedStatus(
      Transaction txn, String bedId, BedStatus status) async {
    final changed = await txn.update('beds',
        {'status': status == BedStatus.occupied ? 'OCCUPIED' : 'VACANT'},
        where: 'bed_id = ?', whereArgs: [bedId]);
    if (changed == 0) return;
    await txn.insert('mutation_queue', {
      'id': const Uuid().v4(),
      'type': 'UPDATE_BED_STATUS',
      'payload': jsonEncode({'bedId': bedId, 'status': status.toString()}),
      'timestamp': DateTime.now().toIso8601String(),
      'retry_count': 0,
    });
  }

  bool? _downloaded;

  /// Whether this device has saved a full copy of the workspace from Sheets.
  Future<bool> hasDownloadedWorkspace() async =>
      _downloaded ??= (await lastDownloadAt()) != null;

  /// When the workspace was last downloaded from Sheets onto this device.
  Future<DateTime?> lastDownloadAt() async {
    final rows = await (await database).query('sync_meta',
        where: 'key = ?', whereArgs: ['last_download_at'], limit: 1);
    return rows.isEmpty
        ? null
        : DateTime.tryParse(rows.first['value'] as String? ?? '');
  }

  /// Reject a stale remote snapshot when local writes intervened.
  Future<bool> saveSnapshot(List<dynamic> results,
      {required int expectedRevision}) async {
    final db = await database;
    return db.transaction((txn) async {
      final pending = await txn.query('mutation_queue', limit: 1);
      if (revision != expectedRevision || pending.isNotEmpty) return false;
      final tables = [
        'buildings',
        'rooms',
        'tenants',
        'payments',
        'beds',
        'expenses',
        if (results.length > 6) 'bookings',
      ];
      for (var i = 0; i < tables.length; i++) {
        await txn.delete(tables[i]);
        for (final model in results[i] as List) {
          await txn.insert(tables[i], model.toJson() as Map<String, dynamic>,
              conflictAlgorithm: ConflictAlgorithm.replace);
        }
      }
      final occupied = (results[2] as List<TenantModel>)
          .where((tenant) => tenant.active)
          .map((tenant) => tenant.bedId)
          .toSet();
      for (final bed in results[4] as List<BedModel>) {
        if (bed.bedId != null &&
            occupied.contains(bed.bedId) &&
            bed.status != BedStatus.occupied) {
          await _saveBedStatus(txn, bed.bedId!, BedStatus.occupied);
        }
      }
      await txn.insert(
          'sync_meta',
          {
            'key': 'last_download_at',
            'value': DateTime.now().toIso8601String()
          },
          conflictAlgorithm: ConflictAlgorithm.replace);
      _downloaded = true;
      return true;
    });
  }

  // --- Mutation Queue ---
  Future<List<Map<String, dynamic>>> getMutationQueue() async {
    final db = await database;
    return await db.query('mutation_queue', orderBy: 'rowid ASC');
  }

  Future<void> addToQueue(Map<String, dynamic> mutation) async {
    final db = await database;
    await db.insert(
      'mutation_queue',
      mutation,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> removeFromQueue(String id) async {
    final db = await database;
    await db.delete('mutation_queue', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> updateMutationRetryCount(String id, int count) async {
    final db = await database;
    await db.update(
      'mutation_queue',
      {'retry_count': count},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// Move a change Sheets keeps rejecting out of the queue in one step.
  Future<void> parkMutation(Map<String, dynamic> item, String error) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.insert(
        'failed_mutations',
        {
          'id': item['id'],
          'type': item['type'],
          'payload': item['payload'],
          'timestamp': item['timestamp'],
          'retry_count': item['retry_count'],
          'error': error,
          'failed_at': DateTime.now().toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await txn
          .delete('mutation_queue', where: 'id = ?', whereArgs: [item['id']]);
    });
  }

  Future<List<Map<String, dynamic>>> getFailedMutations() async {
    final db = await database;
    return db.query('failed_mutations', orderBy: 'failed_at ASC');
  }
}
