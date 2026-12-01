import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';
import '../models/rabbit.dart';
import '../models/litter.dart';
import '../models/breed.dart';
import '../models/rabbit_document.dart';
import '../models/transaction.dart' as finance_model;
import '../models/pedigree.dart';
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'settings_service.dart';
import 'app_event_service.dart';

class DatabaseService {
  static const int _databaseVersion = 22;
  static final DatabaseService _instance = DatabaseService._internal();
  static Database? _database;

  factory DatabaseService() => _instance;
  DatabaseService._internal();

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDB('rabbitry.db');
    return _database!;
  }

  Future<Database> _initDB(String filePath) async {
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, filePath);

    return await openDatabase(
      path,
      version: _databaseVersion,
      onCreate: _createDB,
      onUpgrade: _upgradeDB,
      onOpen: (db) async {
        // Hot-Patch missing columns safely without requiring a version bump.
        try {
          final List<Map<String, dynamic>> columns = await db.rawQuery('PRAGMA table_info(rabbits)');
          final hasColumn = (String name) => columns.any((c) => c['name'] == name);
          
          if (!hasColumn('fallOffs')) {
            await db.execute('ALTER TABLE rabbits ADD COLUMN fallOffs INTEGER');
          }
          if (!hasColumn('breedingNotes')) {
            await db.execute('ALTER TABLE rabbits ADD COLUMN breedingNotes TEXT');
          }
          if (!hasColumn('acquiredDate')) {
            await db.execute('ALTER TABLE rabbits ADD COLUMN acquiredDate TEXT');
            print('🔨 Fixed: Added missing acquiredDate column via onOpen hotpatch');
          }
          if (!hasColumn('seller')) {
            await db.execute('ALTER TABLE rabbits ADD COLUMN seller TEXT');
          }
          if (!hasColumn('purchaseRabbitry')) {
            await db.execute('ALTER TABLE rabbits ADD COLUMN purchaseRabbitry TEXT');
          }
          if (!hasColumn('purchaseCost')) {
            await db.execute('ALTER TABLE rabbits ADD COLUMN purchaseCost REAL');
          }
          if (!hasColumn('purchaseDate')) {
            await db.execute('ALTER TABLE rabbits ADD COLUMN purchaseDate TEXT');
          }
        } catch (e) {
          print('❌ Error in onOpen hotpatch: $e');
        }

        final litterColumns = {
          'missedLitter': 'INTEGER DEFAULT 0',
          'colorsProduced': 'TEXT',
          'patternsProduced': 'TEXT',
          'bucksProduced': 'INTEGER',
          'doesProduced': 'INTEGER',
          'peanutsProduced': 'INTEGER',
        };
        for (final entry in litterColumns.entries) {
          try {
            final List<Map<String, dynamic>> lCols = await db.rawQuery('PRAGMA table_info(litters)');
            if (!lCols.any((c) => c['name'] == entry.key)) {
              await db.execute('ALTER TABLE litters ADD COLUMN ${entry.key} ${entry.value}');
            }
          } catch (_) {}
        }
        // Hot-patch folder column in documents
        try {
          final List<Map<String, dynamic>> dCols = await db.rawQuery('PRAGMA table_info(documents)');
          if (!dCols.any((c) => c['name'] == 'folder')) {
             await db.execute("ALTER TABLE documents ADD COLUMN folder TEXT DEFAULT 'Other'");
          }
        } catch (_) {}

        // Hot-patch fix any PED- / ped_ rabbits that were saved with normal types or active statuses
        try {
          await db.rawUpdate(
            "UPDATE rabbits SET type = 'RabbitType.pedigree', status = 'RabbitStatus.archived' WHERE id LIKE 'PED-%' OR id LIKE 'ped_%'",
          );
        } catch (_) {}

        // Ensure waitlist table exists
        try {
          await db.execute('''
            CREATE TABLE IF NOT EXISTS waitlist(
              id TEXT PRIMARY KEY,
              name TEXT NOT NULL,
              phone TEXT,
              email TEXT,
              userName TEXT,
              breed TEXT,
              gender TEXT,
              colorPreferred TEXT,
              specialNotes TEXT,
              createdAt TEXT NOT NULL,
              deposit TEXT
            )
          ''');
        } catch (_) {}
        try {
          await db.execute('ALTER TABLE waitlist ADD COLUMN deposit TEXT');
        } catch (_) {}
      },
    );
  }

  Future _createDB(Database db, int version) async {
    // Rabbits table
    await db.execute('''
      CREATE TABLE rabbits(
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        type TEXT NOT NULL,
        status TEXT NOT NULL,
        breed TEXT NOT NULL,
        location TEXT,
        cage TEXT,
        details TEXT,
        dateOfBirth TEXT,
        color TEXT,
        weight REAL,
        registrationNumber TEXT,
        sireId TEXT,
        damId TEXT,
        genetics TEXT,
        origin TEXT,
        photos TEXT,
        notes TEXT,
        createdAt TEXT NOT NULL,
        updatedAt TEXT NOT NULL,
        lastBreedDate TEXT,
        lastBreedBuckId TEXT,
        palpationDate TEXT,
        palpationResult INTEGER,
        dueDate TEXT,
        kindleDate TEXT,
        currentLitterSize INTEGER,
        weanDate TEXT,
        maturityDate TEXT,
        quarantineStartDate TEXT,
        quarantineEndDate TEXT,
        quarantineReason TEXT,
        archiveReason TEXT,
        archiveDate TEXT,
        archiveNotes TEXT,
        salePrice REAL,
        buyerInfo TEXT,
        butcherYield REAL,
        butcherCost REAL,
        deathCause TEXT,
        cullReason TEXT,
        customPalpationDay INTEGER,
        customNestBoxDay INTEGER,
        customGestationDay INTEGER,
        customWeanWeek INTEGER,
        earNumber TEXT,
        otherBreed TEXT,
        otherColor TEXT,
        broken INTEGER,
        viennaMarked INTEGER,
        viennaCarrier INTEGER,
        breederPrefix TEXT,
        grandChampionNumber TEXT,
        grandChampionLegs INTEGER,
        activeInRabbitry INTEGER DEFAULT 1,
        fallOffs INTEGER,
        breedingNotes TEXT,
        acquiredDate TEXT,
        seller TEXT,
        purchaseRabbitry TEXT,
        purchaseCost REAL,
        purchaseDate TEXT
      )
    ''');

    // Litters table
    await db.execute('''
      CREATE TABLE IF NOT EXISTS litters (
        id TEXT PRIMARY KEY,
        doeId TEXT NOT NULL,
        doeName TEXT NOT NULL,
        buckId TEXT,
        buckName TEXT,
        breedDate TEXT NOT NULL,
        dueDate TEXT,
        kindleDate TEXT,
        totalBorn INTEGER DEFAULT 0,
        aliveBorn INTEGER DEFAULT 0,
        deadBorn INTEGER DEFAULT 0,
        currentAlive INTEGER DEFAULT 0,
        weanDate TEXT,
        notes TEXT,
        createdAt TEXT NOT NULL,
        updatedAt TEXT,
        dob TEXT,
        location TEXT,
        cage TEXT,
        breed TEXT,
        status TEXT,
        sire TEXT,
        dam TEXT,
        missedLitter INTEGER DEFAULT 0,
        colorsProduced TEXT,
        patternsProduced TEXT,
        bucksProduced INTEGER,
        doesProduced INTEGER,
        peanutsProduced INTEGER,
        kits TEXT
      )
    ''');

    // Tasks table
    await db.execute('''
      CREATE TABLE tasks(
        id TEXT PRIMARY KEY,
        rabbitId TEXT,
        litterId TEXT,
        title TEXT NOT NULL,
        description TEXT,
        taskType TEXT NOT NULL,
        dueDate TEXT NOT NULL,
        completed INTEGER DEFAULT 0,
        completedAt TEXT,
        createdAt TEXT NOT NULL,
        ignored INTEGER DEFAULT 0,
        cost REAL
      )
    ''');

    // Schedules table (for recurring tasks)
    await db.execute('''
      CREATE TABLE schedules(
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        category TEXT,
        frequencyValue INTEGER NOT NULL,
        frequencyUnit TEXT NOT NULL,
        location TEXT,
        lastGenerated TEXT,
        active INTEGER DEFAULT 1,
        createdAt TEXT NOT NULL
      )
    ''');

    // Health records table
    await db.execute('''
      CREATE TABLE health_records(
        id TEXT PRIMARY KEY,
        rabbitId TEXT NOT NULL,
        type TEXT NOT NULL,
        date TEXT NOT NULL,
        treatment TEXT,
        cost REAL,
        notes TEXT,
        active INTEGER DEFAULT 1,
        createdAt TEXT NOT NULL
      )
    ''');

    // Weight records table
    await db.execute('''
      CREATE TABLE weight_records(
        id TEXT PRIMARY KEY,
        rabbitId TEXT NOT NULL,
        weight REAL NOT NULL,
        date TEXT NOT NULL,
        notes TEXT
      )
    ''');

    // Barns/Locations table
    await db.execute('''
      CREATE TABLE barns(
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        rows TEXT,
        notes TEXT,
        createdAt TEXT NOT NULL
      )
    ''');

    // Transactions table
    await db.execute('''
      CREATE TABLE transactions(
        id TEXT PRIMARY KEY,
        type TEXT NOT NULL,
        category TEXT NOT NULL,
        amount REAL NOT NULL,
        date TEXT NOT NULL,
        description TEXT,
        notes TEXT,
        linkType TEXT NOT NULL,
        rabbitId TEXT,
        litterId TEXT,
        kitId TEXT,
        batchId TEXT,
        isBatchTransaction INTEGER DEFAULT 0,
        kitColor TEXT,
        kitSex TEXT,
        buyerInfo TEXT,
        createdAt TEXT NOT NULL,
        updatedAt TEXT NOT NULL
      )
    ''');
    await db.execute('''
  CREATE TABLE breeds(
    id TEXT PRIMARY KEY,
    name TEXT,
    genetics TEXT
  )
''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS task_directory(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        category TEXT NOT NULL,
        createdAt TEXT NOT NULL
      )
    ''');

    // Documents table for rabbit file attachments
    await db.execute('''
      CREATE TABLE IF NOT EXISTS documents(
        id TEXT PRIMARY KEY,
        rabbitId TEXT NOT NULL,
        name TEXT NOT NULL,
        filePath TEXT NOT NULL,
        fileType TEXT NOT NULL DEFAULT 'file',
        fileSize INTEGER NOT NULL DEFAULT 0,
        createdAt TEXT NOT NULL,
        folder TEXT DEFAULT 'Other'
      )
    ''');

    // Contacts table
    await db.execute('''
      CREATE TABLE IF NOT EXISTS contacts(
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        type TEXT DEFAULT 'Buyer',
        phone TEXT,
        email TEXT,
        farmName TEXT,
        notes TEXT,
        totalBought INTEGER DEFAULT 0,
        totalRevenue REAL DEFAULT 0.0,
        createdAt TEXT NOT NULL
      )
    ''');

    // Breeding plans table
    await db.execute('''
      CREATE TABLE IF NOT EXISTS breeding_plans(
        id TEXT PRIMARY KEY,
        doeId TEXT NOT NULL,
        buckId TEXT NOT NULL,
        plannedDate TEXT NOT NULL,
        notes TEXT,
        createdAt TEXT NOT NULL
      )
    ''');

    // Waitlist table
    await db.execute('''
      CREATE TABLE IF NOT EXISTS waitlist(
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        phone TEXT,
        email TEXT,
        userName TEXT,
        breed TEXT,
        gender TEXT,
        colorPreferred TEXT,
        specialNotes TEXT,
        createdAt TEXT NOT NULL,
        deposit TEXT
      )
    ''');

    print('✅ Database created successfully with all tables');
  }

  // ==================== RABBIT CRUD ====================
  Future _upgradeDB(Database db, int oldVersion, int newVersion) async {
    print('🔄 Upgrading database from $oldVersion to $newVersion');

    if (oldVersion < 17) {
      try {
        await db.execute("ALTER TABLE documents ADD COLUMN folder TEXT DEFAULT 'Other'");
        print('✅ Added folder column to documents table');
      } catch (e) {
        print('⚠️ Folder column might already exist: $e');
      }
    }

    if (oldVersion < 2) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS transactions(
          id TEXT PRIMARY KEY,
          type TEXT NOT NULL,
          category TEXT NOT NULL,
          amount REAL NOT NULL,
          date TEXT NOT NULL,
          description TEXT,
          notes TEXT,
          linkType TEXT NOT NULL,
          rabbitId TEXT,
          litterId TEXT,
          kitId TEXT,
          batchId TEXT,
          isBatchTransaction INTEGER DEFAULT 0,
          kitColor TEXT,
          kitSex TEXT,
          buyerInfo TEXT,
          createdAt TEXT NOT NULL,
          updatedAt TEXT NOT NULL
        )
      ''');
      print('✅ Added transactions table');
    }

    if (oldVersion < 3) {
      // Add archive-related columns
      try {
        await db.execute('ALTER TABLE rabbits ADD COLUMN butcherYield REAL');
        print('✅ Added butcherYield column');
      } catch (e) {
        print('⚠️ butcherYield column may already exist');
      }

      try {
        await db.execute('ALTER TABLE rabbits ADD COLUMN butcherCost REAL');
        print('✅ Added butcherCost column');
      } catch (e) {
        print('⚠️ butcherCost column may already exist');
      }

      try {
        await db.execute('ALTER TABLE rabbits ADD COLUMN deathCause TEXT');
        print('✅ Added deathCause column');
      } catch (e) {
        print('⚠️ deathCause column may already exist');
      }

      try {
        await db.execute('ALTER TABLE rabbits ADD COLUMN cullReason TEXT');
        print('✅ Added cullReason column');
      } catch (e) {
        print('⚠️ cullReason column may already exist');
      }
    }

    if (oldVersion < 4) {
      // Add litter-related columns
      try {
        await db.execute('ALTER TABLE litters ADD COLUMN dob TEXT');
        await db.execute('ALTER TABLE litters ADD COLUMN location TEXT');
        await db.execute('ALTER TABLE litters ADD COLUMN cage TEXT');
        await db.execute('ALTER TABLE litters ADD COLUMN breed TEXT');
        await db.execute('ALTER TABLE litters ADD COLUMN sire TEXT');
        await db.execute('ALTER TABLE litters ADD COLUMN dam TEXT');
        await db.execute('ALTER TABLE litters ADD COLUMN kits TEXT');
        print('✅ Added litter management columns');
      } catch (e) {
        print('⚠️ Litter columns may already exist: $e');
      }
    }

    if (oldVersion < 5) {
      // Add ignored column to tasks for disable functionality
      try {
        await db
            .execute('ALTER TABLE tasks ADD COLUMN ignored INTEGER DEFAULT 0');
        print('✅ Added ignored column to tasks');
      } catch (e) {
        print('⚠️ ignored column may already exist: $e');
      }

      // Add cost column to tasks for cost logging
      try {
        await db.execute('ALTER TABLE tasks ADD COLUMN cost REAL');
        print('✅ Added cost column to tasks');
      } catch (e) {
        print('⚠️ cost column may already exist: $e');
      }
    }

    if (oldVersion < 6) {
      // Add schedules table for recurring tasks
      try {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS schedules(
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            category TEXT,
            frequencyValue INTEGER NOT NULL,
            frequencyUnit TEXT NOT NULL,
            location TEXT,
            lastGenerated TEXT,
            active INTEGER DEFAULT 1,
            createdAt TEXT NOT NULL
          )
        ''');
        print('✅ Added schedules table');
      } catch (e) {
        print('⚠️ schedules table may already exist: $e');
      }
    }

    if (oldVersion < 7) {
      // Add scheduled_tasks table for synchronized tasks across screens
      try {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS scheduled_tasks(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL,
            category TEXT NOT NULL,
            frequency TEXT NOT NULL,
            linkType TEXT NOT NULL,
            linkedEntities TEXT,
            dueDate TEXT NOT NULL,
            createdAt TEXT NOT NULL,
            completedAt TEXT
          )
        ''');
        print('✅ Added scheduled_tasks table');
      } catch (e) {
        print('⚠️ scheduled_tasks table may already exist: $e');
      }
    }

    if (oldVersion < 8) {
      // Add per-rabbit custom pipeline settings columns
      try {
        await db.execute(
            'ALTER TABLE rabbits ADD COLUMN customPalpationDay INTEGER');
        await db
            .execute('ALTER TABLE rabbits ADD COLUMN customNestBoxDay INTEGER');
        await db.execute(
            'ALTER TABLE rabbits ADD COLUMN customGestationDay INTEGER');
        await db
            .execute('ALTER TABLE rabbits ADD COLUMN customWeanWeek INTEGER');
        print('✅ Added custom pipeline columns to rabbits');
      } catch (e) {
        print('⚠️ Custom pipeline columns may already exist: $e');
      }
    }

    if (oldVersion < 9) {
      // Add breeds table for breed library with genetics
      try {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS breeds(
            id TEXT PRIMARY KEY,
            name TEXT,
            genetics TEXT
          )
        ''');
        print('✅ Added breeds table');
      } catch (e) {
        print('⚠️ breeds table may already exist: $e');
      }
    }

    if (oldVersion < 10) {
      // Add task_directory table for user-defined task templates
      try {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS task_directory(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL,
            category TEXT NOT NULL,
            createdAt TEXT NOT NULL
          )
        ''');
        print('✅ Added task_directory table');
      } catch (e) {
        print('⚠️ task_directory table may already exist: $e');
      }
    }

    if (oldVersion < 11) {
      // Add documents table for rabbit file attachments
      try {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS documents(
            id TEXT PRIMARY KEY,
            rabbitId TEXT NOT NULL,
            name TEXT NOT NULL,
            filePath TEXT NOT NULL,
            fileType TEXT NOT NULL DEFAULT 'file',
            fileSize INTEGER NOT NULL DEFAULT 0,
            createdAt TEXT NOT NULL
          )
        ''');
        print('✅ Added documents table');
      } catch (e) {
        print('⚠️ documents table may already exist: $e');
      }
    }

    if (oldVersion < 12) {
      // Add completedAt column to scheduled_tasks for day-end cleanup
      try {
        await db
            .execute('ALTER TABLE scheduled_tasks ADD COLUMN completedAt TEXT');
        print('✅ Added completedAt column to scheduled_tasks');
      } catch (e) {
        print('⚠️ completedAt column may already exist in scheduled_tasks: $e');
      }
      // Add completedAt column to tasks (pipeline tasks) for day-end cleanup
      try {
        await db.execute('ALTER TABLE tasks ADD COLUMN completedAt TEXT');
        print('✅ Added completedAt column to tasks');
      } catch (e) {
        print('⚠️ completedAt column may already exist in tasks: $e');
      }
    }

    if (oldVersion < 13) {
      // Add new rabbit form fields
      final newColumns = {
        'earNumber': 'TEXT',
        'otherBreed': 'TEXT',
        'otherColor': 'TEXT',
        'broken': 'INTEGER',
        'viennaMarked': 'INTEGER',
        'viennaCarrier': 'INTEGER',
        'breederPrefix': 'TEXT',
        'grandChampionNumber': 'TEXT',
        'grandChampionLegs': 'INTEGER',
        'winnings': 'TEXT',
        'activeInRabbitry': 'INTEGER DEFAULT 1',
      };
      for (final entry in newColumns.entries) {
        try {
          await db.execute(
              'ALTER TABLE rabbits ADD COLUMN ${entry.key} ${entry.value}');
          print('✅ Added ${entry.key} column to rabbits');
        } catch (e) {
          print('⚠️ ${entry.key} column may already exist: $e');
        }
      }
    }

    if (oldVersion < 14) {
      try {
        await db.execute('ALTER TABLE rabbits ADD COLUMN fallOffs INTEGER');
        await db.execute('ALTER TABLE rabbits ADD COLUMN breedingNotes TEXT');
        print('✅ Added breeding fields to rabbits');
      } catch (e) {
        print('⚠️ breeding fields may already exist: $e');
      }

      final litterColumns = {
        'missedLitter': 'INTEGER DEFAULT 0',
        'colorsProduced': 'TEXT',
        'patternsProduced': 'TEXT',
        'bucksProduced': 'INTEGER',
        'doesProduced': 'INTEGER',
      };
      for (final entry in litterColumns.entries) {
        try {
          await db.execute(
              'ALTER TABLE litters ADD COLUMN ${entry.key} ${entry.value}');
          print('✅ Added ${entry.key} column to litters');
        } catch (e) {
          print('⚠️ ${entry.key} column may already exist: $e');
        }
      }
    }

    if (oldVersion < 15) {
      try {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS contacts(
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            phone TEXT,
            email TEXT,
            farmName TEXT,
            notes TEXT,
            createdAt TEXT NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE IF NOT EXISTS breeding_plans(
            id TEXT PRIMARY KEY,
            doeId TEXT NOT NULL,
            buckId TEXT NOT NULL,
            plannedDate TEXT NOT NULL,
            notes TEXT,
            createdAt TEXT NOT NULL
          )
        ''');
        print('✅ Added contacts and breeding_plans tables');
      } catch (e) {
        print('⚠️ Error adding new tables: $e');
      }
    }

    if (oldVersion < 16) {
      try {
        await db.execute(
            'ALTER TABLE contacts ADD COLUMN type TEXT DEFAULT "Buyer"');
        await db.execute(
            'ALTER TABLE contacts ADD COLUMN totalBought INTEGER DEFAULT 0');
        await db.execute(
            'ALTER TABLE contacts ADD COLUMN totalRevenue REAL DEFAULT 0.0');
        print(
            '✅ Added type, totalBought, and totalRevenue columns to contacts');
      } catch (e) {
        print('⚠️ Error upgrading contacts table to v16: $e');
      }
    }

    if (oldVersion < 22) {
      try {
        final List<Map<String, dynamic>> columns = await db.rawQuery('PRAGMA table_info(rabbits)');
        if (!columns.any((column) => column['name'] == 'acquiredDate')) {
          await db.execute('ALTER TABLE rabbits ADD COLUMN acquiredDate TEXT');
        }
        print('✅ Migration: Added acquiredDate column to rabbits for v22');
      } catch (e) {
        print('⚠️ acquiredDate column migration check failed: $e');
      }
    }
  }

  // ==================== UNIT CONVERSION ====================

  /// Currency conversion rates relative to USD
  static const Map<String, double> _currencyRatesFromUsd = {
    'usd': 1.0,
    'cad': 1.36,
    'eur': 0.92,
    'gbp': 0.79,
    'inr': 83.0,
    'aud': 1.53,
    'cny': 7.24,
    'rub': 92.0,
    'mxn': 17.15,
  };

  /// Convert all monetary values in the database from one currency to another
  Future<void> convertAllCurrencyValues(
      String fromCurrency, String toCurrency) async {
    if (fromCurrency == toCurrency) return;

    final fromRate = _currencyRatesFromUsd[fromCurrency] ?? 1.0;
    final toRate = _currencyRatesFromUsd[toCurrency] ?? 1.0;
    final conversionFactor = toRate / fromRate;

    final db = await database;

    await db.transaction((txn) async {
      // Convert transactions.amount
      await txn.rawUpdate(
        'UPDATE transactions SET amount = amount * ? WHERE amount IS NOT NULL',
        [conversionFactor],
      );

      // Convert rabbits.salePrice
      await txn.rawUpdate(
        'UPDATE rabbits SET salePrice = salePrice * ? WHERE salePrice IS NOT NULL',
        [conversionFactor],
      );

      // Convert rabbits.butcherCost
      await txn.rawUpdate(
        'UPDATE rabbits SET butcherCost = butcherCost * ? WHERE butcherCost IS NOT NULL',
        [conversionFactor],
      );

      // Convert health_records.cost
      await txn.rawUpdate(
        'UPDATE health_records SET cost = cost * ? WHERE cost IS NOT NULL',
        [conversionFactor],
      );

      // Convert tasks.cost
      await txn.rawUpdate(
        'UPDATE tasks SET cost = cost * ? WHERE cost IS NOT NULL',
        [conversionFactor],
      );
    });

    print(
        '✅ Converted all currency values from $fromCurrency to $toCurrency (factor: ${conversionFactor.toStringAsFixed(4)})');
  }

  /// Weight conversion factor from lbs to kg and vice versa
  static const double _lbsToKg = 0.45359237;
  static const double _kgToLbs = 2.20462262;

  /// Convert all weight values in the database from one unit to another
  Future<void> convertAllWeightValues(String fromUnit, String toUnit) async {
    if (fromUnit == toUnit) return;

    final conversionFactor = fromUnit == 'lbs' ? _lbsToKg : _kgToLbs;

    final db = await database;

    await db.transaction((txn) async {
      // Convert rabbits.weight
      await txn.rawUpdate(
        'UPDATE rabbits SET weight = weight * ? WHERE weight IS NOT NULL',
        [conversionFactor],
      );

      // Convert weight_records.weight
      await txn.rawUpdate(
        'UPDATE weight_records SET weight = weight * ? WHERE weight IS NOT NULL',
        [conversionFactor],
      );

      // Convert rabbits.butcherYield
      await txn.rawUpdate(
        'UPDATE rabbits SET butcherYield = butcherYield * ? WHERE butcherYield IS NOT NULL',
        [conversionFactor],
      );
    });

    print(
        '✅ Converted all weight values from $fromUnit to $toUnit (factor: ${conversionFactor.toStringAsFixed(4)})');
  }

  bool _isRabbitColumnsEnsured = false;
  bool _isLittersTableMigrated = false;
  String? _cachedDocDirPath;

  // ==================== RABBIT CRUD ====================

  Future<void> insertRabbit(Rabbit rabbit) async {
    final db = await database;
    await _ensureRabbitColumns(db);
    await db.insert('rabbits', rabbit.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace);
    notifyDataChanged();
    print('✅ Inserted rabbit: ${rabbit.name}');
  }

  Future<String?> _fixPhotoPath(String? path) async {
    if (path == null || path.isEmpty) return null;
    if (File(path).existsSync()) return path;
    try {
      _cachedDocDirPath ??= (await getApplicationDocumentsDirectory()).path;
      final fileName = basename(path);
      final photosDirPath = join(_cachedDocDirPath!, 'rabbit_photos', fileName);
      if (File(photosDirPath).existsSync()) {
        return photosDirPath;
      }
      final directDocPath = join(_cachedDocDirPath!, fileName);
      if (File(directDocPath).existsSync()) {
        return directDocPath;
      }
    } catch (e) {
      print('Error resolving photo path: $e');
    }
    return path;
  }

  Future<Rabbit> _resolveRabbitPhotos(Rabbit rabbit) async {
    if (rabbit.photos == null || rabbit.photos!.isEmpty) return rabbit;
    final List<String> resolvedPhotos = [];
    for (final path in rabbit.photos!) {
      final resolved = await _fixPhotoPath(path);
      if (resolved != null) {
        resolvedPhotos.add(resolved);
      }
    }
    return rabbit.copyWith(photos: resolvedPhotos);
  }

  /// Checks all resting / breeding does and updates their status to OPEN once rebreeding day is reached.
  Future<void> checkAndUpdateRebreedStatuses() async {
    final db = await database;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final rebreedDaysSetting = SettingsService.instance.rebreedDays;

    final candidateRabbitsMap = await db.query(
      'rabbits',
      where: 'status = ? OR status = ? OR status = ?',
      whereArgs: [
        RabbitStatus.resting.toString(),
        'resting',
        'Resting',
      ],
    );

    for (final map in candidateRabbitsMap) {
      final doeId = map['id'] as String;
      final lastBreedStr = map['lastBreedDate'] as String?;
      final lastBreed = lastBreedStr != null ? DateTime.tryParse(lastBreedStr) : null;
      final kindleStr = map['kindleDate'] as String?;
      final kindle = kindleStr != null ? DateTime.tryParse(kindleStr) : null;
      final dueDateStr = map['dueDate'] as String?;
      final dueDate = dueDateStr != null ? DateTime.tryParse(dueDateStr) : null;

      // If doe is currently bred (has active breeding / upcoming due date), NEVER reset her to open!
      if (dueDate != null && !today.isAfter(DateTime(dueDate.year, dueDate.month, dueDate.day))) {
        continue;
      }
      if (lastBreed != null && today.difference(lastBreed).inDays <= 35) {
        continue;
      }

      final updatedAtStr = map['updatedAt'] as String?;
      final updatedAt = updatedAtStr != null ? DateTime.tryParse(updatedAtStr) : null;

      final tasks = await db.query(
        'tasks',
        where: 'rabbitId = ? AND (taskType = ? OR taskType = ?)',
        whereArgs: [doeId, 'open_breeding', 'resting'],
      );

      bool isRebreedDue = false;

      if (tasks.isNotEmpty) {
        for (final t in tasks) {
          final dueDateStr = t['dueDate'] as String?;
          if (dueDateStr != null) {
            final dueDate = DateTime.tryParse(dueDateStr);
            if (dueDate != null && !today.isBefore(DateTime(dueDate.year, dueDate.month, dueDate.day))) {
              isRebreedDue = true;
              break;
            }
          }
        }
      } else if (updatedAt != null) {
        final rebreedTargetDate = updatedAt.add(Duration(days: rebreedDaysSetting));
        if (!today.isBefore(DateTime(rebreedTargetDate.year, rebreedTargetDate.month, rebreedTargetDate.day))) {
          isRebreedDue = true;
        }
      } else {
        isRebreedDue = true;
      }

      if (isRebreedDue) {
        await db.update(
          'rabbits',
          {
            'status': RabbitStatus.open.toString(),
            'updatedAt': now.toIso8601String(),
          },
          where: 'id = ?',
          whereArgs: [doeId],
        );
        await db.update(
          'tasks',
          {
            'completed': 1,
            'completedAt': now.toIso8601String(),
          },
          where: 'rabbitId = ? AND (taskType = ? OR taskType = ?)',
          whereArgs: [doeId, 'open_breeding', 'resting'],
        );
      }
    }

    // Self-healing: If a doe was bred (has upcoming dueDate and recent breedDate) but was wrongly marked as open/resting/nursing,
    // restore her status to PREGNANT/PALPATEDUE so she doesn't appear in Open Does, and clear stale kindleDate.
    final wronglyOpenDoes = await db.query(
      'rabbits',
      where: 'type = ? AND dueDate IS NOT NULL AND (status = ? OR status = ? OR status = ? OR status = ? OR status = ? OR status = ?)',
      whereArgs: [
        RabbitType.doe.toString(),
        RabbitStatus.open.toString(),
        'open',
        RabbitStatus.resting.toString(),
        'resting',
        RabbitStatus.nursing.toString(),
        'nursing',
      ],
    );
    for (final map in wronglyOpenDoes) {
      final dueDateStr = map['dueDate'] as String?;
      final dueDate = dueDateStr != null ? DateTime.tryParse(dueDateStr) : null;
      final lastBreedStr = map['lastBreedDate'] as String?;
      final lastBreed = lastBreedStr != null ? DateTime.tryParse(lastBreedStr) : null;
      if (dueDate != null && !today.isAfter(DateTime(dueDate.year, dueDate.month, dueDate.day).add(const Duration(days: 5)))) {
        if (lastBreed == null || today.difference(lastBreed).inDays <= 38) {
          final settings = SettingsService.instance;
          final statusToSet = settings.palpationEnabled && (map['palpationResult'] == null || map['palpationResult'] == 0)
              ? RabbitStatus.palpateDue.toString()
              : RabbitStatus.pregnant.toString();
          await db.update(
            'rabbits',
            {
              'status': statusToSet,
              'kindleDate': null,
              'updatedAt': now.toIso8601String(),
            },
            where: 'id = ?',
            whereArgs: [map['id']],
          );
          notifyDataChanged();
        }
      }
    }

    // Ensure any doe currently bred has stale kindleDate cleared from rabbits table so old kindle dates don't linger
    await db.rawUpdate(
      "UPDATE rabbits SET kindleDate = NULL WHERE dueDate IS NOT NULL AND (status LIKE '%pregnant%' OR status LIKE '%palpate%')",
    );
  }

  Future<void> fixPedigreeRabbits() async {
    try {
      final db = await database;
      await db.rawUpdate(
        "UPDATE rabbits SET type = 'RabbitType.pedigree', status = 'RabbitStatus.archived' WHERE id LIKE 'PED-%' OR id LIKE 'ped_%'",
      );
    } catch (e) {
      print('Error in fixPedigreeRabbits: $e');
    }
  }

  Future<List<Rabbit>> getAllRabbits() async {
    await fixPedigreeRabbits();
    await checkAndUpdateRebreedStatuses();
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'rabbits',
      where: 'status != ? AND status != ? AND status != ? AND status NOT LIKE ? AND archiveDate IS NULL AND archiveReason IS NULL AND type != ? AND type != ? AND id NOT LIKE ? AND id NOT LIKE ?',
      whereArgs: ['RabbitStatus.archived', 'archived', 'Archived', '%archived%', 'RabbitType.pedigree', 'pedigree', 'PED-%', 'ped_%'],
      orderBy: 'name ASC',
    );
    final list = List.generate(maps.length, (i) => Rabbit.fromMap(maps[i]));
    final resolved = <Rabbit>[];
    for (final r in list) {
      if (r.type == RabbitType.pedigree || r.id.startsWith('PED-') || r.id.startsWith('ped_')) continue;
      resolved.add(await _resolveRabbitPhotos(r));
    }
    return resolved;
  }

  Future<List<Rabbit>> getArchivedRabbits() async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'rabbits',
      where: '(status = ? OR status = ? OR status = ? OR status LIKE ? OR archiveDate IS NOT NULL OR archiveReason IS NOT NULL) AND type != ? AND type != ? AND id NOT LIKE ? AND id NOT LIKE ?',
      whereArgs: ['RabbitStatus.archived', 'archived', 'Archived', '%archived%', 'RabbitType.pedigree', 'pedigree', 'PED-%', 'ped_%'],
      orderBy: 'COALESCE(archiveDate, updatedAt, createdAt) DESC',
    );
    final list = List.generate(maps.length, (i) => Rabbit.fromMap(maps[i]));
    final resolved = <Rabbit>[];
    for (final r in list) {
      if (r.type == RabbitType.pedigree || r.id.startsWith('PED-') || r.id.startsWith('ped_')) continue;
      resolved.add(await _resolveRabbitPhotos(r));
    }
    return resolved;
  }

  Future<Rabbit?> getRabbit(String id) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'rabbits',
      where: 'id = ?',
      whereArgs: [id],
    );
    if (maps.isEmpty) return null;
    final r = Rabbit.fromMap(maps.first);
    return await _resolveRabbitPhotos(r);
  }

  /// Returns a map of all rabbit IDs to their display names (Prefix + Name or Name)
  Future<Map<String, String>> getAllRabbitDisplayNames() async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.rawQuery(
      'SELECT id, name, breederPrefix FROM rabbits',
    );
    final result = <String, String>{};
    for (final map in maps) {
      final id = map['id'] as String?;
      final name = (map['name'] as String? ?? '').trim();
      final prefix = (map['breederPrefix'] as String? ?? '').trim();
      if (id != null && id.isNotEmpty) {
        if (prefix.isNotEmpty && name.isNotEmpty) {
          result[id] = '$prefix $name';
        } else if (name.isNotEmpty) {
          result[id] = name;
        } else if (prefix.isNotEmpty) {
          result[id] = prefix;
        }
      }
    }
    return result;
  }

  Future<List<Rabbit>> getRabbitsByType(RabbitType type) async {
    final db = await database;
    if (type == RabbitType.pedigree) {
      final List<Map<String, dynamic>> maps = await db.query(
        'rabbits',
        where: 'type = ? OR type = ? OR id LIKE ? OR id LIKE ?',
        whereArgs: ['RabbitType.pedigree', 'pedigree', 'PED-%', 'ped_%'],
        orderBy: 'name ASC',
      );
      final list = List.generate(maps.length, (i) => Rabbit.fromMap(maps[i]));
      final resolved = <Rabbit>[];
      for (final r in list) {
        resolved.add(await _resolveRabbitPhotos(r));
      }
      return resolved;
    }
    final List<Map<String, dynamic>> maps = await db.query(
      'rabbits',
      where: 'type = ? AND status != ?',
      whereArgs: [type.toString(), 'RabbitStatus.archived'],
      orderBy: 'name ASC',
    );
    final list = List.generate(maps.length, (i) => Rabbit.fromMap(maps[i]));
    final resolved = <Rabbit>[];
    for (final r in list) {
      if (r.type == RabbitType.pedigree || r.id.startsWith('PED-') || r.id.startsWith('ped_')) continue;
      resolved.add(await _resolveRabbitPhotos(r));
    }
    return resolved;
  }

  Future<List<Rabbit>> getRabbitsByStatus(RabbitStatus status) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'rabbits',
      where: 'status = ?',
      whereArgs: [status.toString()],
      orderBy: 'name ASC',
    );
    final list = List.generate(maps.length, (i) => Rabbit.fromMap(maps[i]));
    final resolved = <Rabbit>[];
    for (final r in list) {
      resolved.add(await _resolveRabbitPhotos(r));
    }
    return resolved;
  }

  Future<List<Rabbit>> getRabbitsByTypeAndStatus(
      RabbitType type, RabbitStatus status) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'rabbits',
      where: 'type = ? AND status = ?',
      whereArgs: [type.toString(), status.toString()],
      orderBy: 'name ASC',
    );
    final list = List.generate(maps.length, (i) => Rabbit.fromMap(maps[i]));
    final resolved = <Rabbit>[];
    for (final r in list) {
      resolved.add(await _resolveRabbitPhotos(r));
    }
    return resolved;
  }

  Future<List<Rabbit>> getAvailableBucks() async {
    final activeRabbits = await getAllRabbits();
    final archivedRabbits = await getArchivedRabbits();

    final activeBucks = activeRabbits.where((r) => r.type == RabbitType.buck && !r.isArchived).toList();
    final archivedBucks = archivedRabbits.where((r) => r.type == RabbitType.buck).toList();

    final seenIds = <String>{};
    final list = <Rabbit>[];
    for (final r in [...activeBucks, ...archivedBucks]) {
      if (seenIds.add(r.id)) {
        list.add(r);
      }
    }

    // Non-archived first, then archived bucks at the very bottom
    list.sort((a, b) {
      final aArchived = a.isArchived;
      final bArchived = b.isArchived;
      if (aArchived != bArchived) {
        return aArchived ? 1 : -1;
      }
      if (SettingsService.instance.sortDoeBuck == 'Ear Number') {
        final earA = (a.earNumber ?? a.id).trim().toLowerCase();
        final earB = (b.earNumber ?? b.id).trim().toLowerCase();
        final earCompare = earA.compareTo(earB);
        if (earCompare != 0) return earCompare;
        return a.name.trim().toLowerCase().compareTo(b.name.trim().toLowerCase());
      }
      final nameCompare = a.name.trim().toLowerCase().compareTo(b.name.trim().toLowerCase());
      if (nameCompare != 0) return nameCompare;
      final breedCompare = a.breed.trim().toLowerCase().compareTo(b.breed.trim().toLowerCase());
      if (breedCompare != 0) return breedCompare;
      final prefixCompare = (a.breederPrefix ?? '').trim().toLowerCase().compareTo((b.breederPrefix ?? '').trim().toLowerCase());
      if (prefixCompare != 0) return prefixCompare;
      final earA = (a.earNumber ?? a.id).trim().toLowerCase();
      final earB = (b.earNumber ?? b.id).trim().toLowerCase();
      return earA.compareTo(earB);
    });

    final resolved = <Rabbit>[];
    for (final r in list) {
      resolved.add(await _resolveRabbitPhotos(r));
    }
    return resolved;
  }

  Future<List<Rabbit>> getAvailableDoes() async {
    final activeRabbits = await getAllRabbits();
    final archivedRabbits = await getArchivedRabbits();

    final activeDoes = activeRabbits.where((r) => r.type == RabbitType.doe && !r.isArchived).toList();
    final archivedDoes = archivedRabbits.where((r) => r.type == RabbitType.doe).toList();

    final seenIds = <String>{};
    final list = <Rabbit>[];
    for (final r in [...activeDoes, ...archivedDoes]) {
      if (seenIds.add(r.id)) {
        list.add(r);
      }
    }

    // Non-archived first, then archived does at the very bottom
    list.sort((a, b) {
      final aArchived = a.isArchived;
      final bArchived = b.isArchived;
      if (aArchived != bArchived) {
        return aArchived ? 1 : -1;
      }
      if (SettingsService.instance.sortDoeBuck == 'Ear Number') {
        final earA = (a.earNumber ?? a.id).trim().toLowerCase();
        final earB = (b.earNumber ?? b.id).trim().toLowerCase();
        final earCompare = earA.compareTo(earB);
        if (earCompare != 0) return earCompare;
        return a.name.trim().toLowerCase().compareTo(b.name.trim().toLowerCase());
      }
      final nameCompare = a.name.trim().toLowerCase().compareTo(b.name.trim().toLowerCase());
      if (nameCompare != 0) return nameCompare;
      final breedCompare = a.breed.trim().toLowerCase().compareTo(b.breed.trim().toLowerCase());
      if (breedCompare != 0) return breedCompare;
      final prefixCompare = (a.breederPrefix ?? '').trim().toLowerCase().compareTo((b.breederPrefix ?? '').trim().toLowerCase());
      if (prefixCompare != 0) return prefixCompare;
      final earA = (a.earNumber ?? a.id).trim().toLowerCase();
      final earB = (b.earNumber ?? b.id).trim().toLowerCase();
      return earA.compareTo(earB);
    });

    final resolved = <Rabbit>[];
    for (final r in list) {
      resolved.add(await _resolveRabbitPhotos(r));
    }
    return resolved;
  }

  Future<List<Rabbit>> getOpenDoes() async {
    await SettingsService.instance.init();
    await checkAndUpdateRebreedStatuses();

    final allRabbits = await getAllRabbits();
    final does = allRabbits.where((r) => r.type == RabbitType.doe && r.status != RabbitStatus.archived).toList();
    final litters = await getLitters();
    final rebreedDays = SettingsService.instance.rebreedDays;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    final db = await database;
    final eligibleDoes = <Rabbit>[];

    for (final doe in does) {
      // If doe is already bred / pregnant (has upcoming dueDate or pregnant/palpateDue status or recent breedDate), she is NOT open!
      // A breeding only counts as "current" if no litter has been born from it
      // yet. Once that litter is logged (even if it died), she is open again.
      DateTime? lastLitterDate;
      for (final l in litters) {
        if (l.doeId != doe.id) continue;
        final d = l.kindleDate ?? l.dob;
        if (lastLitterDate == null || d.isAfter(lastLitterDate)) lastLitterDate = d;
      }
      final bool bredSinceLastLitter = doe.lastBreedDate != null &&
          (lastLitterDate == null || doe.lastBreedDate!.isAfter(lastLitterDate));

      final dueDate = doe.dueDate;
      final isUpcomingDue = dueDate != null &&
          (doe.lastBreedDate == null || bredSinceLastLitter) &&
          !today.isAfter(DateTime(dueDate.year, dueDate.month, dueDate.day).add(const Duration(days: 5)));
      final isRecentlyBred = bredSinceLastLitter && today.difference(doe.lastBreedDate!).inDays <= 38;
      if (doe.status == RabbitStatus.pregnant ||
          doe.status == RabbitStatus.palpateDue ||
          isRecentlyBred ||
          isUpcomingDue) {
        continue;
      }

      if (doe.status == RabbitStatus.open) {
        if (!isUpcomingDue) {
          eligibleDoes.add(doe);
        }
      } else if (doe.status == RabbitStatus.nursing) {
        if (isUpcomingDue || isRecentlyBred) {
          continue;
        }
        // Check if active nursing litter / kindle date is >= rebreedDays
        final activeLitter = litters.where((l) => l.doeId == doe.id && (l.status.toLowerCase() == 'nursing' || l.status.toLowerCase() == 'active')).firstOrNull;
        final litterDate = activeLitter?.kindleDate ?? activeLitter?.dob ?? doe.kindleDate;
        if (litterDate != null) {
          final kindleDay = DateTime(litterDate.year, litterDate.month, litterDate.day);
          final daysSinceKindle = today.difference(kindleDay).inDays;
          if (daysSinceKindle >= rebreedDays) {
            eligibleDoes.add(doe);
          }
        } else if (doe.updatedAt != null) {
          final updateDay = DateTime(doe.updatedAt!.year, doe.updatedAt!.month, doe.updatedAt!.day);
          final daysSinceUpdate = today.difference(updateDay).inDays;
          if (daysSinceUpdate >= rebreedDays) {
            eligibleDoes.add(doe);
          }
        } else {
          eligibleDoes.add(doe);
        }
      } else if (doe.status == RabbitStatus.resting) {
        final openTasks = await db.query('tasks', where: 'rabbitId = ?', whereArgs: [doe.id]);
        final openBreedTask = openTasks.where((t) => (t['taskType'] == 'open_breeding' || t['taskType'] == 'resting') && t['completed'] != 1).firstOrNull;
        if (openBreedTask != null && openBreedTask['dueDate'] != null) {
          final d = DateTime.tryParse(openBreedTask['dueDate'].toString());
          if (d != null) {
            final dueDay = DateTime(d.year, d.month, d.day);
            if (!today.isBefore(dueDay)) {
              eligibleDoes.add(doe);
            }
          } else {
            eligibleDoes.add(doe);
          }
        } else {
          final refDate = doe.updatedAt ?? doe.kindleDate;
          if (refDate != null) {
            final refDay = DateTime(refDate.year, refDate.month, refDate.day);
            final daysSinceRef = today.difference(refDay).inDays;
            if (daysSinceRef >= rebreedDays) {
              eligibleDoes.add(doe);
            }
          } else {
            eligibleDoes.add(doe);
          }
        }
      }
    }

    eligibleDoes.sort((a, b) {
      final breedCompare = a.breed.trim().toLowerCase().compareTo(b.breed.trim().toLowerCase());
      if (breedCompare != 0) return breedCompare;
      final nameCompare = a.name.trim().toLowerCase().compareTo(b.name.trim().toLowerCase());
      if (nameCompare != 0) return nameCompare;
      final prefixCompare = (a.breederPrefix ?? '').trim().toLowerCase().compareTo((b.breederPrefix ?? '').trim().toLowerCase());
      if (prefixCompare != 0) return prefixCompare;
      final earA = (a.earNumber ?? a.id).trim().toLowerCase();
      final earB = (b.earNumber ?? b.id).trim().toLowerCase();
      return earA.compareTo(earB);
    });

    final resolved = <Rabbit>[];
    for (final r in eligibleDoes) {
      resolved.add(await _resolveRabbitPhotos(r));
    }
    return resolved;
  }

  Future<void> _ensureRabbitColumns(Database db) async {
    if (_isRabbitColumnsEnsured) return;
    try {
      final List<Map<String, dynamic>> columns = await db.rawQuery('PRAGMA table_info(rabbits)');
      final existingCols = columns.map((c) => c['name'] as String).toSet();
      
      final requiredCols = {
        'fallOffs': 'INTEGER',
        'breedingNotes': 'TEXT',
        'acquiredDate': 'TEXT',
        'maturityDate': 'TEXT',
        'earNumber': 'TEXT',
        'otherBreed': 'TEXT',
        'otherColor': 'TEXT',
        'broken': 'INTEGER',
        'viennaMarked': 'INTEGER',
        'viennaCarrier': 'INTEGER',
        'breederPrefix': 'TEXT',
        'grandChampionNumber': 'TEXT',
        'grandChampionLegs': 'INTEGER',
        'winnings': 'TEXT',
        'activeInRabbitry': 'INTEGER DEFAULT 1',
        'customPalpationDay': 'INTEGER',
        'customNestBoxDay': 'INTEGER',
        'customGestationDay': 'INTEGER',
        'customWeanWeek': 'INTEGER',
        'quarantineStartDate': 'TEXT',
        'quarantineEndDate': 'TEXT',
        'quarantineReason': 'TEXT',
        'archiveReason': 'TEXT',
        'archiveDate': 'TEXT',
        'archiveNotes': 'TEXT',
        'salePrice': 'REAL',
        'buyerInfo': 'TEXT',
        'butcherYield': 'REAL',
        'butcherCost': 'REAL',
        'deathCause': 'TEXT',
        'cullReason': 'TEXT',
      };

      for (final entry in requiredCols.entries) {
        if (!existingCols.contains(entry.key)) {
          await db.execute('ALTER TABLE rabbits ADD COLUMN ${entry.key} ${entry.value}');
          print('🔨 Added missing column: ${entry.key}');
        }
      }
      _isRabbitColumnsEnsured = true;
    } catch (e) {
      print('❌ _ensureRabbitColumns error: $e');
    }
  }

  Future<void> updateRabbit(Rabbit rabbit) async {
    final db = await database;
    await _ensureRabbitColumns(db);
    rabbit.updatedAt = DateTime.now();
    await db.update('rabbits', rabbit.toMap(),
        where: 'id = ?', whereArgs: [rabbit.id]);
    notifyDataChanged();
    print('✅ Updated rabbit: ${rabbit.name}');
  }


  Future<void> deleteRabbit(String id) async {
    final db = await database;
    await db.delete('rabbits', where: 'id = ?', whereArgs: [id]);
    notifyDataChanged();
    print('🗑️ Deleted rabbit: $id');
  }

  // ==================== BREEDING OPERATIONS ====================

  Future<void> logBreeding(
      String doeId, String buckId, DateTime breedDate, int gestationDays,
      {int? customPalpationDays,
      int? customNestBoxDays,
      int? fallOffs,
      String? breedingNotes}) async {
    final db = await database;
    final settings = SettingsService.instance;
    final palpDays = customPalpationDays ?? settings.palpationDays;
    final nestDays = customNestBoxDays ?? settings.nestBoxDays;
    final palpationDate = breedDate.add(Duration(days: palpDays));
    final nestBoxDate = breedDate.add(Duration(days: nestDays));
    final dueDate = breedDate.add(Duration(days: gestationDays));

    // Determine initial status based on pipeline settings
    RabbitStatus initialStatus;
    if (settings.palpationEnabled) {
      initialStatus = RabbitStatus.palpateDue;
    } else if (settings.nestBoxEnabled) {
      initialStatus = RabbitStatus.pregnant;
    } else {
      initialStatus = RabbitStatus.pregnant;
    }

    await db.update(
      'rabbits',
      {
        'status': initialStatus.toString(),
        'lastBreedDate': breedDate.toIso8601String(),
        'lastBreedBuckId': buckId,
        'palpationDate':
            settings.palpationEnabled ? palpationDate.toIso8601String() : null,
        'dueDate': dueDate.toIso8601String(),
        'kindleDate': null,
        'fallOffs': fallOffs,
        'breedingNotes': breedingNotes,
        'updatedAt': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [doeId],
    );

    // Delete any obsolete open_breeding / previous breeding tasks for this doe.
    // If the doe has an active nursing litter, do NOT delete her 'wean' task!
    final allLitters = await getLitters();
    final bool isStillNursing = allLitters.any((l) =>
      l.doeId == doeId &&
      l.status.toLowerCase() == 'nursing'
    );
    final tasksToDelete = [
      'palpation',
      'nestbox',
      'kindle',
      'open_breeding',
      'resting',
      if (!isStillNursing) 'wean',
    ];
    final placeholders = List.filled(tasksToDelete.length, '?').join(', ');
    await db.delete(
      'tasks',
      where: 'rabbitId = ? AND taskType IN ($placeholders)',
      whereArgs: [doeId, ...tasksToDelete],
    );

    // Create tasks based on pipeline settings
    if (settings.palpationEnabled && settings.palpationAutoTask) {
      // Palpation is enabled and auto-create is ON
      await insertTask({
        'id': 'task_palp_${DateTime.now().millisecondsSinceEpoch}',
        'rabbitId': doeId,
        'title': 'Palpation Check',
        'description': 'Day $palpDays pregnancy check',
        'taskType': 'palpation',
        'dueDate': palpationDate.toIso8601String(),
        'completed': 0,
        'createdAt': DateTime.now().toIso8601String(),
      });
    } else if (settings.nestBoxEnabled && settings.nestBoxAutoTask) {
      // Skip palpation, go directly to nest box
      await insertTask({
        'id': 'task_nest_${DateTime.now().millisecondsSinceEpoch}',
        'rabbitId': doeId,
        'title': 'Add Nest Box',
        'description': 'Prepare for kindling',
        'taskType': 'nestbox',
        'dueDate': nestBoxDate.toIso8601String(),
        'completed': 0,
        'createdAt': DateTime.now().toIso8601String(),
      });
    } else if (settings.kindleAutoTask) {
      // Skip both palpation and nest box, go directly to kindle
      await insertTask({
        'id': 'task_kindle_${DateTime.now().millisecondsSinceEpoch}',
        'rabbitId': doeId,
        'title': 'Expected Kindle',
        'description': 'Due date for birth',
        'taskType': 'kindle',
        'dueDate': dueDate.toIso8601String(),
        'completed': 0,
        'createdAt': DateTime.now().toIso8601String(),
      });
    }

    print('✅ Logged breeding for doe $doeId with buck $buckId');
  }

  Future<void> confirmPregnancy(
      String doeId, bool isPregnant, int gestationDays) async {
    final db = await database;
    final settings = SettingsService.instance;
    final rabbit = await getRabbit(doeId);
    if (rabbit == null) return;

    if (isPregnant) {
      final nestBoxDate = rabbit.dueDate!.subtract(Duration(days: 3));

      await db.update(
        'rabbits',
        {
          'status': RabbitStatus.pregnant.toString(),
          'palpationResult': 1,
          'updatedAt': DateTime.now().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [doeId],
      );

      // Create tasks based on pipeline settings
      if (settings.nestBoxEnabled && settings.nestBoxAutoTask) {
        await insertTask({
          'id': 'task_nest_${DateTime.now().millisecondsSinceEpoch}',
          'rabbitId': doeId,
          'title': 'Add Nest Box',
          'description': 'Prepare for kindling',
          'taskType': 'nestbox',
          'dueDate': nestBoxDate.toIso8601String(),
          'completed': 0,
          'createdAt': DateTime.now().toIso8601String(),
        });
      }

      if (settings.kindleAutoTask) {
        await insertTask({
          'id': 'task_kindle_${DateTime.now().millisecondsSinceEpoch + 1}',
          'rabbitId': doeId,
          'title': 'Expected Kindle',
          'description': 'Due date for birth',
          'taskType': 'kindle',
          'dueDate': rabbit.dueDate!.toIso8601String(),
          'completed': 0,
          'createdAt': DateTime.now().toIso8601String(),
        });
      }
    } else {
      // Archive breeding as "Not Taken" litter before resetting
      if (rabbit.lastBreedDate != null) {
        String buckName = '';
        if (rabbit.lastBreedBuckId != null) {
          final buck = await getRabbit(rabbit.lastBreedBuckId!);
          buckName = buck?.name ?? '';
        }
        final notTakenId = 'litter_nt_${DateTime.now().millisecondsSinceEpoch}';
        await insertLitter({
          'id': notTakenId,
          'doeId': doeId,
          'buckId': rabbit.lastBreedBuckId,
          'doeName': rabbit.name,
          'buckName': buckName,
          'breedDate': rabbit.lastBreedDate!.toIso8601String(),
          'status': 'Not Taken',
          'totalBorn': 0,
          'aliveBorn': 0,
          'deadBorn': 0,
          'kits': '[]',
          'createdAt': DateTime.now().toIso8601String(),
          'updatedAt': DateTime.now().toIso8601String(),
        });
      }

      // Reset status to open
      await db.update(
        'rabbits',
        {
          'status': RabbitStatus.open.toString(),
          'palpationResult': 0,
          'lastBreedDate': null,
          'lastBreedBuckId': null,
          'palpationDate': null,
          'dueDate': null,
          'fallOffs': null,
          'breedingNotes': null,
          'updatedAt': DateTime.now().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [doeId],
      );
    }

    // Mark all pending palpation tasks for this rabbit as complete
    await db.update(
      'tasks',
      {
        'completed': 1,
        'completedAt': DateTime.now().toIso8601String(),
      },
      where: 'rabbitId = ? AND taskType = ? AND completed = ?',
      whereArgs: [doeId, 'palpation', 0],
    );

    print('✅ Confirmed pregnancy for $doeId: $isPregnant');
  }


  Future<void> logBirth(
    String doeId,
    int totalBorn,
    int aliveBorn,
    DateTime kindleDate,
    int weaningWeeks, {
    String? litterId,
    List<Map<String, dynamic>>? kits,
    bool? missedLitter,
    String? colorsProduced,
    String? patternsProduced,
    int? bucksProduced,
    int? doesProduced,
    int? peanutsProduced,
    String? notes,
  }) async {
    final db = await database;
    final settings = SettingsService.instance;
    final rabbit = await getRabbit(doeId);
    if (rabbit == null) return;

    final isMissed = missedLitter == true;
    final weanDate = kindleDate.add(Duration(days: weaningWeeks * 7));

    final shouldBeNursing = !isMissed && aliveBorn > 0;

    await db.update(
      'rabbits',
      {
        'status': shouldBeNursing
            ? RabbitStatus.nursing.toString()
            : RabbitStatus.open.toString(),
        'kindleDate': null, // ✅ CLEAR expected date after birth is logged
        'currentLitterSize': isMissed ? 0 : aliveBorn,
        'weanDate': shouldBeNursing ? weanDate.toIso8601String() : null,
        'dueDate': null,
        'lastBreedDate':
            isMissed ? null : rabbit.lastBreedDate?.toIso8601String(),
        'lastBreedBuckId': isMissed ? null : rabbit.lastBreedBuckId,
        'updatedAt': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [doeId],
    );

    // ✅ Use custom litter ID if provided, otherwise generate sequential one
    final finalLitterId = litterId ?? await _generateNextLitterId();

    // ✅ Get buck name if available
    String buckName = '';
    if (rabbit.lastBreedBuckId != null) {
      final buck = await getRabbit(rabbit.lastBreedBuckId!);
      buckName = buck?.name ?? '';
    }

    // ✅ Encode kits to JSON string
    String kitsJson = '[]';
    if (!isMissed && kits != null && kits.isNotEmpty) {
      kitsJson = jsonEncode(kits);
    }

    await insertLitter({
      'id': finalLitterId,
      'doeId': doeId,
      'doeName': rabbit.name,
      'buckId': rabbit.lastBreedBuckId ?? '',
      'buckName': buckName,
      'breedDate': rabbit.lastBreedDate?.toIso8601String() ??
          kindleDate.toIso8601String(),
      'kindleDate': kindleDate.toIso8601String(),
      'dob': kindleDate.toIso8601String(),
      'totalBorn': totalBorn,
      'aliveBorn': aliveBorn,
      'deadBorn': totalBorn - aliveBorn,
      'currentAlive': aliveBorn,
      'weanDate': weanDate.toIso8601String(),
      // All kits born dead -> 'Litter Died' (goes to Litter History)
      'status': isMissed ? 'archived' : (aliveBorn <= 0 && totalBorn > 0 ? 'Died' : 'nursing'),
      'location': rabbit.location ?? '',
      'cage': rabbit.cage ?? '',
      'breed': rabbit.breed,
      'sire': buckName.isNotEmpty ? buckName : (rabbit.lastBreedBuckId ?? ''),
      'dam': rabbit.name,
      'missedLitter': isMissed ? 1 : 0,
      'colorsProduced': colorsProduced,
      'patternsProduced': patternsProduced,
      'bucksProduced': bucksProduced,
      'doesProduced': doesProduced,
      'peanutsProduced': peanutsProduced,
      'kits': kitsJson,
      'notes': notes,
      'createdAt': DateTime.now().toIso8601String(),
      'updatedAt': DateTime.now().toIso8601String(),
    });

    if (!isMissed && settings.weaningAutoTask) {
      await insertTask({
        'id': 'task_wean_${DateTime.now().millisecondsSinceEpoch}',
        'rabbitId': doeId,
        'litterId': finalLitterId,
        'title': 'Wean Litter',
        'description': '$aliveBorn kits ready for weaning',
        'taskType': 'wean',
        'dueDate': weanDate.toIso8601String(),
        'completed': 0,
        'createdAt': DateTime.now().toIso8601String(),
      });
    }

    // Mark all pending kindle or nestbox tasks for this rabbit as complete
    await db.update(
      'tasks',
      {
        'completed': 1,
        'completedAt': DateTime.now().toIso8601String(),
      },
      where: 'rabbitId = ? AND taskType IN (?, ?) AND completed = ?',
      whereArgs: [doeId, 'kindle', 'nestbox', 0],
    );

    notifyDataChanged();
    print(
        '✅ Logged birth for $doeId: $aliveBorn alive out of $totalBorn (Litter ID: $finalLitterId)');
  }

  /// Generate next sequential litter ID (L-001, L-002, etc.)
  Future<String> _generateNextLitterId() async {
    final db = await database;
    final result = await db.rawQuery('''
      SELECT id FROM litters 
      WHERE id LIKE 'L-%' 
      ORDER BY id DESC 
      LIMIT 1
    ''');

    int nextNumber = 1;
    if (result.isNotEmpty) {
      final lastId = result.first['id'] as String;
      // Extract number from L-XXX format
      final numberPart = lastId.replaceAll(RegExp(r'[^0-9]'), '');
      if (numberPart.isNotEmpty) {
        nextNumber = int.parse(numberPart) + 1;
      }
    }

    return 'L-${nextNumber.toString().padLeft(3, '0')}';
  }

  /// Get next suggested litter ID for UI
  Future<String> getNextLitterId() async {
    return await _generateNextLitterId();
  }

  /// Get next sequential past litter ID (P-001, P-002, etc.)
  Future<String> getNextPastLitterId() async {
    final db = await database;
    final result = await db.rawQuery('''
      SELECT id FROM litters 
      WHERE id LIKE 'P-%' 
      ORDER BY id DESC 
      LIMIT 1
    ''');

    int nextNumber = 1;
    if (result.isNotEmpty) {
      final lastId = result.first['id'] as String;
      final numberPart = lastId.replaceAll(RegExp(r'[^0-9]'), '');
      if (numberPart.isNotEmpty) {
        nextNumber = int.parse(numberPart) + 1;
      }
    }

    return 'P-${nextNumber.toString().padLeft(3, '0')}';
  }

  Future<void> weanLitter(
      String doeId, int weanedCount, int restingDays) async {
    final db = await database;
    final restingEndDate = DateTime.now().add(Duration(days: restingDays));

    await db.update(
      'rabbits',
      {
        'status': RabbitStatus.resting.toString(),
        'currentLitterSize': 0,
        'updatedAt': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [doeId],
    );

    await insertTask({
      'id': 'task_rest_${DateTime.now().millisecondsSinceEpoch}',
      'rabbitId': doeId,
      'title': 'Ready for Breeding',
      'description': 'Resting period complete',
      'taskType': 'open_breeding',
      'dueDate': restingEndDate.toIso8601String(),
      'completed': 0,
      'createdAt': DateTime.now().toIso8601String(),
    });

    // Update active nursing litters for this doe to Weaned
    final allLitters = await getLitters();
    final activeLitters = allLitters.where((l) => l.doeId == doeId && l.status.toLowerCase() == 'nursing').toList();
    for (final litter in activeLitters) {
      final updatedKits = litter.kits.map((k) {
        if (!k.isArchived && k.status.toLowerCase() != 'dead' && k.status.toLowerCase() != 'died' && k.status.toLowerCase() != 'sold' && k.status.toLowerCase() != 'butchered') {
          return k.copyWith(status: 'Weaned');
        }
        return k;
      }).toList();

      final updatedLitter = litter.copyWith(
        status: 'Weaned',
        kits: updatedKits,
        weanDate: DateTime.now(),
      );
      await updateLitter(updatedLitter);
      await handleWeanFosteredKits(weanedLitter: updatedLitter);
    }

    // Mark all pending weaning tasks for this rabbit as complete
    await db.update(
      'tasks',
      {
        'completed': 1,
        'completedAt': DateTime.now().toIso8601String(),
      },
      where: 'rabbitId = ? AND taskType = ? AND completed = ?',
      whereArgs: [doeId, 'wean', 0],
    );

    print('✅ Weaned litter for $doeId: $weanedCount kits');
  }

  Future<void> markOpenForBreeding(String doeId) async {
    final db = await database;
    await db.update(
      'rabbits',
      {
        'status': RabbitStatus.open.toString(),
        'archiveDate': null,
        'archiveReason': null,
        'archiveNotes': null,
        'salePrice': null,
        'buyerInfo': null,
        'butcherYield': null,
        'butcherCost': null,
        'deathCause': null,
        'cullReason': null,
        'activeInRabbitry': 1,
        'lastBreedDate': null,
        'lastBreedBuckId': null,
        'palpationDate': null,
        'palpationResult': null,
        'dueDate': null,
        'kindleDate': null,
        'currentLitterSize': null,
        'weanDate': null,
        'fallOffs': null,
        'breedingNotes': null,
        'updatedAt': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [doeId],
    );
    print('✅ Marked $doeId as open for breeding');
  }

  // Cancel pregnancy and remove all associated breeding tasks
  Future<void> cancelPregnancy(String doeId) async {
    final db = await database;

    // Reset doe status to open
    await db.update(
      'rabbits',
      {
        'status': RabbitStatus.open.toString(),
        'lastBreedDate': null,
        'lastBreedBuckId': null,
        'palpationDate': null,
        'palpationResult': null,
        'dueDate': null,
        'kindleDate': null,
        'currentLitterSize': null,
        'weanDate': null,
        'fallOffs': null,
        'breedingNotes': null,
        'updatedAt': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [doeId],
    );

    // Delete all associated tasks for this rabbit (breeding-related)
    await db.delete(
      'tasks',
      where: 'rabbitId = ? AND taskType IN (?, ?, ?, ?, ?)',
      whereArgs: [
        doeId,
        'palpation',
        'nestbox',
        'kindle',
        'wean',
        'open_breeding'
      ],
    );

    print('✅ Cancelled pregnancy for $doeId and removed all associated tasks');
  }

  // ==================== QUARANTINE ====================

  Future<void> addToQuarantine(
    String rabbitId,
    String reason,
    int days,
    double? expense,
  ) async {
    final db = await database;
    final endDate = DateTime.now().add(Duration(days: days));

    final existing = await getRabbit(rabbitId);
    if (existing != null && existing.status != RabbitStatus.quarantine) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('pre_quarantine_status_$rabbitId', existing.status.toString());
    }

    await db.update(
      'rabbits',
      {
        'status': RabbitStatus.quarantine.toString(),
        'quarantineStartDate': DateTime.now().toIso8601String(),
        'quarantineEndDate': endDate.toIso8601String(),
        'quarantineReason': reason,
        'updatedAt': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [rabbitId],
    );

    if (expense != null && expense > 0) {
      await insertHealthRecord({
        'id': 'health_${DateTime.now().millisecondsSinceEpoch}',
        'rabbitId': rabbitId,
        'type': 'quarantine',
        'date': DateTime.now().toIso8601String(),
        'treatment': null,
        'cost': expense,
        'notes': reason,
        'active': 1,
        'createdAt': DateTime.now().toIso8601String(),
      });
    }

    await insertTask({
      'id': 'task_quar_${DateTime.now().millisecondsSinceEpoch}',
      'rabbitId': rabbitId,
      'title': 'End Quarantine',
      'description': 'Review and release from quarantine',
      'taskType': 'quarantine_end',
      'dueDate': endDate.toIso8601String(),
      'completed': 0,
      'createdAt': DateTime.now().toIso8601String(),
    });

    print('✅ Added $rabbitId to quarantine for $days days');
  }

  Future<void> endQuarantine(
      String rabbitId, RabbitStatus newStatus, String? newCage) async {
    final db = await database;
    final updates = <String, dynamic>{
      'status': newStatus.toString(),
      'activeInRabbitry': 1,
      'quarantineStartDate': null,
      'quarantineEndDate': null,
      'quarantineReason': null,
      'updatedAt': DateTime.now().toIso8601String(),
    };

    if (newCage != null && newCage.isNotEmpty) {
      updates['cage'] = newCage;
    }

    await db.update('rabbits', updates, where: 'id = ?', whereArgs: [rabbitId]);
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('pre_quarantine_status_$rabbitId');
    notifyDataChanged();
    print('✅ Ended quarantine for $rabbitId');
  }

  // Cancel quarantine-related tasks for a rabbit
  Future<void> cancelQuarantineTasks(String rabbitId) async {
    final db = await database;
    await db.update(
      'tasks',
      {
        'completed': 1,
        'completedAt': DateTime.now().toIso8601String(),
      },
      where: 'rabbitId = ? AND taskType = ? AND completed = ?',
      whereArgs: [rabbitId, 'quarantine_end', 0],
    );
    print('✅ Cancelled quarantine tasks for $rabbitId');
  }

  // ==================== ARCHIVE ====================

  Future<void> archiveRabbit(
    String rabbitId,
    ArchiveReason reason,
    String? notes,
    double? salePrice,
    String? buyerInfo,
    double? butcherYield,
    double? butcherCost,
    String? deathCause,
    String? cullReason, {
    DateTime? archiveDate,
  }) async {
    final db = await database;

    await db.update(
      'rabbits',
      {
        'status': RabbitStatus.archived.toString(),
        'archiveReason': reason.toString(),
        'archiveDate': (archiveDate ?? DateTime.now()).toIso8601String(),
        'archiveNotes': notes,
        'salePrice': salePrice,
        'buyerInfo': buyerInfo,
        'butcherYield': butcherYield,
        'butcherCost': butcherCost,
        'deathCause': deathCause,
        'cullReason': cullReason,
        'updatedAt': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [rabbitId],
    );

    // Cancel / complete any pending tasks for this rabbit
    await db.update(
      'tasks',
      {
        'completed': 1,
        'completedAt': (archiveDate ?? DateTime.now()).toIso8601String(),
      },
      where: 'rabbitId = ? AND completed = 0',
      whereArgs: [rabbitId],
    );

    notifyDataChanged();
    print('✅ Archived rabbit $rabbitId: $reason');
  }

  Future<void> restoreRabbit(String rabbitId) async {
    final db = await database;
    final r = await getRabbit(rabbitId);
    if (r == null) return;

    final hasBreedingCycle = r.lastBreedDate != null && (r.dueDate != null || r.kindleDate != null);
    final isNursing = (r.currentLitterSize != null && r.currentLitterSize! > 0) && r.weanDate != null;

    RabbitStatus targetStatus;
    if (r.type == RabbitType.buck) {
      targetStatus = RabbitStatus.active;
    } else if (hasBreedingCycle) {
      if (r.palpationResult == true) {
        targetStatus = RabbitStatus.pregnant;
      } else if (SettingsService.instance.palpationEnabled) {
        targetStatus = RabbitStatus.palpateDue;
      } else {
        targetStatus = RabbitStatus.pregnant;
      }
    } else if (isNursing) {
      targetStatus = RabbitStatus.nursing;
    } else {
      targetStatus = RabbitStatus.open;
    }

    final updateData = <String, dynamic>{
      'status': targetStatus.toString(),
      'archiveDate': null,
      'archiveReason': null,
      'archiveNotes': null,
      'salePrice': null,
      'buyerInfo': null,
      'butcherYield': null,
      'butcherCost': null,
      'deathCause': null,
      'cullReason': null,
      'activeInRabbitry': 1,
      'updatedAt': DateTime.now().toIso8601String(),
    };

    if (!hasBreedingCycle && !isNursing) {
      updateData['lastBreedDate'] = null;
      updateData['lastBreedBuckId'] = null;
      updateData['palpationDate'] = null;
      updateData['palpationResult'] = null;
      updateData['dueDate'] = null;
      updateData['kindleDate'] = null;
      updateData['currentLitterSize'] = null;
      updateData['weanDate'] = null;
    }

    await db.update(
      'rabbits',
      updateData,
      where: 'id = ?',
      whereArgs: [rabbitId],
    );

    // If restoring a bred doe, restore her tasks
    if (hasBreedingCycle) {
      final existingTasks = await db.query(
        'tasks',
        where: 'rabbitId = ? AND taskType IN (?, ?, ?)',
        whereArgs: [rabbitId, 'palpation', 'nestbox', 'kindle'],
      );

      if (existingTasks.isNotEmpty) {
        await db.update(
          'tasks',
          {
            'completed': 0,
            'completedAt': null,
          },
          where: 'rabbitId = ? AND taskType IN (?, ?, ?)',
          whereArgs: [rabbitId, 'palpation', 'nestbox', 'kindle'],
        );
      } else {
        final settings = SettingsService.instance;
        final dueDate = r.dueDate ?? r.kindleDate;
        if (dueDate != null) {
          final breedDate = r.lastBreedDate ?? dueDate.subtract(Duration(days: settings.gestationDays));
          final palpDate = breedDate.add(Duration(days: settings.palpationDays));
          final nestDate = dueDate.subtract(const Duration(days: 3));

          if (settings.palpationEnabled && settings.palpationAutoTask && (r.palpationResult != true)) {
            await insertTask({
              'id': 'task_palp_${DateTime.now().millisecondsSinceEpoch}',
              'rabbitId': rabbitId,
              'title': 'Palpation Check',
              'description': 'Pregnancy check',
              'taskType': 'palpation',
              'dueDate': palpDate.toIso8601String(),
              'completed': 0,
              'createdAt': DateTime.now().toIso8601String(),
            });
          }
          if (settings.nestBoxEnabled && settings.nestBoxAutoTask) {
            await insertTask({
              'id': 'task_nest_${DateTime.now().millisecondsSinceEpoch}',
              'rabbitId': rabbitId,
              'title': 'Add Nest Box',
              'description': 'Prepare for kindling',
              'taskType': 'nestbox',
              'dueDate': nestDate.toIso8601String(),
              'completed': 0,
              'createdAt': DateTime.now().toIso8601String(),
            });
          }
          if (settings.kindleAutoTask) {
            await insertTask({
              'id': 'task_kindle_${DateTime.now().millisecondsSinceEpoch + 1}',
              'rabbitId': rabbitId,
              'title': 'Expected Kindle',
              'description': 'Due date for birth',
              'taskType': 'kindle',
              'dueDate': dueDate.toIso8601String(),
              'completed': 0,
              'createdAt': DateTime.now().toIso8601String(),
            });
          }
        }
      }
    }

    notifyDataChanged();
    print('✅ Restored rabbit $rabbitId to active ($targetStatus)');
  }

  // ==================== GROWOUT ====================

  Future<void> promoteToBreeder(String rabbitId) async {
    final db = await database;
    await db.update(
      'rabbits',
      {
        'status': RabbitStatus.open.toString(),
        'maturityDate': null,
        'updatedAt': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [rabbitId],
    );
    print('✅ Promoted $rabbitId to breeder');
  }

  /// Promotes a kit from a litter to a full rabbit (active breeder)
  /// Creates a new rabbit entry and updates the kit status
  Future<Rabbit?> promoteKitToBreeder(
    Litter litter,
    Kit kit, {
    String? customName,
    String? customId,
    RabbitType? type,
    String? breed,
    String? location,
    String? cage,
    DateTime? dateOfBirth,
    String? color,
    double? weight,
    String? notes,
    RabbitStatus? status,
  }) async {
    // Generate a new rabbit ID
    final rabbitType =
        type ?? (kit.sex == 'M' ? RabbitType.buck : RabbitType.doe);
    final typePrefix = rabbitType == RabbitType.buck ? 'B' : 'D';
    final newRabbitId = customId ??
        '$typePrefix-${DateTime.now().millisecondsSinceEpoch.toString().substring(7)}';
    final rabbitName = customName ?? 'Kit ${kit.id}';

    // Create the new rabbit
    final savedPrefix = SettingsService.instance.rabbitryPrefix.trim();
    final newRabbit = Rabbit(
      id: newRabbitId,
      name: rabbitName,
      breederPrefix: savedPrefix.isNotEmpty ? savedPrefix.toUpperCase() : 'SBS',
      type: rabbitType,
      status: status ?? RabbitStatus.open, // Default to Active breeder if not specified
      breed: breed ?? litter.breed,
      location: location ?? litter.location,
      cage: cage ?? litter.cage,
      dateOfBirth: dateOfBirth ?? litter.dob,
      color: color ?? kit.color,
      weight: weight ?? kit.weight,
      sireId: litter.buckId,
      damId: litter.doeId,
      origin: 'Homebred',
      notes: notes ?? 'Promoted from litter ${litter.id}',
    );

    // Insert the new rabbit
    await insertRabbit(newRabbit);

    // Sync cage into barn row
    final cageVal = cage ?? litter.cage;
    final locVal = location ?? litter.location;
    if (locVal.isNotEmpty && cageVal.isNotEmpty) {
      await syncCageToBarn(locVal, cageVal);
    }

    // Update the kit status to 'Promoted'
    final updatedKits = litter.kits.map((k) {
      if (k.id == kit.id) {
        return k.copyWith(status: 'Promoted');
      }
      return k;
    }).toList();

    final updatedLitter = litter.copyWith(kits: updatedKits);
    await updateLitter(updatedLitter);

    print(
        '✅ Promoted kit ${kit.id} from litter ${litter.id} to breeder $newRabbitId');
    return newRabbit;
  }

  // ==================== MOVE CAGE ====================

  /// Ensures a cage exists in the barn row. If the row has the given location
  /// name and the cage isn't already in its cages list, it gets added.
  Future<void> syncCageToBarn(String location, String cage) async {
    if (location.isEmpty || cage.isEmpty) return;
    final barnsData = await getAllBarns();
    for (var barnMap in barnsData) {
      List<dynamic> rows = [];
      final rowsRaw = barnMap['rows'];
      if (rowsRaw is String && rowsRaw.isNotEmpty) {
        try {
          rows = jsonDecode(rowsRaw) as List<dynamic>;
        } catch (_) {}
      }
      bool updated = false;
      for (var row in rows) {
        if (row is Map && row['name'] == location) {
          final cages = List<String>.from(row['cages'] ?? []);
          if (!cages.contains(cage)) {
            cages.add(cage);
            row['cages'] = cages;
            updated = true;
          }
        }
      }
      if (updated) {
        final db = await database;
        await db.update(
          'barns',
          {'rows': jsonEncode(rows)},
          where: 'id = ?',
          whereArgs: [barnMap['id']],
        );
        print(
            '✅ Synced cage "$cage" into barn "${barnMap['name']}" → row "$location"');
      }
    }
  }

  Future<void> moveCage(
      String rabbitId, String newLocation, String newCage) async {
    final db = await database;
    await db.update(
      'rabbits',
      {
        'location': newLocation,
        'cage': newCage,
        'updatedAt': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [rabbitId],
    );
    // Sync cage into barn row
    await syncCageToBarn(newLocation, newCage);
    print('✅ Moved $rabbitId to $newLocation - $newCage');
  }

  // Update litter location by doe ID (for moving litter after weaning)
  Future<void> updateLitterLocation(
      String doeId, String location, String cage) async {
    final db = await database;
    await db.update(
      'litters',
      {
        'location': location,
        'cage': cage,
        'updatedAt': DateTime.now().toIso8601String(),
      },
      where: 'doeId = ? AND status = ?',
      whereArgs: [doeId, 'nursing'],
    );
    // Sync cage into barn row
    await syncCageToBarn(location, cage);
    print('✅ Updated litter location for $doeId to $location - $cage');
  }

  // ==================== LITTER CRUD ====================

  Future<void> insertLitter(Map<String, dynamic> litter) async {
    final db = await database;
    await db.insert('litters', litter,
        conflictAlgorithm: ConflictAlgorithm.replace);
    print('✅ Inserted litter: ${litter['id']}');
  }

  Future<Litter> _resolveLitterPhotos(Litter litter) async {
    final List<Kit> resolvedKits = [];
    for (final kit in litter.kits) {
      if (kit.imagePath != null && kit.imagePath!.isNotEmpty) {
        final resolved = await _fixPhotoPath(kit.imagePath);
        resolvedKits.add(kit.copyWith(imagePath: resolved));
      } else {
        resolvedKits.add(kit);
      }
    }
    return litter.copyWith(kits: resolvedKits);
  }

  // ✅ NEW: Get all litters as Litter objects
  // Replace the getLitters() method at line 770 with this:

  Future<List<Litter>> getLitters() async {
    try {
      final db = await database;

      // Run migration first
      await _migrateLittersTable(db);

      final result = await db.query(
        'litters',
        orderBy: 'breedDate DESC',
      );

      if (result.isEmpty) {
        print('📦 No litters in database');
        return [];
      }

      print('📦 Found ${result.length} litters in database');

      final litters = <Litter>[];
      for (var map in result) {
        try {
          final litter = Litter.fromMap(map);
          final ageDays = DateTime.now().difference(litter.dob).inDays;
          Litter cleanedLitter = litter;

          // If the litter is >= 49 days old (7 weeks old), automatically transition nursing kits and litter to 'Weaned'
          if (ageDays >= 49 && (litter.weanDate == null || litter.weanDate!.isBefore(DateTime.now())) && (litter.status.toLowerCase() == 'nursing' || litter.kits.any((k) => k.status.toLowerCase() == 'nursing' || k.status.isEmpty || k.status.toLowerCase() == 'active'))) {
            final weanedKits = litter.kits.map((k) {
              final st = k.status.toLowerCase().trim();
              if (st == 'nursing' || st.isEmpty || st == 'active') {
                return k.copyWith(status: 'Weaned');
              }
              return k;
            }).toList();
            cleanedLitter = litter.copyWith(
              status: (litter.status.toLowerCase() == 'nursing' || litter.status.isEmpty) ? 'Weaned' : litter.status,
              kits: weanedKits,
            );
            db.update('litters', cleanedLitter.toMap(), where: 'id = ?', whereArgs: [cleanedLitter.id]).ignore();
          }

          // Auto-heal archived litters where kits were incorrectly marked 'Cull' instead of 'Archived'
          if (litter.status.toLowerCase() == 'archived' || litter.status.toLowerCase() == 'history_only') {
            if (litter.kits.any((k) => k.status.toLowerCase() == 'cull' || k.status.toLowerCase() == 'culled')) {
              final healedKits = litter.kits.map((k) {
                final st = k.status.toLowerCase().trim();
                if (st == 'cull' || st == 'culled') {
                  return k.copyWith(status: 'Archived');
                }
                return k;
              }).toList();
              final aliveCount = healedKits.where((k) {
                final s = k.status.toLowerCase().trim();
                return s != 'dead' && s != 'died' && s != 'deceased';
              }).length;
              cleanedLitter = cleanedLitter.copyWith(
                kits: healedKits,
                aliveKits: (litter.aliveKits != null && litter.aliveKits! > 0) ? litter.aliveKits : aliveCount,
              );
              db.update('litters', {
                'kits': jsonEncode(healedKits.map((k) => k.toMap()).toList()),
                'currentAlive': aliveCount,
                'aliveBorn': (litter.aliveKits != null && litter.aliveKits! > 0) ? litter.aliveKits : aliveCount,
                'updatedAt': DateTime.now().toIso8601String(),
              }, where: 'id = ?', whereArgs: [litter.id]).ignore();
            }
          }

          litters.add(await _resolveLitterPhotos(cleanedLitter));
        } catch (e) {
          print('  ❌ Error parsing litter ${map['id']}: $e');
        }
      }

      // Auto-heal weaned litters with fostered kits:
      // Fostered kits must be returned to Actual Mom as Weaned, and Foster Mom should have only her kits.
      final weanedLittersWithFoster = litters.where((l) =>
        (l.status.toLowerCase() == 'weaned' || (l.weanDate != null && l.weanDate!.isBefore(DateTime.now()))) &&
        l.kits.any((k) => k.id.startsWith('foster_') || (k.details != null && k.details!.toLowerCase().contains('fostered from')))
      ).toList();

      for (final fLitter in weanedLittersWithFoster) {
        handleWeanFosteredKits(weanedLitter: fLitter).ignore();
      }

      return litters;
    } catch (e, stackTrace) {
      print('❌ Error getting litters: $e');
      print('Stack trace: $stackTrace');
      return [];
    }
  }

  Future<List<Map<String, dynamic>>> getAllLitters() async {
    final db = await database;
    return await db.query('litters', orderBy: 'breedDate DESC');
  }

  Future<List<Map<String, dynamic>>> getLittersByDoe(String doeId) async {
    final db = await database;
    return await db.query(
      'litters',
      where: 'doeId = ?',
      whereArgs: [doeId],
      orderBy: 'breedDate DESC',
    );
  }

  // ✅ NEW: Get single litter
  Future<Litter?> getLitter(String litterId) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'litters',
      where: 'id = ?',
      whereArgs: [litterId],
    );
    if (maps.isEmpty) return null;
    final l = Litter.fromMap(maps.first);
    return await _resolveLitterPhotos(l);
  }

  // ✅ NEW: Update litter

  Future<void> updateLitter(Litter litter) async {
    try {
      final db = await database;

      // Run migration first to ensure columns exist
      await _migrateLittersTable(db);

      final existingLitters = await db.query(
        'litters',
        where: 'id = ?',
        whereArgs: [litter.id],
      );

      // Encode kits to JSON string (ensuring unique non-empty IDs without dropping kits)
      String kitsJson = '[]';
      try {
        final seenKitIds = <String>{};
        final uniqueKits = <Kit>[];
        int kitIndex = 1;
        for (final k in litter.kits) {
          String kId = k.id.trim();
          if (kId.isEmpty || seenKitIds.contains(kId)) {
            while (seenKitIds.contains('K-$kitIndex') || seenKitIds.contains('$kitIndex')) {
              kitIndex++;
            }
            kId = 'K-$kitIndex';
            seenKitIds.add(kId);
            uniqueKits.add(k.copyWith(id: kId));
          } else {
            seenKitIds.add(kId);
            uniqueKits.add(k);
          }
          kitIndex++;
        }
        kitsJson = jsonEncode(uniqueKits.map((k) => k.toMap()).toList());
      } catch (e) {
        print('❌ Error encoding kits: $e');
      }

      final litterData = {
        'id': litter.id,
        'doeId': litter.doeId,
        'doeName': litter.doeName,
        'buckId': litter.buckId ?? '',
        'buckName': litter.buckName ?? '',
        'breedDate': litter.breedDate.toIso8601String(),
        'dueDate': litter.dueDate?.toIso8601String(),
        'kindleDate': litter.kindleDate?.toIso8601String(),
        'totalBorn': litter.totalKits,
        'aliveBorn': litter.aliveKits,
        'deadBorn': litter.deadKits,
        'currentAlive': litter.kits.where((k) => !k.isArchived && k.status.toLowerCase() != 'dead' && k.status.toLowerCase() != 'died').length,
        'weanDate': litter.weanDate?.toIso8601String(),
        'notes': litter.notes,
        'updatedAt': DateTime.now().toIso8601String(),
        'dob': litter.dob.toIso8601String(),
        'location': litter.location,
        'cage': litter.cage,
        'breed': litter.breed,
        'status': litter.status,
        'sire': litter.sire,
        'dam': litter.dam,
        'missedLitter': litter.missedLitter == true ? 1 : 0,
        'colorsProduced': litter.colorsProduced,
        'patternsProduced': litter.patternsProduced,
        'bucksProduced': litter.bucksProduced,
        'doesProduced': litter.doesProduced,
        'peanutsProduced': litter.peanutsProduced,
        'kits': kitsJson,
      };

      if (existingLitters.isEmpty) {
        litterData['createdAt'] = DateTime.now().toIso8601String();
        await db.insert('litters', litterData);
        print(
            '✅ Inserted litter: ${litter.id} with ${litter.kits.length} kits');
      } else {
        await db.update(
          'litters',
          litterData,
          where: 'id = ?',
          whereArgs: [litter.id],
        );
        print('✅ Updated litter: ${litter.id} with ${litter.kits.length} kits');
      }
      if (litter.doeId.isNotEmpty) {
        if (litter.missedLitter == true) {
          await _resetDoeAfterMissedLitter(litter.doeId, litter.breedDate);
        }
        await checkAndUpdateDoeStatusIfLitterEmpty(litter.doeId);
      }
      notifyDataChanged();
    } catch (e, stackTrace) {
      print('❌ Error updating litter: $e');
      print('Stack trace: $stackTrace');
      rethrow;
    }
  }

  /// Scans all does and syncs their status accurately:
  /// - If doe has active nursing kits in nursery -> Nursing
  /// - If doe was marked nursing but has no active nursing kits -> Open
  Future<void> syncAllNursingDoes() async {
    try {
      final db = await database;
      final does = await db.query(
        'rabbits',
        where: "type = 'RabbitType.doe'",
      );
      final litters = await getLitters();

      for (final doe in does) {
        final doeId = doe['id'] as String?;
        if (doeId == null || doeId.isEmpty) continue;

        final currentStatus = doe['status']?.toString().toLowerCase() ?? '';
        if (currentStatus.contains('archived') || currentStatus.contains('quarantine')) continue;

        // Check if doe has any active nursing litter in nursery
        final doeLitters = litters.where((l) =>
          l.doeId == doeId &&
          l.missedLitter != true &&
          l.status.toLowerCase() != 'archived' &&
          l.status.toLowerCase() != 'history_only' &&
          l.status.toLowerCase() != 'deleted_archive' &&
          l.status.toLowerCase() != 'weaned' &&
          l.status.toLowerCase() != 'missed' &&
          l.status.toLowerCase() != 'not taken' &&
          l.status.toLowerCase() != 'died' &&
          l.status.toLowerCase() != 'dead'
        ).toList();

        bool hasActiveNursingKits = false;
        for (final litter in doeLitters) {
          final activeKits = litter.kits.where((k) {
            final s = k.status.toLowerCase().trim();
            return s != 'dead' &&
                s != 'died' &&
                s != 'deceased' &&
                s != 'fostered' &&
                s != 'archived' &&
                s != 'sold' &&
                s != 'butchered' &&
                s != 'cull';
          }).toList();

          final int aliveCount = litter.aliveKits ?? 0;
          if (litter.kits.isNotEmpty) {
            if (activeKits.isNotEmpty) {
              hasActiveNursingKits = true;
              break;
            }
          } else if (aliveCount > 0) {
            hasActiveNursingKits = true;
            break;
          }
        }

        if (hasActiveNursingKits) {
          final doeMap = await db.query('rabbits', where: 'id = ?', whereArgs: [doeId]);
          bool isBred = false;
          if (doeMap.isNotEmpty) {
            final dueDateStr = doeMap.first['dueDate'] as String?;
            final dueDate = dueDateStr != null ? DateTime.tryParse(dueDateStr) : null;
            final lastBreedStr = doeMap.first['lastBreedDate'] as String?;
            final lastBreed = lastBreedStr != null ? DateTime.tryParse(lastBreedStr) : null;
            final now = DateTime.now();
            final today = DateTime(now.year, now.month, now.day);
            isBred = dueDate != null &&
                !today.isAfter(DateTime(dueDate.year, dueDate.month, dueDate.day).add(const Duration(days: 5))) &&
                (lastBreed == null || today.difference(lastBreed).inDays <= 38);
          }

          if (isBred) {
            // Doe is nursing previous kits BUT has already been rebred for an upcoming litter!
            // Do NOT overwrite her status to nursing; ensure her reproductive status remains pregnant/palpateDue,
            // and clear any stale kindleDate from the rabbits row.
            final settings = SettingsService.instance;
            final statusToSet = settings.palpationEnabled
                ? RabbitStatus.palpateDue.toString()
                : RabbitStatus.pregnant.toString();
            await db.update(
              'rabbits',
              {
                if (!currentStatus.contains('pregnant') && !currentStatus.contains('palpateDue'))
                  'status': statusToSet,
                'kindleDate': null,
                'updatedAt': DateTime.now().toIso8601String(),
              },
              where: 'id = ?',
              whereArgs: [doeId],
            );
            continue;
          }

          if (!currentStatus.contains('nursing')) {
            await db.update(
              'rabbits',
              {
                'status': RabbitStatus.nursing.toString(),
                'updatedAt': DateTime.now().toIso8601String(),
              },
              where: 'id = ?',
              whereArgs: [doeId],
            );
          }
        } else if (currentStatus.contains('nursing')) {
          final doeMap = await db.query('rabbits', where: 'id = ?', whereArgs: [doeId]);
          if (doeMap.isNotEmpty) {
            final dueDateStr = doeMap.first['dueDate'] as String?;
            final dueDate = dueDateStr != null ? DateTime.tryParse(dueDateStr) : null;
            final lastBreedStr = doeMap.first['lastBreedDate'] as String?;
            final lastBreed = lastBreedStr != null ? DateTime.tryParse(lastBreedStr) : null;
            final isBred = dueDate != null && !DateTime.now().isAfter(dueDate) && (lastBreed == null || DateTime.now().difference(lastBreed).inDays <= 35);
            if (isBred) {
              await db.update(
                'rabbits',
                {
                  'status': RabbitStatus.pregnant.toString(),
                  'currentLitterSize': 0,
                  'weanDate': null,
                  'updatedAt': DateTime.now().toIso8601String(),
                },
                where: 'id = ?',
                whereArgs: [doeId],
              );
              continue;
            }
          }
          await db.update(
            'rabbits',
            {
              'status': RabbitStatus.open.toString(),
              'currentLitterSize': 0,
              'weanDate': null,
              'updatedAt': DateTime.now().toIso8601String(),
            },
            where: 'id = ?',
            whereArgs: [doeId],
          );
        }
      }
    } catch (e) {
      print('⚠️ Error in syncAllNursingDoes: $e');
    }
  }

  Future<void> deleteLitter(String id) async {
    try {
      final db = await database;
      final maps = await db.query('litters', where: 'id = ?', whereArgs: [id]);
      String? doeId;
      if (maps.isNotEmpty) {
        doeId = maps.first['doeId'] as String?;
      }
      await db.delete('litters', where: 'id = ?', whereArgs: [id]);
      try {
        await db.delete('tasks', where: 'litterId = ?', whereArgs: [id]);
      } catch (_) {}
      if (doeId != null && doeId.isNotEmpty) {
        await checkAndUpdateDoeStatusIfLitterEmpty(doeId);
      }
      notifyDataChanged();
      print('🗑️ Deleted litter: $id');
    } catch (e) {
      print('❌ Error deleting litter: $e');
      rethrow;
    }
  }

  Future<void> clearAllLitters() async {
    final db = await database;
    await db.delete('litters');
    print('🗑️ Cleared all litters from database');
  }

  Future<void> factoryReset() async {
    final db = await database;
    await db.delete('rabbits');
    await db.delete('litters');
    await db.delete('tasks');
    await db.delete('transactions');
    await db.delete('barns');
    await db.delete('breeds');
    await db.delete('health_records');
    await db.delete('weight_records');
    await db.delete('schedules');
    try {
      await db.delete('scheduled_tasks');
    } catch (_) {}
    try {
      await db.delete('task_directory');
    } catch (_) {}
    try {
      await db.delete('documents');
    } catch (_) {}
    print('🗑️ Factory reset: all data cleared');
  }

  // ✅ NEW: Update specific kit in litter
  Future<void> updateKit(String litterId, Kit kit) async {
    final db = await database;

    // Get current litter
    final litter = await getLitter(litterId);
    if (litter == null) return;

    // Update the kit in the kits list
    final updatedKits = litter.kits.map((k) {
      if (k.id == kit.id) {
        return kit;
      }
      return k;
    }).toList();

    // Save back to database
    final updatedLitter = litter.copyWith(kits: updatedKits);

    // Check if all kits are now dead or fostered
    final allKitsDeadOrFostered = updatedKits.every((k) {
      final s = k.status.toLowerCase();
      return s == 'dead' || s == 'died' || s == 'deceased' || s == 'fostered';
    });

    if (allKitsDeadOrFostered) {
      final db = await database;
      // If all kits are dead/fostered, mark doe as open and clear breeding dates
      await db.update(
        'rabbits',
        {
          'status': RabbitStatus.open.toString(),
          'kindleDate': null,
          'weanDate': null,
          'dueDate': null,
          'lastBreedDate': null,
          'lastBreedBuckId': null,
          'currentLitterSize': 0,
          'updatedAt': DateTime.now().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [litter.doeId],
      );

      // Also archive the litter
      await updateLitter(updatedLitter.copyWith(status: 'archived'));
    } else {
      await updateLitter(updatedLitter);
    }

    // Synchronize updates with counterpart foster kit if this kit is fostered
    await syncFosterKitEdit(litterId, kit);

    print(
        '✅ Updated kit ${kit.id} in litter $litterId ${allKitsDeadOrFostered ? '(All kits dead/fostered, doe reset to Open)' : ''}');
  }

  /// Checks if a doe has any remaining active (non-dead, non-fostered) nursing kits.
  /// If all kits are dead or fostered across her active litters, changes the doe's status to OPEN.
  /// When a litter is marked "Missed", the doe's current breeding did not
  /// take: clear the Bred/Pregnant state so she shows under OPEN in the Herd.
  /// Skipped when she has since been rebred (different breed date).
  Future<void> _resetDoeAfterMissedLitter(String doeId, DateTime? litterBreedDate) async {
    final db = await database;
    final rows = await db.query('rabbits', where: 'id = ?', whereArgs: [doeId]);
    if (rows.isEmpty) return;
    final status = (rows.first['status'] as String? ?? '').toLowerCase();
    if (status.contains('quarantine') || status.contains('archived')) return;
    final isBredState = status.contains('pregnant') ||
        status.contains('palpatedue') ||
        status.contains('nursing');
    final dueStr = rows.first['dueDate'] as String?;
    if (!isBredState && dueStr == null) return;

    final lastBreed = DateTime.tryParse((rows.first['lastBreedDate'] as String?) ?? '');
    if (lastBreed != null && litterBreedDate != null) {
      final sameDay = lastBreed.year == litterBreedDate.year &&
          lastBreed.month == litterBreedDate.month &&
          lastBreed.day == litterBreedDate.day;
      if (!sameDay) return; // doe was rebred since; leave her state alone
    }

    // A doe still nursing another live litter stays Nursing (handled by sync)
    await db.update(
      'rabbits',
      {
        'status': RabbitStatus.open.toString(),
        'dueDate': null,
        'kindleDate': null,
        'lastBreedDate': null,
        'lastBreedBuckId': null,
        'currentLitterSize': 0,
        'weanDate': null,
        'updatedAt': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [doeId],
    );
  }

  Future<void> checkAndUpdateDoeStatusIfLitterEmpty(String doeId) async {
    try {
      if (doeId.trim().isEmpty) return;
      final db = await database;
      final doeMap = await db.query('rabbits', where: 'id = ?', whereArgs: [doeId]);
      if (doeMap.isEmpty) return;
      final currentDoeStatus = (doeMap.first['status'] as String? ?? '').toLowerCase();
      // If the doe is quarantine, archived, pregnant, palpateDue, or resting, do not reset her status
      if (currentDoeStatus.contains('quarantine') ||
          currentDoeStatus.contains('archived') ||
          currentDoeStatus.contains('pregnant') ||
          currentDoeStatus.contains('palpatedue') ||
          currentDoeStatus.contains('resting')) {
        return;
      }

      final litters = await getLitters();
      final doeLitters = litters.where((l) {
        final st = l.status.toLowerCase();
        return l.doeId == doeId &&
            st != 'archived' &&
            st != 'weaned' &&
            st != 'not taken' &&
            st != 'history_only' &&
            st != 'deleted_archive' &&
            st != 'sold';
      }).toList();

      bool hasActiveNursingKits = false;
      for (final litter in doeLitters) {
        final activeKits = litter.kits.where((k) {
          final s = k.status.toLowerCase().trim();
          final bool isFosteredOut = s == 'fostered' ||
              (k.details != null && k.details!.toLowerCase().contains('fostered to'));
          return s != 'dead' &&
              s != 'died' &&
              s != 'deceased' &&
              !isFosteredOut &&
              s != 'archived' &&
              s != 'sold' &&
              s != 'butchered' &&
              s != 'cull' &&
              s != 'culled';
        }).toList();

        final int aliveCount = litter.aliveKits ?? 0;

        if (litter.kits.isNotEmpty) {
          if (activeKits.isNotEmpty) {
            hasActiveNursingKits = true;
            break;
          }
        } else {
          // No individual kit items, rely on numeric alive count
          if (aliveCount > 0 && litter.status.toLowerCase() != 'fostered') {
            hasActiveNursingKits = true;
            break;
          }
        }
      }

      if (!hasActiveNursingKits) {
        // Doe has NO active nursing kits remaining in her own cage -> Doe status becomes OPEN (ready for breeding)
        final lastBreedStr = doeMap.first['lastBreedDate'] as String?;
        final lastBreed = lastBreedStr != null ? DateTime.tryParse(lastBreedStr) : null;
        final dueDateStr = doeMap.first['dueDate'] as String?;
        final dueDate = dueDateStr != null ? DateTime.tryParse(dueDateStr) : null;

        DateTime? latestKindle;
        for (final l in litters.where((l) => l.doeId == doeId)) {
          final kDate = l.kindleDate ?? l.dob;
          if (latestKindle == null || (kDate != null && kDate.isAfter(latestKindle))) {
            latestKindle = kDate;
          }
        }

        final bool isNewlyBred = (dueDate != null && (lastBreed == null || DateTime.now().difference(lastBreed).inDays <= 35)) ||
                                (lastBreed != null &&
                                (latestKindle == null || lastBreed.isAfter(latestKindle)) &&
                                dueDate != null &&
                                DateTime.now().difference(lastBreed).inDays <= 35);

        final newStatus = isNewlyBred ? RabbitStatus.pregnant.toString() : RabbitStatus.open.toString();

        await db.update(
          'rabbits',
          {
            'status': newStatus,
            'kindleDate': null,
            'weanDate': null,
            'currentLitterSize': 0,
            if (!isNewlyBred) 'dueDate': null,
            if (!isNewlyBred) 'palpationDate': null,
            'updatedAt': DateTime.now().toIso8601String(),
          },
          where: 'id = ?',
          whereArgs: [doeId],
        );

        // Only mark litters as 'Died' if all kits are explicitly deceased
        for (final litter in doeLitters) {
          final lSt = litter.status.toLowerCase();
          if (lSt == 'history_only' || lSt == 'deleted_archive' || lSt == 'fostered' || lSt == 'archived') continue;

          final allDied = litter.kits.isNotEmpty && litter.kits.every((k) {
            final s = k.status.toLowerCase();
            return s == 'dead' || s == 'died' || s == 'deceased';
          });

          if (allDied) {
            await db.update(
              'litters',
              {
                'currentAlive': 0,
                'aliveBorn': 0,
                'status': 'Died',
                'updatedAt': DateTime.now().toIso8601String(),
              },
              where: 'id = ?',
              whereArgs: [litter.id],
            );
          }
        }

        print('🐰 Doe $doeId status updated to $newStatus (Doe ready for breeding).');
        notifyDataChanged();
      }
    } catch (e) {
      print('⚠️ Error in checkAndUpdateDoeStatusIfLitterEmpty: $e');
    }
  }

  /// Synchronizes edits (name, sex, color, weight, notes/details, imagePath)
  /// between a fostered kit in the surrogate doe's litter and its counterpart
  /// in the biological mother's litter.
  Future<void> syncFosterKitEdit(String litterId, Kit updatedKit) async {
    try {
      final allLitters = await getLitters();
      final currentLitter = allLitters.where((l) => l.id == litterId).firstOrNull;
      if (currentLitter == null) return;

      final detailsText = updatedKit.details ?? '';
      final bool isCurrentSurrogate = updatedKit.id.startsWith('foster_') ||
          updatedKit.id.startsWith('F-') ||
          detailsText.toLowerCase().contains('fostered from');
      bool isCurrentBiological = updatedKit.status.toLowerCase() == 'fostered' ||
          detailsText.toLowerCase().contains('fostered to');

      // Also check if any other litter in database has a kit fostered from this kit in this litter
      if (!isCurrentSurrogate && !isCurrentBiological) {
        final hasFosterCounterpart = allLitters.any((l) =>
          l.id != currentLitter.id &&
          l.kits.any((k) =>
            k.id.toLowerCase() == 'foster_${currentLitter.id.toLowerCase()}_${updatedKit.id.toLowerCase()}' ||
            (k.id.toLowerCase().startsWith('foster_${currentLitter.id.toLowerCase()}_') &&
             k.id.replaceAll(RegExp(r'[^0-9]'), '') == updatedKit.id.replaceAll(RegExp(r'[^0-9]'), '')) ||
            (k.details != null &&
             k.details!.toLowerCase().contains('fostered from') &&
             (k.details!.toLowerCase().contains(currentLitter.doeName.toLowerCase()) ||
              k.details!.toLowerCase().contains(currentLitter.id.toLowerCase())))
          )
        );
        if (hasFosterCounterpart) {
          isCurrentBiological = true;
        }
      }

      if (!isCurrentSurrogate && !isCurrentBiological) return;

      // Extract pure user notes excluding any foster direction tags
      String extractUserNote(String raw) {
        return raw
            .replaceAll(RegExp(r'Fostered (from|to) [^\n•]+', caseSensitive: false), '')
            .replaceAll(RegExp(r'^[•\s\-\:]+|[•\s\-\:]+$'), '')
            .trim();
      }

      final userNote = extractUserNote(detailsText);

      bool kitIdsMatch(String id1, String id2, [String? sourceLitterId]) {
        final clean1 = id1.trim().toLowerCase();
        final clean2 = id2.trim().toLowerCase();
        if (clean1 == clean2) return true;

        String stripFoster(String id) {
          if (id.startsWith('foster_')) {
            final parts = id.split('_');
            if (parts.length >= 3) {
              return parts.sublist(2).join('_').toLowerCase();
            }
            return id.replaceFirst('foster_', '').toLowerCase();
          }
          return id.toLowerCase();
        }

        final s1 = stripFoster(clean1);
        final s2 = stripFoster(clean2);
        if (s1 == s2) return true;

        final num1 = s1.replaceAll(RegExp(r'[^0-9]'), '');
        final num2 = s2.replaceAll(RegExp(r'[^0-9]'), '');
        if (num1.isNotEmpty && num2.isNotEmpty && num1 == num2) {
          return true;
        }
        return false;
      }

      if (isCurrentSurrogate) {
        // Kit being edited is in surrogate litter -> find biological mother's litter
        Litter? birthLitter;
        if (updatedKit.id.startsWith('foster_')) {
          final parts = updatedKit.id.split('_');
          if (parts.length >= 3) {
            final birthLitterId = parts[1];
            birthLitter = allLitters.where((l) => l.id == birthLitterId && l.id != currentLitter.id).firstOrNull;
          }
        }

        if (birthLitter == null) {
          final matchFrom = RegExp(r'Fostered from ([^\n•\[]+)', caseSensitive: false).firstMatch(detailsText);
          if (matchFrom != null) {
            final origName = matchFrom.group(1)?.trim().toLowerCase() ?? '';
            if (origName.isNotEmpty) {
              birthLitter = allLitters.where((l) =>
                l.id != currentLitter.id &&
                (l.id.toLowerCase() == origName ||
                 l.doeName.toLowerCase() == origName ||
                 l.dam.toLowerCase() == origName ||
                 l.doeName.toLowerCase().contains(origName) ||
                 origName.contains(l.doeName.toLowerCase()))
              ).firstOrNull;
            }
          }
        }

        if (birthLitter == null) {
          birthLitter = allLitters.where((l) =>
            l.id != currentLitter.id &&
            l.kits.any((k) => kitIdsMatch(k.id, updatedKit.id, l.id))
          ).firstOrNull;
        }

        birthLitter ??= allLitters.where((l) =>
          l.id != currentLitter.id &&
          l.kits.any((k) => k.status.toLowerCase() == 'fostered')
        ).firstOrNull;

        if (birthLitter != null) {
          final fosterDoeName = currentLitter.doeName.isNotEmpty ? currentLitter.doeName : currentLitter.dam;
          final birthDetails = userNote.isNotEmpty
              ? 'Fostered to $fosterDoeName • $userNote'
              : 'Fostered to $fosterDoeName';

          int targetKitIndex = birthLitter.kits.indexWhere((k) => kitIdsMatch(k.id, updatedKit.id, birthLitter!.id));
          if (targetKitIndex == -1) {
            final fosteredKits = birthLitter.kits.where((k) => k.status.toLowerCase() == 'fostered').toList();
            if (fosteredKits.length == 1) {
              targetKitIndex = birthLitter.kits.indexOf(fosteredKits.first);
            }
          }

          if (targetKitIndex != -1) {
            final oldKit = birthLitter.kits[targetKitIndex];
            final updatedBirthKits = List<Kit>.from(birthLitter.kits);
            updatedBirthKits[targetKitIndex] = oldKit.copyWith(
              name: updatedKit.name,
              sex: updatedKit.sex,
              color: updatedKit.color,
              weight: updatedKit.weight,
              imagePath: updatedKit.imagePath,
              details: birthDetails,
            );
            await updateLitter(birthLitter.copyWith(kits: updatedBirthKits));
          }
        }
      } else if (isCurrentBiological) {
        // Kit being edited is in biological mother's litter -> find surrogate mother's litter
        Litter? surrogateLitter;

        // Strategy 1: Check for exact foster ID: foster_<currentLitter.id>_<updatedKit.id>
        final expectedFosterId = 'foster_${currentLitter.id}_${updatedKit.id}'.toLowerCase();
        surrogateLitter = allLitters.where((l) =>
          l.id != currentLitter.id &&
          l.kits.any((k) => k.id.trim().toLowerCase() == expectedFosterId)
        ).firstOrNull;

        // Strategy 2: Check by target doe name in details (Fostered to <name>)
        if (surrogateLitter == null) {
          final matchTo = RegExp(r'Fostered to ([^\n•\[]+)', caseSensitive: false).firstMatch(detailsText);
          if (matchTo != null) {
            final targetName = matchTo.group(1)?.trim().toLowerCase() ?? '';
            if (targetName.isNotEmpty) {
              surrogateLitter = allLitters.where((l) =>
                l.id != currentLitter.id &&
                (l.id.toLowerCase() == targetName ||
                 l.doeName.toLowerCase() == targetName ||
                 l.dam.toLowerCase() == targetName ||
                 l.doeName.toLowerCase().contains(targetName) ||
                 targetName.contains(l.doeName.toLowerCase())) &&
                l.kits.any((k) =>
                  k.id.startsWith('foster_') ||
                  k.id.startsWith('F-') ||
                  (k.details != null && k.details!.toLowerCase().contains('fostered from'))
                )
              ).firstOrNull;
            }
          }
        }

        if (surrogateLitter == null) {
          final birthDamName = currentLitter.doeName.isNotEmpty ? currentLitter.doeName : currentLitter.dam;
          surrogateLitter = allLitters.where((l) =>
            l.id != currentLitter.id &&
            l.kits.any((k) =>
              (k.id.startsWith('foster_') || k.id.startsWith('F-')) &&
              k.details != null &&
              k.details!.toLowerCase().contains('fostered from') &&
              (birthDamName.isEmpty ||
               k.details!.toLowerCase().contains(birthDamName.toLowerCase()) ||
               k.details!.toLowerCase().contains(currentLitter.id.toLowerCase()))
            )
          ).firstOrNull;
        }

        if (surrogateLitter != null) {
          final birthDamName = currentLitter.doeName.isNotEmpty ? currentLitter.doeName : currentLitter.dam;
          final surrogateDetails = userNote.isNotEmpty
              ? 'Fostered from $birthDamName • $userNote'
              : 'Fostered from $birthDamName';

          final targetNum = updatedKit.id.replaceAll(RegExp(r'[^0-9]'), '');

          // IMPORTANT: Only match kits in surrogate litter that are ACTUALLY FOSTERED-IN!
          int targetKitIndex = surrogateLitter.kits.indexWhere((k) {
            final isFosteredIn = k.id.startsWith('foster_') ||
                k.id.startsWith('F-') ||
                (k.details != null && k.details!.toLowerCase().contains('fostered from'));
            if (!isFosteredIn) return false;

            final kIdLower = k.id.trim().toLowerCase();
            if (kIdLower == expectedFosterId) return true;
            if (kIdLower == updatedKit.id.trim().toLowerCase()) return true;

            // Check if foster prefix stripped matches
            if (k.id.startsWith('foster_')) {
              final parts = k.id.split('_');
              final origId = parts.length >= 3 ? parts.sublist(2).join('_').toLowerCase() : k.id.replaceFirst('foster_', '').toLowerCase();
              if (origId == updatedKit.id.trim().toLowerCase()) return true;
              final num = origId.replaceAll(RegExp(r'[^0-9]'), '');
              if (num.isNotEmpty && targetNum.isNotEmpty && num == targetNum) return true;
            }
            return false;
          });

          if (targetKitIndex == -1) {
            // If only one fostered-in kit exists in surrogate litter from this mother, match it
            final surrogateFosteredKits = surrogateLitter.kits.where((k) =>
              k.id.toLowerCase().startsWith('foster_${currentLitter.id.toLowerCase()}_') ||
              (k.details != null &&
               k.details!.toLowerCase().contains('fostered from') &&
               (birthDamName.isEmpty || k.details!.toLowerCase().contains(birthDamName.toLowerCase())))
            ).toList();
            if (surrogateFosteredKits.length == 1) {
              targetKitIndex = surrogateLitter.kits.indexOf(surrogateFosteredKits.first);
            }
          }

          if (targetKitIndex != -1) {
            final oldKit = surrogateLitter.kits[targetKitIndex];
            final updatedSurrogateKits = List<Kit>.from(surrogateLitter.kits);
            updatedSurrogateKits[targetKitIndex] = oldKit.copyWith(
              name: updatedKit.name,
              sex: updatedKit.sex,
              color: updatedKit.color,
              weight: updatedKit.weight,
              imagePath: updatedKit.imagePath,
              details: surrogateDetails,
            );
            await updateLitter(surrogateLitter.copyWith(kits: updatedSurrogateKits));
            print('✅ Synchronized foster kit edit to surrogate litter ${surrogateLitter.id} kit ${oldKit.id}');
          }
        }
      }
    } catch (e) {
      print('⚠️ Error syncing foster kit edit: $e');
    }
  }

  /// When a litter with fostered kits is weaned, ensures:
  /// 1. Fostered kit is returned to the actual mother's litter with status 'Weaned'.
  /// 2. The foster mother's litter only retains her own kits (fostered kit removed).
  Future<void> handleWeanFosteredKits({
    required Litter weanedLitter,
    List<String>? weanedKitIds,
  }) async {
    try {
      final allLitters = await getLitters();

      String extractUserNote(String raw) {
        return raw
            .replaceAll(RegExp(r'Fostered (from|to) [^\n•]+', caseSensitive: false), '')
            .replaceAll(RegExp(r'^[•\s\-\:]+|[•\s\-\:]+$'), '')
            .trim();
      }

      // Case 1: weanedLitter has fostered-in kits (it's the foster mother's litter)
      final fosteredInKits = weanedLitter.kits.where((k) {
        final isFIn = k.id.startsWith('foster_') ||
            k.id.startsWith('F-') ||
            (k.details != null && k.details!.toLowerCase().contains('fostered from'));
        if (!isFIn) return false;
        if (weanedKitIds != null) return weanedKitIds.contains(k.id);
        return true;
      }).toList();

      if (fosteredInKits.isNotEmpty) {
        for (final fKit in fosteredInKits) {
          Litter? birthLitter;
          String? origKitId;

          if (fKit.id.startsWith('foster_')) {
            for (final l in allLitters.where((l) => l.id != weanedLitter.id)) {
              if (fKit.id.startsWith('foster_${l.id}_')) {
                birthLitter = l;
                origKitId = fKit.id.substring('foster_${l.id}_'.length);
                break;
              }
            }
          }

          if (birthLitter == null) {
            final matchFrom = RegExp(r'Fostered from ([^\n•\[]+)', caseSensitive: false).firstMatch(fKit.details ?? '');
            if (matchFrom != null) {
              final damName = matchFrom.group(1)?.trim().toLowerCase();
              if (damName != null && damName.isNotEmpty) {
                birthLitter = allLitters.where((l) =>
                  l.id != weanedLitter.id &&
                  (l.doeName.toLowerCase() == damName ||
                   l.dam.toLowerCase() == damName ||
                   l.doeName.toLowerCase().contains(damName) ||
                   damName.contains(l.doeName.toLowerCase()))
                ).firstOrNull;
              }
            }
          }

          birthLitter ??= allLitters.where((l) =>
            l.id != weanedLitter.id &&
            l.kits.any((k) => k.status.toLowerCase() == 'fostered')
          ).firstOrNull;

          if (birthLitter != null) {
            final userNote = extractUserNote(fKit.details ?? '');
            bool matched = false;
            final updatedBirthKits = birthLitter.kits.map((k) {
              final bool isMatch = !matched && (
                (origKitId != null && k.id == origKitId) ||
                k.id == fKit.id ||
                k.status.toLowerCase() == 'fostered'
              );
              if (isMatch) {
                matched = true;
                return k.copyWith(
                  status: 'Weaned',
                  name: fKit.name ?? k.name,
                  sex: (fKit.sex.isNotEmpty && fKit.sex != 'U') ? fKit.sex : k.sex,
                  color: (fKit.color.isNotEmpty && fKit.color != 'Unknown') ? fKit.color : k.color,
                  weight: fKit.weight > 0 ? fKit.weight : k.weight,
                  imagePath: fKit.imagePath ?? k.imagePath,
                  details: userNote.isNotEmpty ? userNote : null,
                );
              }
              return k;
            }).toList();

            if (!matched) {
              updatedBirthKits.add(fKit.copyWith(
                id: origKitId ?? 'K-${birthLitter.kits.length + 1}',
                status: 'Weaned',
                details: userNote.isNotEmpty ? userNote : null,
              ));
            }

            final birthAlive = updatedBirthKits.where((k) {
              final s = k.status.toLowerCase().trim();
              return !k.isArchived &&
                  s != 'dead' &&
                  s != 'died' &&
                  s != 'deceased' &&
                  s != 'cull' &&
                  s != 'culled' &&
                  s != 'sold' &&
                  s != 'butchered';
            }).length;

            await updateLitter(birthLitter.copyWith(
              kits: updatedBirthKits,
              aliveKits: birthAlive,
            ));
          }
        }

        // Remove the fostered kits from the foster mother's litter
        final fosteredIdsToRemove = fosteredInKits.map((k) => k.id).toSet();
        final currentLittersNow = await getLitters();
        final freshWeaned = currentLittersNow.where((l) => l.id == weanedLitter.id).firstOrNull ?? weanedLitter;
        final remainingKits = freshWeaned.kits.where((k) => !fosteredIdsToRemove.contains(k.id)).toList();
        final ownAlive = remainingKits.where((k) {
          final s = k.status.toLowerCase().trim();
          return !k.isArchived &&
              s != 'dead' &&
              s != 'died' &&
              s != 'deceased' &&
              s != 'cull' &&
              s != 'culled' &&
              s != 'sold' &&
              s != 'butchered';
        }).length;

        await updateLitter(freshWeaned.copyWith(
          kits: remainingKits,
          aliveKits: ownAlive,
        ));
      }

      // Case 2: weanedLitter is the biological mother and has kits marked 'Fostered'
      final freshLitters = await getLitters();
      final freshBio = freshLitters.where((l) => l.id == weanedLitter.id).firstOrNull ?? weanedLitter;
      final fosteredOutKits = freshBio.kits.where((k) {
        final isFOut = k.status.toLowerCase() == 'fostered' ||
            (k.details != null && k.details!.toLowerCase().contains('fostered to'));
        if (!isFOut) return false;
        if (weanedKitIds != null) return weanedKitIds.contains(k.id);
        return true;
      }).toList();

      if (fosteredOutKits.isNotEmpty) {
        final updatedBioKits = List<Kit>.from(freshBio.kits);

        for (final bioKit in fosteredOutKits) {
          final expectedFosterId = 'foster_${freshBio.id}_${bioKit.id}';
          Litter? surrogateLitter = freshLitters.where((l) =>
            l.id != freshBio.id &&
            l.kits.any((k) => k.id == expectedFosterId || k.id == bioKit.id)
          ).firstOrNull;

          Kit? surrogateKit;
          if (surrogateLitter != null) {
            surrogateKit = surrogateLitter.kits.where((k) => k.id == expectedFosterId || k.id == bioKit.id).firstOrNull;
            // Remove from surrogate litter
            final updatedSurrogateKits = surrogateLitter.kits.where((k) => k.id != expectedFosterId && k.id != bioKit.id).toList();
            final surrAlive = updatedSurrogateKits.where((k) {
              final s = k.status.toLowerCase().trim();
              final bool isFIn = k.id.startsWith('foster_') ||
                  k.id.startsWith('F-') ||
                  (k.details != null && k.details!.toLowerCase().contains('fostered from'));
              return !k.isArchived &&
                  s != 'dead' &&
                  s != 'died' &&
                  s != 'deceased' &&
                  s != 'cull' &&
                  s != 'culled' &&
                  s != 'sold' &&
                  s != 'butchered' &&
                  !isFIn;
            }).length;

            await updateLitter(surrogateLitter.copyWith(
              kits: updatedSurrogateKits,
              aliveKits: surrAlive,
            ));
          }

          final userNote = extractUserNote(surrogateKit?.details ?? bioKit.details ?? '');
          final kIndex = updatedBioKits.indexWhere((k) => k.id == bioKit.id);
          if (kIndex != -1) {
            updatedBioKits[kIndex] = updatedBioKits[kIndex].copyWith(
              status: 'Weaned',
              name: surrogateKit?.name ?? bioKit.name,
              sex: (surrogateKit?.sex != null && surrogateKit!.sex.isNotEmpty && surrogateKit.sex != 'U') ? surrogateKit.sex : bioKit.sex,
              color: (surrogateKit?.color != null && surrogateKit!.color.isNotEmpty && surrogateKit.color != 'Unknown') ? surrogateKit.color : bioKit.color,
              weight: (surrogateKit != null && surrogateKit.weight > 0) ? surrogateKit.weight : bioKit.weight,
              imagePath: surrogateKit?.imagePath ?? bioKit.imagePath,
              details: userNote.isNotEmpty ? userNote : null,
            );
          }
        }

        final bioAlive = updatedBioKits.where((k) {
          final s = k.status.toLowerCase().trim();
          return !k.isArchived &&
              s != 'dead' &&
              s != 'died' &&
              s != 'deceased' &&
              s != 'cull' &&
              s != 'culled' &&
              s != 'sold' &&
              s != 'butchered';
        }).length;

        await updateLitter(freshBio.copyWith(
          kits: updatedBioKits,
          aliveKits: bioAlive,
        ));
      }
    } catch (e) {
      print('⚠️ Error in handleWeanFosteredKits: $e');
    }
  }

  // ==================== TASK CRUD ====================

  Future<void> insertTask(Map<String, dynamic> task) async {
    final db = await database;
    await db.insert('tasks', task,
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<List<Map<String, dynamic>>> getAllTasks() async {
    final db = await database;
    await _ensureTasksIgnoredColumn(db);
    return await db.query('tasks',
        where: 'ignored = 0 OR ignored IS NULL', orderBy: 'dueDate ASC');
  }

  /// Ensure the 'ignored' column exists on the tasks table (handles fresh installs pre-fix)
  Future<void> _ensureTasksIgnoredColumn(Database db) async {
    try {
      await db
          .execute('ALTER TABLE tasks ADD COLUMN ignored INTEGER DEFAULT 0');
    } catch (_) {
      // Column already exists — ignore
    }
    try {
      await db.execute('ALTER TABLE tasks ADD COLUMN cost REAL');
    } catch (_) {
      // Column already exists — ignore
    }
    try {
      await db.execute('ALTER TABLE tasks ADD COLUMN completedAt TEXT');
    } catch (_) {
      // Column already exists — ignore
    }
  }

  /// Get pipeline tasks due today or overdue, normalized for home dashboard display
  /// Includes uncompleted tasks AND tasks completed today (so they stay visible)
  Future<List<Map<String, dynamic>>> getPipelineTasksDueToday(
      {bool snowballEffect = true}) async {
    final db = await database;
    await _ensureTasksIgnoredColumn(db);
    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day);
    final todayEnd = DateTime(now.year, now.month, now.day, 23, 59, 59);

    final List<Map<String, dynamic>> tasks;
    if (snowballEffect) {
      // Snowball ON: show overdue + today
      tasks = await db.query(
        'tasks',
        where:
            '(ignored = 0 OR ignored IS NULL) AND dueDate <= ? AND (completed = 0 OR (completed = 1 AND completedAt >= ?))',
        whereArgs: [
          todayEnd.toIso8601String(),
          todayStart.toIso8601String(),
        ],
        orderBy: 'dueDate ASC',
      );
    } else {
      // Snowball OFF: only show tasks due today (not overdue)
      tasks = await db.query(
        'tasks',
        where:
            '(ignored = 0 OR ignored IS NULL) AND dueDate >= ? AND dueDate <= ? AND (completed = 0 OR (completed = 1 AND completedAt >= ?))',
        whereArgs: [
          todayStart.toIso8601String(),
          todayEnd.toIso8601String(),
          todayStart.toIso8601String(),
        ],
        orderBy: 'dueDate ASC',
      );
    }

    return _normalizePipelineTasks(tasks);
  }

  /// Get all active pipeline tasks (for settings display)
  Future<List<Map<String, dynamic>>> getAllPipelineTasks() async {
    final db = await database;
    await _ensureTasksIgnoredColumn(db);
    await cleanupStalePipelineTasks(db);
    final tasks = await db.query(
      'tasks',
      where: 'completed = 0 AND (ignored = 0 OR ignored IS NULL)',
      orderBy: 'dueDate ASC',
    );
    return _normalizePipelineTasks(tasks);
  }

  /// Get upcoming pipeline tasks (future), normalized for home dashboard display
  Future<List<Map<String, dynamic>>> getUpcomingPipelineTasks() async {
    final db = await database;
    await _ensureTasksIgnoredColumn(db);
    final now = DateTime.now();
    final todayEnd = DateTime(now.year, now.month, now.day, 23, 59, 59);
    final todayStart = DateTime(now.year, now.month, now.day).toIso8601String();

    final tasks = await db.query(
      'tasks',
      where:
          '(ignored = 0 OR ignored IS NULL) AND dueDate > ? AND (completed = 0 OR (completed = 1 AND completedAt >= ?))',
      whereArgs: [
        todayEnd.toIso8601String(),
        todayStart,
      ],
      orderBy: 'dueDate ASC',
    );

    return _normalizePipelineTasks(tasks);
  }

  /// Normalize pipeline tasks to the same format as scheduled tasks for the home dashboard
  Future<List<Map<String, dynamic>>> _normalizePipelineTasks(
      List<Map<String, dynamic>> tasks) async {
    final List<Map<String, dynamic>> normalized = [];

    final db = await database;
    for (final task in tasks) {
      final taskType = task['taskType']?.toString() ?? '';
      final rabbitId = task['rabbitId']?.toString() ?? '';
      final litterId = task['litterId']?.toString() ?? '';

      // If task is open_breeding but rabbit is currently bred/pregnant, delete and skip
      if (taskType == 'open_breeding' && rabbitId.isNotEmpty) {
        final rabbit = await getRabbit(rabbitId);
        if (rabbit != null && (rabbit.status == RabbitStatus.pregnant || rabbit.status == RabbitStatus.palpateDue || rabbit.lastBreedDate != null)) {
          await db.delete('tasks', where: 'id = ?', whereArgs: [task['id']]);
          continue;
        }
      }

      // If task is kindle: verify rabbit exists and is currently bred/pregnant
      if (taskType == 'kindle') {
        if (rabbitId.isEmpty) {
          await db.delete('tasks', where: 'id = ?', whereArgs: [task['id']]);
          continue;
        }
        final rabbit = await getRabbit(rabbitId);
        if (rabbit == null) {
          await db.delete('tasks', where: 'id = ?', whereArgs: [task['id']]);
          continue;
        }
        final status = rabbit.status.toString().toLowerCase();
        final isBredOrPregnant = status.contains('pregnant') ||
            status.contains('palpatedue') ||
            (rabbit.lastBreedDate != null &&
                rabbit.dueDate != null &&
                rabbit.dueDate!.isAfter(DateTime.now().subtract(const Duration(days: 7))));
        if (!isBredOrPregnant) {
          await db.delete('tasks', where: 'id = ?', whereArgs: [task['id']]);
          continue;
        }
      }

      // If task is nestbox, ensure rabbit exists & is bred/pregnant, and dueDate aligns
      String taskDueDate = task['dueDate']?.toString() ?? '';
      if (taskType == 'nestbox') {
        if (rabbitId.isEmpty) {
          await db.delete('tasks', where: 'id = ?', whereArgs: [task['id']]);
          continue;
        }
        final rabbit = await getRabbit(rabbitId);
        if (rabbit == null) {
          await db.delete('tasks', where: 'id = ?', whereArgs: [task['id']]);
          continue;
        }
        final status = rabbit.status.toString().toLowerCase();
        final isBredOrPregnant = status.contains('pregnant') ||
            status.contains('palpatedue') ||
            (rabbit.lastBreedDate != null &&
                rabbit.dueDate != null &&
                rabbit.dueDate!.isAfter(DateTime.now().subtract(const Duration(days: 7))));
        if (!isBredOrPregnant) {
          await db.delete('tasks', where: 'id = ?', whereArgs: [task['id']]);
          continue;
        }
        if (rabbit.dueDate != null) {
          final settings = SettingsService.instance;
          final nestDays = rabbit.customNestBoxDay ?? settings.nestBoxDays;
          final correctNestDate = rabbit.lastBreedDate != null
              ? rabbit.lastBreedDate!.add(Duration(days: nestDays))
              : rabbit.dueDate!.subtract(Duration(days: (settings.gestationDays - nestDays).clamp(1, 10)));
          final correctNestStr = correctNestDate.toIso8601String();
          final parsedTaskDate = DateTime.tryParse(taskDueDate);
          if (parsedTaskDate == null || parsedTaskDate.difference(correctNestDate).inDays.abs() > 1) {
            taskDueDate = correctNestStr;
            await db.update('tasks', {'dueDate': correctNestStr}, where: 'id = ?', whereArgs: [task['id']]);
          }
        }
      }

      // If task is wean, ensure dueDate aligns with exact birth date (DOB / kindleDate) + (weanWeeks * 7 days)
      if (taskType == 'wean') {
        DateTime? birthDate;
        int weanWeeks = SettingsService.instance.weanAge;
        if (litterId.isNotEmpty) {
          final litter = await getLitter(litterId);
          if (litter != null) {
            birthDate = litter.dob ?? litter.kindleDate;
            final doe = await getRabbit(litter.doeId);
            if (doe?.customWeanWeek != null) {
              weanWeeks = doe!.customWeanWeek!;
            }
          }
        }
        if (birthDate == null && rabbitId.isNotEmpty) {
          final rabbit = await getRabbit(rabbitId);
          if (rabbit?.customWeanWeek != null) {
            weanWeeks = rabbit!.customWeanWeek!;
          }
          if (rabbit?.kindleDate != null) {
            birthDate = rabbit!.kindleDate;
          } else if (rabbit?.weanDate != null) {
            birthDate = rabbit!.weanDate!.subtract(Duration(days: weanWeeks * 7));
          } else if (rabbit?.lastBreedDate != null) {
            final gestDays = rabbit!.customGestationDay ?? SettingsService.instance.gestationDays;
            birthDate = rabbit!.lastBreedDate!.add(Duration(days: gestDays));
          }
        }

        if (birthDate != null) {
          final correctWeanDate = birthDate.add(Duration(days: weanWeeks * 7));
          final correctWeanStr = correctWeanDate.toIso8601String();
          final parsedTaskDate = DateTime.tryParse(taskDueDate);
          if (parsedTaskDate == null ||
              parsedTaskDate.difference(correctWeanDate).inDays.abs() >= 1 ||
              (parsedTaskDate.day != correctWeanDate.day ||
                  parsedTaskDate.month != correctWeanDate.month ||
                  parsedTaskDate.year != correctWeanDate.year)) {
            taskDueDate = correctWeanStr;
            await db.update('tasks', {'dueDate': correctWeanStr}, where: 'id = ?', whereArgs: [task['id']]);
          }
        }
      }

      // Get entity name for display
      String entityName = rabbitId;
      String entityCage = '';

      // For litter-linked tasks, prefer litter info (doe name, litter ID)
      if (litterId.isNotEmpty) {
        final litter = await getLitter(litterId);
        if (litter != null) {
          final doeName = litter.doeName.isNotEmpty ? litter.doeName : '';
          final kits = litter.aliveKits ?? 0;
          if (doeName.isNotEmpty) {
            entityName = '$doeName${kits > 0 ? ' ($kits kits)' : ''}';
          } else {
            entityName = 'Litter $litterId';
          }
          entityCage = litter.cage.isNotEmpty ? litter.cage : litter.location;
        }
      } else if (rabbitId.isNotEmpty) {
        final rabbit = await getRabbit(rabbitId);
        if (rabbit != null) {
          entityName = rabbit.name.isNotEmpty ? rabbit.name : rabbit.id;
          entityCage = rabbit.cage ?? '';
        }
      }

      // Map taskType to display name and category
      String displayName;
      String category;
      switch (taskType) {
        case 'palpation':
          displayName = 'Palpation Check';
          category = 'Reproduction';
          break;
        case 'nestbox':
          displayName = 'Add Nest Box';
          category = 'Reproduction';
          break;
        case 'kindle':
          displayName = 'Expected Kindle';
          category = 'Reproduction';
          break;
        case 'wean':
          displayName = 'Wean Litter';
          category = 'Reproduction';
          break;
        case 'open_breeding':
          displayName = 'Ready to Breed';
          category = 'Reproduction';
          break;
        case 'quarantine_end':
          displayName = 'Quarantine End';
          category = 'Health';
          break;
        default:
          displayName = task['title']?.toString() ?? 'Task';
          category = 'Operations';
      }

      normalized.add({
        'id': task['id'], // String ID from tasks table
        'isPipelineTask': true, // Flag to distinguish from scheduled tasks
        'task': displayName,
        'name': displayName,
        'category': category,
        'frequency': 'Once',
        'linkType': 'rabbit',
        'taskType': taskType,
        'rabbitId': rabbitId,
        'litterId': litterId,
        'linkedEntities': [
          {'id': rabbitId, 'name': entityName, 'cage': entityCage}
        ],
        'dueDate': taskDueDate,
        'createdAt': task['createdAt'],
        'completedAt': task['completedAt'],
      });
    }

    return normalized;
  }

  Future<List<Map<String, dynamic>>> getUpcomingTasks({int limit = 10}) async {
    final db = await database;
    return await db.query(
      'tasks',
      where: 'completed = 0 AND (ignored = 0 OR ignored IS NULL)',
      orderBy: 'dueDate ASC',
      limit: limit,
    );
  }

  /// Get pipeline tasks for a specific rabbit, normalized for display
  Future<List<Map<String, dynamic>>> getPipelineTasksForRabbit(
      String rabbitId) async {
    final db = await database;
    await _ensureTasksIgnoredColumn(db);
    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day).toIso8601String();

    final tasks = await db.query(
      'tasks',
      where:
          '(ignored = 0 OR ignored IS NULL) AND rabbitId = ? AND (completed = 0 OR (completed = 1 AND completedAt >= ?))',
      whereArgs: [
        rabbitId,
        todayStart,
      ],
      orderBy: 'dueDate ASC',
    );
    return _normalizePipelineTasks(tasks);
  }

  Future<void> completeTask(String taskId) async {
    final db = await database;
    await db.update(
      'tasks',
      {'completed': 1, 'completedAt': DateTime.now().toIso8601String()},
      where: 'id = ?',
      whereArgs: [taskId],
    );

    try {
      final rows = await db.query('tasks', where: 'id = ?', whereArgs: [taskId]);
      if (rows.isNotEmpty) {
        final t = rows.first;
        final rabbitId = t['rabbitId']?.toString();
        if (rabbitId != null && rabbitId.isNotEmpty) {
          await _recordHealthIfApplicable(
            category: t['category']?.toString(),
            taskName: t['title']?.toString() ?? t['name']?.toString() ?? t['task']?.toString(),
            rabbitIds: [rabbitId],
          );
        }
      }
    } catch (_) {}
  }

  Future<void> deleteTask(String id) async {
    final db = await database;
    await db.delete('tasks', where: 'id = ?', whereArgs: [id]);
  }

  // Ignore/Disable a task (task is hidden but not deleted)
  Future<void> ignoreTask(String taskId) async {
    final db = await database;
    await db.update(
      'tasks',
      {'ignored': 1},
      where: 'id = ?',
      whereArgs: [taskId],
    );
    print('✅ Task $taskId ignored/disabled');
  }

  // Complete task with optional cost/income logging
  Future<void> completeTaskWithCost(
      String taskId, double? amount, String? rabbitId,
      {String? taskTitle, String? taskCategory, finance_model.TransactionType type = finance_model.TransactionType.expense}) async {
    final db = await database;
    await db.update(
      'tasks',
      {
        'completed': 1,
        'completedAt': DateTime.now().toIso8601String(),
        'cost': amount,
      },
      where: 'id = ?',
      whereArgs: [taskId],
    );

    // If amount is provided, log it as a transaction
    if (amount != null && amount > 0) {
      final txnCategory = _mapTaskCategoryToTransactionCategory(taskCategory, type: type);
      final transaction = finance_model.Transaction(
        id: 'txn_${DateTime.now().millisecondsSinceEpoch}',
        type: type,
        category: txnCategory,
        amount: amount,
        date: DateTime.now(),
        description: taskTitle ?? 'Task ${type == finance_model.TransactionType.income ? 'income' : 'cost'}',
        notes: 'Logged from completed task',
        linkType: rabbitId != null
            ? finance_model.LinkType.rabbit
            : finance_model.LinkType.general,
        rabbitId: rabbitId,
      );
      await insertTransaction(transaction);
      print('✅ Task completed with ${type.name}: \$$amount');
    }

    if (rabbitId != null && rabbitId.isNotEmpty) {
      await _recordHealthIfApplicable(
        category: taskCategory,
        taskName: taskTitle,
        rabbitIds: [rabbitId],
        cost: amount,
      );
    }
  }

  // Complete scheduled task with optional cost/income logging
  Future<void> markScheduledTaskCompletedWithCost(int id, double? amount,
      {String? taskTitle, String? taskCategory, String? rabbitId, finance_model.TransactionType type = finance_model.TransactionType.expense}) async {
    final db = await database;
    await db.update(
      'scheduled_tasks',
      {'completedAt': DateTime.now().toIso8601String()},
      where: 'id = ?',
      whereArgs: [id],
    );

    // If amount is provided, log it as a transaction
    if (amount != null && amount > 0) {
      final txnCategory = _mapTaskCategoryToTransactionCategory(taskCategory, type: type);
      final transaction = finance_model.Transaction(
        id: 'txn_${DateTime.now().millisecondsSinceEpoch}',
        type: type,
        category: txnCategory,
        amount: amount,
        date: DateTime.now(),
        description: taskTitle ?? 'Task ${type == finance_model.TransactionType.income ? 'income' : 'cost'}',
        notes: 'Logged from completed task',
        linkType: rabbitId != null
            ? finance_model.LinkType.rabbit
            : finance_model.LinkType.general,
        rabbitId: rabbitId,
      );
      await insertTransaction(transaction);
      print('✅ Scheduled task completed with ${type.name}: \$$amount');
    }

    try {
      final rows = await db.query('scheduled_tasks', where: 'id = ?', whereArgs: [id]);
      if (rows.isNotEmpty) {
        final t = rows.first;
        final rIds = <String>[];
        if (rabbitId != null && rabbitId.isNotEmpty) {
          rIds.add(rabbitId);
        }
        final entities = t['linkedEntities'] != null
            ? (t['linkedEntities'] is String ? json.decode(t['linkedEntities'] as String) : t['linkedEntities'])
            : [];
        if (entities is List) {
          for (var e in entities) {
            final rId = e is Map ? e['id']?.toString() : e?.toString();
            if (rId != null && rId.isNotEmpty && !rIds.contains(rId)) rIds.add(rId);
          }
        }
        await _recordHealthIfApplicable(
          category: taskCategory ?? t['category']?.toString(),
          taskName: taskTitle ?? t['name']?.toString() ?? t['task']?.toString(),
          rabbitIds: rIds,
          cost: amount,
        );
      }
    } catch (_) {}
  }

  // Map task category to transaction category
  finance_model.TransactionCategory _mapTaskCategoryToTransactionCategory(
      String? taskCategory, {finance_model.TransactionType type = finance_model.TransactionType.expense}) {
    final cat = taskCategory?.toLowerCase() ?? '';
    if (type == finance_model.TransactionType.income) {
      switch (cat) {
        case 'mating':
        case 'pregnancy':
          return finance_model.TransactionCategory.studFee;
        case 'butchering':
          return finance_model.TransactionCategory.meatHarvest;
        default:
          return finance_model.TransactionCategory.otherIncome;
      }
    } else {
      switch (cat) {
        case 'health':
          return finance_model.TransactionCategory.medical;
        case 'maintenance':
          return finance_model.TransactionCategory.equipment;
        case 'butchering':
          return finance_model.TransactionCategory.supplies;
        default:
          return finance_model.TransactionCategory.otherExpense;
      }
    }
  }

  // ==================== SCHEDULES (RECURRING TASKS) ====================

  Future<void> insertSchedule(Map<String, dynamic> schedule) async {
    final db = await database;

    // Validate and convert frequency string to value + unit
    String frequencyStr = schedule['frequency'] ?? 'Weekly';
    int frequencyValue = 1;
    String frequencyUnit = 'weeks';

    switch (frequencyStr.toLowerCase()) {
      case 'daily':
        frequencyValue = 1;
        frequencyUnit = 'days';
        break;
      case 'weekly':
        frequencyValue = 1;
        frequencyUnit = 'weeks';
        break;
      case 'monthly':
        frequencyValue = 1;
        frequencyUnit = 'months';
        break;
    }

    final scheduleData = {
      'id': schedule['id'],
      'title': schedule['title'],
      'category': schedule['category'],
      'frequencyValue': frequencyValue,
      'frequencyUnit': frequencyUnit,
      'location': schedule['location'],
      'lastGenerated': null,
      'active': schedule['active'] ?? 1,
      'createdAt': schedule['createdAt'] ?? DateTime.now().toIso8601String(),
    };

    await db.insert('schedules', scheduleData,
        conflictAlgorithm: ConflictAlgorithm.replace);
    print(
        '✅ Inserted schedule: ${schedule['title']} (Every $frequencyValue $frequencyUnit)');

    // Generate the first task from this schedule
    await generateTaskFromSchedule(scheduleData);
  }

  Future<List<Map<String, dynamic>>> getAllSchedules() async {
    final db = await database;
    return await db.query('schedules',
        where: 'active = 1', orderBy: 'createdAt DESC');
  }

  Future<void> deleteSchedule(String id) async {
    final db = await database;
    await db.delete('schedules', where: 'id = ?', whereArgs: [id]);
    print('✅ Deleted schedule: $id');
  }

  /// Generates a task from a recurring schedule
  Future<void> generateTaskFromSchedule(Map<String, dynamic> schedule) async {
    final db = await database;

    // Calculate next due date based on frequency
    DateTime nextDueDate = DateTime.now();
    final frequencyValue = schedule['frequencyValue'] as int;
    final frequencyUnit = schedule['frequencyUnit'] as String;

    switch (frequencyUnit) {
      case 'days':
        nextDueDate = nextDueDate.add(Duration(days: frequencyValue));
        break;
      case 'weeks':
        nextDueDate = nextDueDate.add(Duration(days: frequencyValue * 7));
        break;
      case 'months':
        nextDueDate = DateTime(nextDueDate.year,
            nextDueDate.month + frequencyValue, nextDueDate.day);
        break;
      case 'years':
        nextDueDate = DateTime(nextDueDate.year + frequencyValue,
            nextDueDate.month, nextDueDate.day);
        break;
    }

    // Create the task
    final taskId =
        'task_schedule_${schedule['id']}_${DateTime.now().millisecondsSinceEpoch}';
    await db.insert('tasks', {
      'id': taskId,
      'title': schedule['title'],
      'description': 'Recurring: Every $frequencyValue $frequencyUnit',
      'taskType': schedule['category'] ?? 'custom',
      'dueDate': nextDueDate.toIso8601String(),
      'completed': 0,
      'createdAt': DateTime.now().toIso8601String(),
    });

    // Update lastGenerated on the schedule
    await db.update(
      'schedules',
      {'lastGenerated': DateTime.now().toIso8601String()},
      where: 'id = ?',
      whereArgs: [schedule['id']],
    );

    print(
        '✅ Generated task from schedule: ${schedule['title']} due on $nextDueDate');
  }

  /// Regenerates task when a recurring task is completed
  Future<void> completeRecurringTask(String taskId) async {
    final db = await database;

    // Complete the current task
    await completeTask(taskId);

    // Check if this task came from a schedule (id starts with 'task_schedule_')
    if (taskId.startsWith('task_schedule_')) {
      // Extract schedule ID from task ID (format: task_schedule_{scheduleId}_{timestamp})
      final parts = taskId.split('_');
      if (parts.length >= 3) {
        final scheduleId = parts[2];
        final schedules = await db
            .query('schedules', where: 'id = ?', whereArgs: [scheduleId]);
        if (schedules.isNotEmpty) {
          await generateTaskFromSchedule(schedules.first);
        }
      }
    }
  }

  // ==================== HEALTH RECORDS ====================

  Future<void> insertHealthRecord(Map<String, dynamic> record) async {
    final db = await database;
    await db.insert('health_records', record,
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> addHealthRecord(
    String rabbitId,
    String type,
    DateTime date,
    String treatment,
    double? cost,
    String? notes,
  ) async {
    final db = await database;
    await db.insert('health_records', {
      'id': 'health_${DateTime.now().millisecondsSinceEpoch}',
      'rabbitId': rabbitId,
      'type': type,
      'date': date.toIso8601String(),
      'treatment': treatment,
      'cost': cost,
      'notes': notes,
      'active': 1,
      'createdAt': DateTime.now().toIso8601String(),
    });
    print('✅ Added health record for $rabbitId');
  }

  Future<void> deleteHealthRecord(String id) async {
    final db = await database;
    await db.delete('health_records', where: 'id = ?', whereArgs: [id]);
    print('✅ Deleted health record $id');
  }

  Future<void> _recordHealthIfApplicable({
    required String? category,
    required String? taskName,
    required List<String> rabbitIds,
    double? cost,
  }) async {
    final cat = (category ?? '').toLowerCase();
    if (cat == 'health' || cat == 'medical' || cat == 'nail trim' || cat == 'grooming' || cat == 'quarantine') {
      final name = (taskName != null && taskName.trim().isNotEmpty) ? taskName.trim() : 'Health Task';
      for (final rId in rabbitIds) {
        if (rId.trim().isNotEmpty) {
          await addHealthRecord(
            rId.trim(),
            name,
            DateTime.now(),
            name,
            cost,
            'Completed from Tasks',
          );
        }
      }
    }
  }

  Future<List<Map<String, dynamic>>> getHealthRecordsByRabbit(
      String rabbitId) async {
    final db = await database;
    return await db.query(
      'health_records',
      where: 'rabbitId = ?',
      whereArgs: [rabbitId],
      orderBy: 'date DESC',
    );
  }

  // ==================== WEIGHT RECORDS ====================

  Future<void> insertWeightRecord(
      String rabbitId, double weight, DateTime date, String? notes) async {
    final db = await database;
    await db.insert('weight_records', {
      'id': 'weight_${DateTime.now().millisecondsSinceEpoch}',
      'rabbitId': rabbitId,
      'weight': weight,
      'date': date.toIso8601String(),
      'notes': notes,
    });

    final latestRecords = await db.query(
      'weight_records',
      where: 'rabbitId = ?',
      whereArgs: [rabbitId],
      orderBy: 'date DESC, id DESC',
      limit: 1,
    );
    final latestWeight = latestRecords.isNotEmpty
        ? (latestRecords.first['weight'] as num?)?.toDouble() ?? weight
        : weight;

    await db.update(
      'rabbits',
      {'weight': latestWeight, 'updatedAt': DateTime.now().toIso8601String()},
      where: 'id = ?',
      whereArgs: [rabbitId],
    );

    print('✅ Inserted weight record for $rabbitId: $weight (rabbit weight synced to $latestWeight)');
  }

  Future<void> logWeight(
      String rabbitId, double weight, DateTime date, String? notes) async {
    await insertWeightRecord(rabbitId, weight, date, notes);
  }

  Future<List<Map<String, dynamic>>> getWeightHistory(String rabbitId) async {
    final db = await database;
    return await db.query(
      'weight_records',
      where: 'rabbitId = ?',
      whereArgs: [rabbitId],
      orderBy: 'date DESC',
    );
  }

  // Delete a specific weight record
  Future<void> deleteWeightRecord(String weightRecordId) async {
    final db = await database;
    final records = await db.query(
      'weight_records',
      where: 'id = ?',
      whereArgs: [weightRecordId],
    );
    String? rabbitId;
    if (records.isNotEmpty) {
      rabbitId = records.first['rabbitId'] as String?;
    }

    await db.delete('weight_records', where: 'id = ?', whereArgs: [weightRecordId]);
    print('✅ Deleted weight record: $weightRecordId');

    if (rabbitId != null) {
      final remaining = await db.query(
        'weight_records',
        where: 'rabbitId = ?',
        whereArgs: [rabbitId],
        orderBy: 'date DESC, id DESC',
        limit: 1,
      );
      final double? latestWeight = remaining.isNotEmpty
          ? (remaining.first['weight'] as num?)?.toDouble()
          : null;
      await db.update(
        'rabbits',
        {'weight': latestWeight, 'updatedAt': DateTime.now().toIso8601String()},
        where: 'id = ?',
        whereArgs: [rabbitId],
      );
    }
  }

  // ==================== BARNS/LOCATIONS ====================

  Future<void> insertBarn(Map<String, dynamic> barn) async {
    final db = await database;
    final barnData = Map<String, dynamic>.from(barn);
    if (barnData['rows'] is List) {
      barnData['rows'] = jsonEncode(barnData['rows']);
    }
    await db.insert('barns', barnData,
        conflictAlgorithm: ConflictAlgorithm.replace);
    print('✅ Inserted barn: ${barn['name']}');
  }

  /// Renames a barn/location WITHOUT touching its rows/cages, and keeps every
  /// rabbit / litter that points at the old name attached to the new one.
  Future<void> renameBarn(String id, String oldName, String newName) async {
    final db = await database;
    await db.update('barns', {'name': newName}, where: 'id = ?', whereArgs: [id]);
    await db.update('rabbits', {'location': newName}, where: 'location = ?', whereArgs: [oldName]);
    try {
      await db.update('litters', {'location': newName}, where: 'location = ?', whereArgs: [oldName]);
    } catch (_) {}
    notifyDataChanged();
    print('✅ Renamed barn $oldName -> $newName');
  }

  Future<void> updateBarn(Map<String, dynamic> barn) async {
    final db = await database;
    final barnData = Map<String, dynamic>.from(barn);
    if (barnData['rows'] is List) {
      barnData['rows'] = jsonEncode(barnData['rows']);
    }
    await db.update(
      'barns',
      barnData,
      where: 'id = ?',
      whereArgs: [barn['id']],
    );
    print('✅ Updated barn: ${barn['name']}');
  }

  Future<List<Map<String, dynamic>>> getAllBarns() async {
    final db = await database;
    return await db.query('barns', orderBy: 'name ASC');
  }

  Future<void> deleteBarn(String id) async {
    final db = await database;
    await db.delete('barns', where: 'id = ?', whereArgs: [id]);
    print('🗑️ Deleted barn: $id');
  }

  // ==================== BREEDS CRUD ====================

  /// Ensure breeds table exists (safety net for cached DB connections)
  Future<void> _ensureBreedsTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS breeds(
        id TEXT PRIMARY KEY,
        name TEXT,
        genetics TEXT
      )
    ''');
  }

  Future<void> insertBreed(Breed breed) async {
    final db = await database;
    await _ensureBreedsTable(db);
    await db.insert('breeds', breed.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace);
    print('✅ Inserted breed: ${breed.name}');
  }

  Future<List<Breed>> getAllBreeds() async {
    final db = await database;
    await _ensureBreedsTable(db);
    final List<Map<String, dynamic>> maps =
        await db.query('breeds', orderBy: 'name ASC');
    return List.generate(maps.length, (i) => Breed.fromMap(maps[i]));
  }

  Future<Breed?> getBreedByName(String name) async {
    final db = await database;
    await _ensureBreedsTable(db);
    final List<Map<String, dynamic>> maps = await db.query(
      'breeds',
      where: 'name = ?',
      whereArgs: [name],
    );
    if (maps.isEmpty) return null;
    return Breed.fromMap(maps.first);
  }

  Future<void> updateBreed(Breed breed) async {
    final db = await database;
    await _ensureBreedsTable(db);
    await db.update(
      'breeds',
      breed.toMap(),
      where: 'id = ?',
      whereArgs: [breed.id],
    );
    print('✅ Updated breed: ${breed.name}');
  }

  Future<void> deleteBreed(String id) async {
    final db = await database;
    await _ensureBreedsTable(db);
    final breedList = await db.query('breeds', where: 'id = ?', whereArgs: [id]);
    if (breedList.isNotEmpty) {
      final breedName = breedList.first['name'] as String;
      await clearBreedName(breedName);
    } else {
      await db.delete('breeds', where: 'id = ?', whereArgs: [id]);
      print('🗑️ Deleted breed ID (not found in database): $id');
    }
  }

  Future<void> clearBreedName(String breedName) async {
    final db = await database;
    await _ensureBreedsTable(db);
    
    // Delete the breed from the breeds library table (case-insensitive)
    await db.delete('breeds', where: 'LOWER(name) = LOWER(?)', whereArgs: [breedName.trim()]);
    
    // Determine replacement breed name
    final lower = breedName.trim().toLowerCase();
    String replacement = '';
    if (lower == 'hotot' || lower == 'hotots') {
      replacement = 'Dwarf Hotot';
    } else if (lower == 'netherlands' || lower == 'netherland dwarfs') {
      replacement = 'Netherland Dwarf';
    }

    // Update all rabbits that have this breed name (case-insensitive)
    await db.update(
      'rabbits',
      {'breed': replacement},
      where: 'LOWER(breed) = LOWER(?)',
      whereArgs: [breedName.trim()],
    );
    await db.update(
      'litters',
      {'breed': replacement},
      where: 'LOWER(breed) = LOWER(?)',
      whereArgs: [breedName.trim()],
    );

    try {
      await SettingsService.instance.removeBreed(breedName);
    } catch (_) {}

    print('🗑️ Cleared breed $breedName from all tables (migrated to "$replacement")');
  }


  /// Update genetics on all rabbits that have the given breed name
  Future<void> updateGeneticsForBreed(String breedName, String genetics) async {
    final db = await database;
    await db.update(
      'rabbits',
      {'genetics': genetics},
      where: 'breed = ?',
      whereArgs: [breedName],
    );
    print('✅ Updated genetics for all rabbits with breed: $breedName');
  }

  /// Fix litters that have rabbit IDs in sire/dam fields instead of names.
  /// This handles litters created via logBirth before the fix.
  Future<void> fixLitterSireDamNamesFix() async {
    final db = await database;
    final littersData = await db.query('litters');

    for (final litterMap in littersData) {
      final litter = Litter.fromMap(litterMap);
      bool needsUpdate = false;
      String newSire = litter.sire;
      String newDam = litter.dam;

      // Check if sire looks like a rabbit ID (e.g. "R-0001" or any ID format)
      // If sire != buckName and buckId exists, look up the actual name
      if (litter.buckId.isNotEmpty &&
          (litter.sire == litter.buckId || litter.sire.isEmpty)) {
        final buck = await getRabbit(litter.buckId);
        if (buck != null && buck.name.isNotEmpty) {
          newSire = buck.name;
          needsUpdate = true;
        }
      }

      // Check if dam looks like a rabbit ID
      if (litter.doeId.isNotEmpty &&
          (litter.dam == litter.doeId || litter.dam.isEmpty)) {
        final doe = await getRabbit(litter.doeId);
        if (doe != null && doe.name.isNotEmpty) {
          newDam = doe.name;
          needsUpdate = true;
        }
      }

      if (needsUpdate) {
        await db.update(
          'litters',
          {'sire': newSire, 'dam': newDam},
          where: 'id = ?',
          whereArgs: [litter.id],
        );
        print(
            '✅ Fixed sire/dam for litter ${litter.id}: sire=$newSire, dam=$newDam');
      }
    }
  }

  // ==================== TRANSACTIONS (FINANCE) ====================

  /// Clean up obsolete/stale pipeline tasks:
  /// - Deletes orphan pipeline tasks whose rabbitId doesn't exist
  /// - Deletes kindle/nestbox tasks if the rabbit is not pregnant/bred
  /// - Deletes wean tasks for litters that are weaned or non-existent
  /// - Deduplicates remaining pipeline tasks
  Future<int> cleanupStalePipelineTasks([Database? db]) async {
    final database = db ?? await this.database;
    await _ensureTasksIgnoredColumn(database);
    int removed = 0;

    // 1. Delete orphan tasks where rabbitId is not in rabbits table (and not litter linked)
    final orphanRabbits = await database.rawQuery('''
      SELECT id FROM tasks 
      WHERE (rabbitId IS NOT NULL AND rabbitId != '')
        AND (litterId IS NULL OR litterId = '')
        AND rabbitId NOT IN (SELECT id FROM rabbits)
    ''');
    for (final r in orphanRabbits) {
      await database.delete('tasks', where: 'id = ?', whereArgs: [r['id']]);
      removed++;
    }

    // 2. Delete orphan tasks with neither rabbitId nor litterId
    final orphanEmpty = await database.rawQuery('''
      SELECT id FROM tasks 
      WHERE (rabbitId IS NULL OR rabbitId = '')
        AND (litterId IS NULL OR litterId = '')
    ''');
    for (final r in orphanEmpty) {
      await database.delete('tasks', where: 'id = ?', whereArgs: [r['id']]);
      removed++;
    }

    // 3. Delete kindle / nestbox tasks for does that are no longer pregnant or bred
    final kindleNestTasks = await database.rawQuery('''
      SELECT t.id, t.rabbitId, r.status, r.lastBreedDate, r.dueDate
      FROM tasks t
      JOIN rabbits r ON t.rabbitId = r.id
      WHERE t.taskType IN ('kindle', 'nestbox') AND t.completed = 0
    ''');
    for (final row in kindleNestTasks) {
      final status = (row['status']?.toString() ?? '').toLowerCase();
      final lastBreedDate = row['lastBreedDate']?.toString();
      final isPregnantOrBred = status.contains('pregnant') ||
          status.contains('palpatedue') ||
          lastBreedDate != null;
      if (!isPregnantOrBred) {
        await database.delete('tasks', where: 'id = ?', whereArgs: [row['id']]);
        removed++;
      }
    }

    // 4. Delete palpation tasks for does that are no longer palpateDue or bred
    final palpTasks = await database.rawQuery('''
      SELECT t.id, t.rabbitId, r.status, r.lastBreedDate
      FROM tasks t
      JOIN rabbits r ON t.rabbitId = r.id
      WHERE t.taskType = 'palpation' AND t.completed = 0
    ''');
    for (final row in palpTasks) {
      final status = (row['status']?.toString() ?? '').toLowerCase();
      final lastBreedDate = row['lastBreedDate']?.toString();
      if (!status.contains('palpatedue') && lastBreedDate == null) {
        await database.delete('tasks', where: 'id = ?', whereArgs: [row['id']]);
        removed++;
      }
    }

    // 5. Delete wean tasks for litters that do not exist or are already weaned / archived
    final weanTasks = await database.rawQuery('''
      SELECT t.id, t.litterId
      FROM tasks t
      WHERE t.taskType = 'wean' AND (t.litterId IS NOT NULL AND t.litterId != '') AND t.completed = 0
    ''');
    for (final row in weanTasks) {
      final litterId = row['litterId']?.toString() ?? '';
      final litterRows = await database.query('litters', where: 'id = ?', whereArgs: [litterId]);
      if (litterRows.isEmpty) {
        await database.delete('tasks', where: 'id = ?', whereArgs: [row['id']]);
        removed++;
      } else {
        final status = (litterRows.first['status']?.toString() ?? '').toLowerCase();
        if (status == 'weaned' || status == 'archived') {
          await database.delete('tasks', where: 'id = ?', whereArgs: [row['id']]);
          removed++;
        }
      }
    }

    // 6. Deduplicate remaining pipeline tasks
    await _deduplicatePipelineTasks(database);

    if (removed > 0) {
      print('🧹 Cleaned up $removed obsolete pipeline tasks');
    }
    return removed;
  }

  /// Remove duplicate pipeline tasks — keeps only one task per litter+taskType or rabbit+taskType
  Future<void> _deduplicatePipelineTasks(Database db) async {
    int removed = 0;

    // Deduplicate by litterId + taskType (for wean tasks)
    final litterTasks = await db.rawQuery('''
      SELECT litterId, taskType, GROUP_CONCAT(id) as ids, COUNT(*) as cnt
      FROM tasks
      WHERE litterId IS NOT NULL AND litterId != ''
      GROUP BY litterId, taskType
      HAVING cnt > 1
    ''');

    for (final row in litterTasks) {
      final ids = (row['ids'] as String).split(',');
      // Keep the first one, delete the rest
      for (int i = 1; i < ids.length; i++) {
        await db.delete('tasks', where: 'id = ?', whereArgs: [ids[i]]);
        removed++;
      }
    }

    // Deduplicate by rabbitId + taskType (for palpation, kindle, etc.)
    final rabbitTasks = await db.rawQuery('''
      SELECT rabbitId, taskType, GROUP_CONCAT(id) as ids, COUNT(*) as cnt
      FROM tasks
      WHERE rabbitId IS NOT NULL AND rabbitId != '' AND (litterId IS NULL OR litterId = '')
      GROUP BY rabbitId, taskType
      HAVING cnt > 1
    ''');

    for (final row in rabbitTasks) {
      final ids = (row['ids'] as String).split(',');
      for (int i = 1; i < ids.length; i++) {
        await db.delete('tasks', where: 'id = ?', whereArgs: [ids[i]]);
        removed++;
      }
    }

    if (removed > 0) {
      print('🧹 Removed $removed duplicate pipeline tasks');
    }
  }

  /// Backfill missing pipeline tasks for existing rabbits/litters that were created
  /// without going through the breeding pipeline (e.g., added via Add Litter form).
  Future<void> backfillMissingPipelineTasks() async {
    final db = await database;
    int created = 0;

    // Clean up obsolete & duplicate pipeline tasks
    await cleanupStalePipelineTasks(db);

    // 1. Nursing litters without a wean task
    final litters = await db.query('litters');
    for (final litter in litters) {
      final status = (litter['status'] ?? '').toString().toLowerCase();
      if (status != 'nursing') continue;

      final litterId = litter['id']?.toString() ?? '';
      final doeId = litter['doeId']?.toString() ?? '';

      // Check if a wean task already exists for this litter (completed or not)
      final existing = await db.query(
        'tasks',
        where: 'litterId = ? AND taskType = ?',
        whereArgs: [litterId, 'wean'],
      );
      if (existing.isNotEmpty) continue;

      // Create wean task
      final weanDate = litter['weanDate']?.toString();
      final doe = await getRabbit(doeId);
      final weanWeeks = doe?.customWeanWeek ?? SettingsService.instance.weanAge;
      final dobStr = litter['dob']?.toString() ?? litter['kindleDate']?.toString();
      final dob = DateTime.tryParse(dobStr ?? '');
      final dueDate = (dob != null)
          ? dob.add(Duration(days: weanWeeks * 7)).toIso8601String()
          : (weanDate ?? DateTime.now().add(Duration(days: weanWeeks * 7)).toIso8601String());
      final aliveKits = litter['currentAlive'] ?? litter['aliveKits'] ?? 0;

      await insertTask({
        'id':
            'task_wean_backfill_${litterId}_${DateTime.now().millisecondsSinceEpoch}',
        'rabbitId': doeId,
        'litterId': litterId,
        'title': 'Wean Litter',
        'description': '$aliveKits kits ready for weaning',
        'taskType': 'wean',
        'dueDate': dueDate,
        'completed': 0,
        'createdAt': DateTime.now().toIso8601String(),
      });
      created++;
    }

    // 2. Does with palpateDue status but no palpation task
    final rabbits = await db.query('rabbits');
    for (final rabbit in rabbits) {
      final statusStr = rabbit['status']?.toString() ?? '';
      final rabbitId = rabbit['id']?.toString() ?? '';

      if (statusStr.contains('palpateDue')) {
        final existing = await db.query(
          'tasks',
          where: 'rabbitId = ? AND taskType = ?',
          whereArgs: [rabbitId, 'palpation'],
        );
        if (existing.isEmpty) {
          final palpDate = rabbit['palpationDate']?.toString() ??
              DateTime.now().toIso8601String();
          await insertTask({
            'id':
                'task_palp_backfill_${rabbitId}_${DateTime.now().millisecondsSinceEpoch}',
            'rabbitId': rabbitId,
            'title': 'Palpation Check',
            'description': 'Pregnancy check',
            'taskType': 'palpation',
            'dueDate': palpDate,
            'completed': 0,
            'createdAt': DateTime.now().toIso8601String(),
          });
          created++;
        }
      } else if (statusStr.contains('pregnant')) {
        // Does marked pregnant but no kindle task
        final existing = await db.query(
          'tasks',
          where: 'rabbitId = ? AND taskType IN (?, ?)',
          whereArgs: [rabbitId, 'kindle', 'nestbox'],
        );
        if (existing.isEmpty) {
          final dueDate = rabbit['dueDate']?.toString() ??
              DateTime.now().add(Duration(days: 31)).toIso8601String();
          await insertTask({
            'id':
                'task_kindle_backfill_${rabbitId}_${DateTime.now().millisecondsSinceEpoch}',
            'rabbitId': rabbitId,
            'title': 'Expected Kindle',
            'description': 'Due date for birth',
            'taskType': 'kindle',
            'dueDate': dueDate,
            'completed': 0,
            'createdAt': DateTime.now().toIso8601String(),
          });
          created++;
        }
      }
    }

    if (created > 0) {
      print('✅ Backfilled $created missing pipeline tasks');
    }
  }

  /// Removes duplicate kit sale transactions if multiple entries refer to the same kit
  Future<void> deduplicateKitTransactions() async {
    final db = await database;
    final allTxnsData = await db.query('transactions');
    final allTxns = allTxnsData.map((m) => finance_model.Transaction.fromMap(m)).toList();

    // Map of key -> List<Transaction>
    final Map<String, List<finance_model.Transaction>> kitGroups = {};

    for (final txn in allTxns) {
      if (txn.type != finance_model.TransactionType.income) continue;

      String? litterId = txn.litterId;
      String? kitId = txn.kitId;

      if ((litterId == null || kitId == null) && txn.description != null) {
        final match = RegExp(r'(?:Sold Kit|Kit)?\s*([A-Za-z0-9_\-]+)[-\s]+([0-9]+|K-[0-9]+)', caseSensitive: false)
            .firstMatch(txn.description!);
        if (match != null) {
          litterId ??= match.group(1);
          kitId ??= match.group(2);
        }
      }

      if (litterId != null && kitId != null) {
        final cleanKit = kitId.replaceAll('K-', '').trim();
        final key = '${litterId.trim().toUpperCase()}_$cleanKit';
        kitGroups.putIfAbsent(key, () => []).add(txn);
      }
    }

    for (final entry in kitGroups.entries) {
      final list = entry.value;
      if (list.length > 1) {
        // Sort to keep the best one (prioritize non-backfill or one with notes/buyerInfo/color, then latest)
        list.sort((a, b) {
          int scoreA = (a.buyerInfo != null && a.buyerInfo!.isNotEmpty ? 3 : 0) +
                       (a.notes != null && a.notes!.isNotEmpty ? 2 : 0) +
                       (a.kitColor != null && a.kitColor!.isNotEmpty ? 2 : 0) +
                       (a.kitSex != null && a.kitSex!.isNotEmpty ? 1 : 0) +
                       (!a.id.startsWith('txn_backfill') ? 2 : 0);
          int scoreB = (b.buyerInfo != null && b.buyerInfo!.isNotEmpty ? 3 : 0) +
                       (b.notes != null && b.notes!.isNotEmpty ? 2 : 0) +
                       (b.kitColor != null && b.kitColor!.isNotEmpty ? 2 : 0) +
                       (b.kitSex != null && b.kitSex!.isNotEmpty ? 1 : 0) +
                       (!b.id.startsWith('txn_backfill') ? 2 : 0);
          if (scoreA != scoreB) return scoreB.compareTo(scoreA);
          return b.createdAt.compareTo(a.createdAt);
        });

        // Merge missing fields into the keeper
        final keeper = list.first;
        final updatedKeeper = keeper.copyWith(
          buyerInfo: keeper.buyerInfo ?? list.firstWhere((t) => t.buyerInfo != null, orElse: () => keeper).buyerInfo,
          notes: keeper.notes ?? list.firstWhere((t) => t.notes != null, orElse: () => keeper).notes,
          kitColor: keeper.kitColor ?? list.firstWhere((t) => t.kitColor != null, orElse: () => keeper).kitColor,
          kitSex: keeper.kitSex ?? list.firstWhere((t) => t.kitSex != null, orElse: () => keeper).kitSex,
        );
        await db.update('transactions', updatedKeeper.toMap(), where: 'id = ?', whereArgs: [keeper.id]);

        // Delete the duplicate transactions
        for (int i = 1; i < list.length; i++) {
          final dup = list[i];
          await db.delete('transactions', where: 'id = ?', whereArgs: [dup.id]);
          print('🗑️ Removed duplicate kit transaction: ${dup.id} (${dup.description})');
        }
      }
    }
  }

  Future<finance_model.Transaction?> getTransactionForKit(String litterId, String kitId) async {
    final db = await database;
    final cleanKitId = kitId.replaceAll('K-', '').trim();
    final maps = await db.query(
      'transactions',
      where: 'litterId = ? OR description LIKE ?',
      whereArgs: [litterId, '%$litterId%'],
    );
    for (final map in maps) {
      final txn = finance_model.Transaction.fromMap(map);
      final tKitId = txn.kitId?.replaceAll('K-', '').trim();
      final desc = txn.description ?? '';
      if (tKitId == cleanKitId ||
          desc.contains('$litterId-$kitId') ||
          desc.contains('$litterId-$cleanKitId') ||
          desc.contains('$litterId K-$cleanKitId')) {
        return txn;
      }
    }
    return null;
  }

  /// Backfill finance transactions for sold kits and sold rabbits that are missing transactions.
  /// This handles data created before the sell flow was fixed to auto-create transactions.
  Future<void> backfillSoldTransactionsFix() async {
    final db = await database;

    // First: clean up any existing duplicate kit transactions
    await deduplicateKitTransactions();

    // 1. Backfill sold KITS from litters
    final littersData = await db.query('litters');
    for (final litterMap in littersData) {
      final litter = Litter.fromMap(litterMap);
      for (final kit in litter.kits) {
        if (kit.status == 'Sold' && kit.price != null && kit.price! > 0) {
          final existing = await getTransactionForKit(litter.id, kit.id.toString());
          if (existing == null) {
            final transaction = finance_model.Transaction(
              id: 'txn_backfill_kit_${litter.id}_${kit.id}',
              type: finance_model.TransactionType.income,
              category: finance_model.TransactionCategory.soldKit,
              amount: kit.price!,
              date: DateTime.now(),
              description: 'Sold Kit ${litter.id}-${kit.id}',
              notes: kit.details?.isNotEmpty == true ? kit.details : null,
              linkType: finance_model.LinkType.litter,
              litterId: litter.id,
              kitId: kit.id.toString(),
              kitColor: kit.color,
              kitSex: kit.sex,
              buyerInfo: kit.details?.replaceFirst('Sold to ', '')?.replaceFirst('Buyer: ', ''),
            );
            await db.insert('transactions', transaction.toMap(),
                conflictAlgorithm: ConflictAlgorithm.ignore);
            print(
                '✅ Backfilled transaction for sold kit ${litter.id}-${kit.id}: ${kit.price}');
          }
        }
      }
    }

    // 2. Backfill sold RABBITS
    final soldRabbits = await db.query(
      'rabbits',
      where: 'archiveReason = ? AND salePrice IS NOT NULL AND salePrice > 0',
      whereArgs: ['ArchiveReason.sold'],
    );
    for (final rabbitMap in soldRabbits) {
      final rabbitId = rabbitMap['id'] as String;
      final salePrice = (rabbitMap['salePrice'] as num).toDouble();
      final rabbitName = rabbitMap['name'] as String? ?? rabbitId;
      final buyerInfo = rabbitMap['buyerInfo'] as String?;

      // Check if a transaction already exists for this rabbit sale
      final existing = await db.query(
        'transactions',
        where: 'rabbitId = ?',
        whereArgs: [rabbitId],
      );
      if (existing.isEmpty) {
        final transaction = finance_model.Transaction(
          id: 'txn_backfill_rabbit_$rabbitId',
          type: finance_model.TransactionType.income,
          category: finance_model.TransactionCategory.soldKit,
          amount: salePrice,
          date: rabbitMap['archiveDate'] != null
              ? DateTime.parse(rabbitMap['archiveDate'] as String)
              : DateTime.now(),
          description: 'Sold $rabbitName ($rabbitId)',
          notes: buyerInfo != null ? 'Buyer: $buyerInfo' : null,
          linkType: finance_model.LinkType.rabbit,
          rabbitId: rabbitId,
          buyerInfo: buyerInfo,
        );
        await db.insert('transactions', transaction.toMap(),
            conflictAlgorithm: ConflictAlgorithm.ignore);
        print('✅ Backfilled transaction for sold rabbit $rabbitId: $salePrice');
      }
    }
  }

  Future<void> insertTransaction(finance_model.Transaction transaction) async {
    final db = await database;
    await db.insert('transactions', transaction.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace);
    print(
        '✅ Inserted transaction: ${transaction.categoryName} - \$${transaction.amount}');
  }

  Future<void> updateTransaction(finance_model.Transaction transaction) async {
    final db = await database;
    await db.update(
      'transactions',
      transaction.toMap(),
      where: 'id = ?',
      whereArgs: [transaction.id],
    );
    print('✅ Updated transaction: ${transaction.id}');
  }

  Future<void> deleteTransaction(String id) async {
    final db = await database;
    
    // Get transaction details first
    final List<Map<String, dynamic>> maps = await db.query(
      'transactions',
      where: 'id = ?',
      whereArgs: [id],
    );
    
    if (maps.isNotEmpty) {
      final rawMap = maps.first;
      final txn = finance_model.Transaction.fromMap(rawMap);
      
      String? targetLitterId = txn.litterId ?? rawMap['litterId']?.toString();
      String? targetKitId = txn.kitId ?? rawMap['kitId']?.toString();
      
      if (targetLitterId == null && txn.description != null) {
        final match = RegExp(r'Sold Kit ([A-Za-z0-9_\-]+)-([A-Za-z0-9_\-]+)', caseSensitive: false).firstMatch(txn.description!);
        if (match != null) {
          targetLitterId = match.group(1);
          targetKitId = match.group(2);
        }
      }
      
      // If it is a sold kit transaction
      final bool isKitSale = (txn.category == finance_model.TransactionCategory.soldKit ||
                             txn.category == finance_model.TransactionCategory.litterSale ||
                             txn.linkType == finance_model.LinkType.litter ||
                             txn.linkType == finance_model.LinkType.kit ||
                             (txn.description != null && txn.description!.toLowerCase().contains('kit'))) &&
                             targetLitterId != null && targetKitId != null;

      if (isKitSale) {
        // Find litter
        final litterList = await db.query('litters', where: 'id = ?', whereArgs: [targetLitterId]);
        if (litterList.isNotEmpty) {
          final litter = Litter.fromMap(litterList.first);
          final dob = litter.kindleDate ?? litter.dob;
          final int ageDays = dob != null
              ? DateTime.now().difference(dob).inDays
              : litter.ageDays;
          final String restoredStatus = ageDays >= 49 ? 'Weaned' : 'Nursing';

          bool isMatch(String kId, String targetId) {
            if (kId.toLowerCase() == targetId.toLowerCase()) return true;
            final num1 = kId.replaceAll(RegExp(r'[^0-9]'), '');
            final num2 = targetId.replaceAll(RegExp(r'[^0-9]'), '');
            return num1.isNotEmpty && num1 == num2;
          }

          final updatedKits = litter.kits.map((k) {
            if (isMatch(k.id, targetKitId!)) {
              final cleanDetails = (k.details != null && (k.details!.toLowerCase().contains('sold to') || k.details!.toLowerCase().startsWith('sold'))) ? null : k.details;
              return k.copyWith(status: restoredStatus, price: null, details: cleanDetails);
            }
            return k;
          }).toList();

          final aliveCount = updatedKits.where((k) =>
            !k.isArchived &&
            k.status.toLowerCase() != 'dead' &&
            k.status.toLowerCase() != 'died' &&
            k.status.toLowerCase() != 'fostered'
          ).length;

          final updatedLitter = litter.copyWith(
            kits: updatedKits,
            aliveKits: aliveCount,
            status: (litter.status.toLowerCase() == 'sold' || litter.status.toLowerCase() == 'archived') ? restoredStatus : litter.status,
          );

          await db.update(
            'litters',
            updatedLitter.toMap(),
            where: 'id = ?',
            whereArgs: [litter.id],
          );
          print('🔄 Restored Kit ${litter.id}-$targetKitId status to $restoredStatus due to sale transaction deletion.');

          // Restore doe nursing status if needed
          if (litter.doeId.isNotEmpty) {
            await restoreDoeNursingStatus(litter.doeId, updatedLitter);
          }
        }
      }
      
      // If it is a sold adult rabbit transaction
      if (txn.category == finance_model.TransactionCategory.soldKit && txn.litterId == null && txn.rabbitId != null) {
        // Update rabbit to be active again
        await db.update(
          'rabbits',
          {
            'status': 'RabbitStatus.active',
            'archiveReason': null,
            'salePrice': null,
            'archiveDate': null,
          },
          where: 'id = ?',
          whereArgs: [txn.rabbitId],
        );
        print('🔄 Restored Rabbit ${txn.rabbitId} status to active due to sale transaction deletion.');
      }
    }
    
    await db.delete('transactions', where: 'id = ?', whereArgs: [id]);
    print('🗑️ Deleted transaction: $id');
    notifyDataChanged();
  }

  Future<void> restoreDoeNursingStatus(String doeId, Litter litter) async {
    try {
      final db = await database;
      final rabbitMap = await db.query('rabbits', where: 'id = ?', whereArgs: [doeId]);
      if (rabbitMap.isNotEmpty) {
        final rStatus = rabbitMap.first['status']?.toString() ?? '';
        if (!rStatus.toLowerCase().contains('archived')) {
          await db.update(
            'rabbits',
            {
              'status': RabbitStatus.nursing.toString(),
              'kindleDate': (litter.kindleDate ?? litter.dob)?.toIso8601String(),
              'weanDate': litter.weanDate?.toIso8601String(),
              'currentLitterSize': litter.aliveKits,
              'updatedAt': DateTime.now().toIso8601String(),
            },
            where: 'id = ?',
            whereArgs: [doeId],
          );
          print('🐰 Restored Doe $doeId status to NURSING after transaction/foster revert.');
        }
      }
    } catch (e) {
      print('⚠️ Error in restoreDoeNursingStatus: $e');
    }
  }

  Future<List<finance_model.Transaction>> getAllTransactions() async {
    final db = await database;
    final List<Map<String, dynamic>> maps =
        await db.query('transactions', orderBy: 'date DESC');
    return List.generate(
        maps.length, (i) => finance_model.Transaction.fromMap(maps[i]));
  }

  Future<finance_model.Transaction?> getTransactionById(String id) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'transactions',
      where: 'id = ?',
      whereArgs: [id],
    );
    if (maps.isEmpty) return null;
    return finance_model.Transaction.fromMap(maps.first);
  }

  Future<List<finance_model.Transaction>> getTransactionsByDateRange(
      DateTime start, DateTime end) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'transactions',
      where: 'date >= ? AND date <= ?',
      whereArgs: [start.toIso8601String(), end.toIso8601String()],
      orderBy: 'date DESC',
    );
    return List.generate(
        maps.length, (i) => finance_model.Transaction.fromMap(maps[i]));
  }

  Future<List<finance_model.Transaction>> getTransactionsByRabbit(
      String rabbitId) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'transactions',
      where: 'rabbitId = ?',
      whereArgs: [rabbitId],
      orderBy: 'date DESC',
    );
    return List.generate(
        maps.length, (i) => finance_model.Transaction.fromMap(maps[i]));
  }

  Future<List<finance_model.Transaction>> getTransactionsByLitter(
      String litterId) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'transactions',
      where: 'litterId = ?',
      whereArgs: [litterId],
      orderBy: 'date DESC',
    );
    return List.generate(
        maps.length, (i) => finance_model.Transaction.fromMap(maps[i]));
  }

  Future<List<finance_model.Transaction>> getTransactionsByCategory(
      finance_model.TransactionCategory category) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'transactions',
      where: 'category = ?',
      whereArgs: [category.toString()],
      orderBy: 'date DESC',
    );
    return List.generate(
        maps.length, (i) => finance_model.Transaction.fromMap(maps[i]));
  }

  Future<List<finance_model.Transaction>> getTransactionsByType(
      finance_model.TransactionType type) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'transactions',
      where: 'type = ?',
      whereArgs: [type.toString()],
      orderBy: 'date DESC',
    );
    return List.generate(
        maps.length, (i) => finance_model.Transaction.fromMap(maps[i]));
  }

  Future<List<finance_model.Transaction>> getTransactionsByBatch(
      String batchId) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'transactions',
      where: 'batchId = ?',
      whereArgs: [batchId],
      orderBy: 'date DESC',
    );
    return List.generate(
        maps.length, (i) => finance_model.Transaction.fromMap(maps[i]));
  }

  Future<Map<String, double>> getFinanceSummary(
      {DateTime? start, DateTime? end}) async {
    final transactions = start != null && end != null
        ? await getTransactionsByDateRange(start, end)
        : await getAllTransactions();

    double income = 0;
    double expense = 0;

    for (var t in transactions) {
      if (t.type == finance_model.TransactionType.income) {
        income += t.amount;
      } else {
        expense += t.amount;
      }
    }

    return {
      'income': income,
      'expense': expense,
      'net': income - expense,
    };
  }

  Future<Map<String, double>> getFinanceSummaryByMonth(
      int year, int month) async {
    final start = DateTime(year, month, 1);
    final end = DateTime(year, month + 1, 0, 23, 59, 59);
    return await getFinanceSummary(start: start, end: end);
  }

  Future<Map<finance_model.TransactionCategory, double>> getCategorySummary({
    DateTime? start,
    DateTime? end,
    finance_model.TransactionType? type,
  }) async {
    var transactions = start != null && end != null
        ? await getTransactionsByDateRange(start, end)
        : await getAllTransactions();

    if (type != null) {
      transactions = transactions.where((t) => t.type == type).toList();
    }

    Map<finance_model.TransactionCategory, double> summary = {};

    for (var t in transactions) {
      summary[t.category] = (summary[t.category] ?? 0) + t.amount;
    }

    return summary;
  }

  Future<double> getTotalByRabbit(String rabbitId) async {
    final transactions = await getTransactionsByRabbit(rabbitId);
    double total = 0;
    for (var t in transactions) {
      if (t.type == finance_model.TransactionType.income) {
        total += t.amount;
      } else {
        total -= t.amount;
      }
    }
    return total;
  }

  Future<double> getTotalByLitter(String litterId) async {
    final transactions = await getTransactionsByLitter(litterId);
    double total = 0;
    for (var t in transactions) {
      if (t.type == finance_model.TransactionType.income) {
        total += t.amount;
      } else {
        total -= t.amount;
      }
    }
    return total;
  }

  // ==================== SCHEDULED TASKS CRUD ====================

  /// Ensure scheduled_tasks table exists with all columns including completedAt
  Future<void> _ensureScheduledTasksTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS scheduled_tasks(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        category TEXT NOT NULL,
        frequency TEXT NOT NULL,
        linkType TEXT NOT NULL,
        linkedEntities TEXT,
        dueDate TEXT NOT NULL,
        createdAt TEXT NOT NULL,
        completedAt TEXT
      )
    ''');
    // Also try adding the column if table existed without it
    try {
      await db
          .execute('ALTER TABLE scheduled_tasks ADD COLUMN completedAt TEXT');
    } catch (_) {}
    // Day of the month the task was first set for (keeps month-end tasks from drifting)
    try {
      await db
          .execute('ALTER TABLE scheduled_tasks ADD COLUMN anchorDay INTEGER');
    } catch (_) {}
  }

  /// Cleanup tasks completed before today:
  /// - One-time: delete
  /// - Recurring: reschedule to next due date and clear completedAt
  Future<void> cleanupCompletedScheduledTasks() async {
    final db = await database;
    await _ensureScheduledTasksTable(db);

    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day).toIso8601String();

    // Get all tasks completed before today
    final completed = await db.query(
      'scheduled_tasks',
      where: 'completedAt IS NOT NULL AND completedAt < ?',
      whereArgs: [todayStart],
    );

    for (final task in completed) {
      final id = task['id'] as int;
      final frequency = task['frequency']?.toString() ?? 'Once';

      if (frequency == 'Once' || frequency == 'One-time') {
        // One-time task completed yesterday or before → delete
        await db.delete('scheduled_tasks', where: 'id = ?', whereArgs: [id]);
      } else {
        // Recurring task → advance due date past today, clear completedAt
        final currentDue =
            DateTime.tryParse(task['dueDate']?.toString() ?? '') ?? now;
        final int anchorDay = (task['anchorDay'] as int?) ?? currentDue.day;
        DateTime nextDue = _calculateNextRecurringDate(frequency, currentDue, anchorDay: anchorDay);
        // Keep advancing until nextDue is today or later
        while (nextDue.isBefore(DateTime(now.year, now.month, now.day))) {
          nextDue = _calculateNextRecurringDate(frequency, nextDue, anchorDay: anchorDay);
        }
        await db.update(
          'scheduled_tasks',
          {'dueDate': nextDue.toIso8601String(), 'completedAt': null, 'anchorDay': anchorDay},
          where: 'id = ?',
          whereArgs: [id],
        );
      }
    }

    // Also cleanup pipeline tasks completed before today
    await _ensureTasksIgnoredColumn(db);
    await db.delete(
      'tasks',
      where: 'completed = 1 AND completedAt IS NOT NULL AND completedAt < ?',
      whereArgs: [todayStart],
    );

    if (completed.isNotEmpty) {
      print(
          '✅ Cleaned up ${completed.length} completed scheduled tasks from previous days');
    }
  }

  DateTime _calculateNextRecurringDate(String frequency, DateTime from, {int? anchorDay}) {
    // Adds months without spilling into the following month: a task set for
    // the 31st lands on the last day of shorter months (Feb 28/29, Apr 30...)
    // and returns to the 31st when the month has one.
    DateTime addMonths(int months) {
      final int wantedDay = anchorDay ?? from.day;
      final first = DateTime(from.year, from.month + months, 1);
      final int lastDay = DateTime(first.year, first.month + 1, 0).day;
      return DateTime(first.year, first.month, wantedDay > lastDay ? lastDay : wantedDay,
          from.hour, from.minute);
    }

    switch (frequency) {
      case 'Daily':
        return from.add(const Duration(days: 1));
      case 'Weekly':
      case 'Weekly Starting':
        return from.add(const Duration(days: 7));
      case 'Bi-Weekly':
      case 'Fortnightly':
      case 'Fortnightly Starting':
        return from.add(const Duration(days: 14));
      case 'Monthly':
      case 'Monthly Starting':
        return addMonths(1);
      case '2 Months starting':
        return addMonths(2);
      case '3 Months starting':
      case 'Quarterly':
        return addMonths(3);
      case '4 Months starting':
        return addMonths(4);
      case '6 Months starting':
      case 'Semi-Annually':
      case 'Semi Annually starting':
      case 'Semi-Annual':
        return addMonths(6);
      case 'Annually':
      case 'Annual':
      case 'Yearly':
        return addMonths(12);
      default:
        return from.add(const Duration(days: 7));
    }
  }

  /// Mark a scheduled task as completed (keeps it visible until day ends)
  Future<void> markScheduledTaskCompleted(int id) async {
    final db = await database;
    await db.update(
      'scheduled_tasks',
      {'completedAt': DateTime.now().toIso8601String()},
      where: 'id = ?',
      whereArgs: [id],
    );

    try {
      final rows = await db.query('scheduled_tasks', where: 'id = ?', whereArgs: [id]);
      if (rows.isNotEmpty) {
        final t = rows.first;
        final rIds = <String>[];
        final entities = t['linkedEntities'] != null
            ? (t['linkedEntities'] is String ? json.decode(t['linkedEntities'] as String) : t['linkedEntities'])
            : [];
        if (entities is List) {
          for (var e in entities) {
            final rId = e is Map ? e['id']?.toString() : e?.toString();
            if (rId != null && rId.isNotEmpty && !rIds.contains(rId)) rIds.add(rId);
          }
        }
        await _recordHealthIfApplicable(
          category: t['category']?.toString(),
          taskName: t['name']?.toString() ?? t['task']?.toString(),
          rabbitIds: rIds,
        );
      }
    } catch (_) {}
  }

  /// Unmark a scheduled task as completed (user unchecked the box)
  Future<void> unmarkScheduledTaskCompleted(int id) async {
    final db = await database;
    await db.update(
      'scheduled_tasks',
      {'completedAt': null},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<int> insertScheduledTask(Map<String, dynamic> task) async {
    final db = await database;
    await _ensureScheduledTasksTable(db);

    final Map<String, dynamic> taskData = {
      'name': task['name'] ?? task['task'] ?? 'Unknown Task',
      'category': task['category'] ?? 'Operations',
      'frequency': task['frequency'] ?? 'Weekly',
      'linkType': task['linkType'] ?? 'unlinked',
      'linkedEntities': task['linkedEntities'] is String
          ? task['linkedEntities']
          : json.encode(task['linkedEntities'] ?? []),
      'dueDate': task['dueDate'] ??
          _calculateNextDueDate(task['frequency'] ?? 'Weekly'),
      'createdAt': task['createdAt'] ?? DateTime.now().toIso8601String(),
    };

    final id = await db.insert('scheduled_tasks', taskData);
    print('✅ Inserted scheduled task: ${taskData['name']} with id: $id');
    return id;
  }

  String _calculateNextDueDate(String frequency) {
    final now = DateTime.now();
    DateTime dueDate;

    // ✅ Set initial due date to TODAY so tasks appear immediately
    // The frequency determines when the NEXT occurrence will be after completion
    switch (frequency) {
      case 'Daily':
        dueDate = now;
        break;
      case 'Weekly':
        dueDate = now; // Show today, next occurrence in 7 days after completion
        break;
      case 'Bi-Weekly':
        dueDate =
            now; // Show today, next occurrence in 14 days after completion
        break;
      case 'Monthly':
        dueDate =
            now; // Show today, next occurrence in 1 month after completion
        break;
      case 'Once':
      case 'One-time':
        dueDate = now;
        break;
      default:
        dueDate = now;
    }

    return dueDate.toIso8601String();
  }

  /// Deduplicate scheduled tasks with identical name, frequency, linkType, and linkedEntities
  Future<int> cleanupDuplicateScheduledTasks([Database? db]) async {
    final database = db ?? await this.database;
    await _ensureScheduledTasksTable(database);

    final tasks = await database.query('scheduled_tasks', orderBy: 'id ASC');
    final seen = <String, int>{};
    final toDelete = <int>[];

    for (final task in tasks) {
      final id = task['id'] as int;
      final name = (task['name']?.toString() ?? task['task']?.toString() ?? '').trim().toLowerCase();
      final frequency = (task['frequency']?.toString() ?? '').trim().toLowerCase();
      final linkType = (task['linkType']?.toString() ?? '').trim().toLowerCase();

      String entityKey = '';
      try {
        final rawEntities = task['linkedEntities'];
        if (rawEntities != null && rawEntities.toString().isNotEmpty) {
          final decoded = rawEntities is String ? json.decode(rawEntities) : rawEntities;
          if (decoded is List) {
            final ids = decoded.map((e) => e is Map ? (e['id']?.toString() ?? '') : e.toString()).toList()..sort();
            entityKey = ids.join(',');
          }
        }
      } catch (_) {}

      final signature = '$name|$frequency|$linkType|$entityKey';
      if (seen.containsKey(signature)) {
        toDelete.add(id);
      } else {
        seen[signature] = id;
      }
    }

    for (final id in toDelete) {
      await database.delete('scheduled_tasks', where: 'id = ?', whereArgs: [id]);
    }

    if (toDelete.isNotEmpty) {
      print('🧹 Cleaned up ${toDelete.length} duplicate scheduled tasks');
    }
    return toDelete.length;
  }

  Future<List<Map<String, dynamic>>> getAllScheduledTasks() async {
    final db = await database;
    await _ensureScheduledTasksTable(db);
    await cleanupDuplicateScheduledTasks(db);

    final List<Map<String, dynamic>> maps = await db.query(
      'scheduled_tasks',
      orderBy: 'dueDate ASC',
    );

    print('📋 getAllScheduledTasks: Found ${maps.length} tasks in database');

    return maps.map((task) {
      return {
        'id': task['id'],
        'task': task['name'],
        'name': task['name'],
        'category': task['category'],
        'frequency': task['frequency'],
        'linkType': task['linkType'],
        'linkedEntities': task['linkedEntities'] != null
            ? json.decode(task['linkedEntities'] as String)
            : [],
        'dueDate': task['dueDate'],
        'createdAt': task['createdAt'],
        'completedAt': task['completedAt'],
      };
    }).toList();
  }

  Future<void> deleteScheduledTask(int id) async {
    final db = await database;
    await db.delete(
      'scheduled_tasks',
      where: 'id = ?',
      whereArgs: [id],
    );
    print('✅ Deleted scheduled task with id: $id');
  }

  Future<List<Map<String, dynamic>>> getTasksDueToday(
      {bool snowballEffect = true}) async {
    final db = await database;
    await _ensureScheduledTasksTable(db);

    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day);
    final todayEnd = DateTime(now.year, now.month, now.day, 23, 59, 59);

    // Include tasks due today (and overdue if snowball is on) that are NOT completed,
    // PLUS tasks completed today (so they stay visible with a checkmark)
    final List<Map<String, dynamic>> maps;
    if (snowballEffect) {
      // Snowball ON: show overdue + today
      maps = await db.query(
        'scheduled_tasks',
        where: 'dueDate <= ? AND (completedAt IS NULL OR completedAt >= ?)',
        whereArgs: [
          todayEnd.toIso8601String(),
          todayStart.toIso8601String(),
        ],
        orderBy: 'dueDate ASC',
      );
    } else {
      // Snowball OFF: only show tasks due today (not overdue)
      maps = await db.query(
        'scheduled_tasks',
        where:
            'dueDate >= ? AND dueDate <= ? AND (completedAt IS NULL OR completedAt >= ?)',
        whereArgs: [
          todayStart.toIso8601String(),
          todayEnd.toIso8601String(),
          todayStart.toIso8601String(),
        ],
        orderBy: 'dueDate ASC',
      );
    }

    print('📋 getTasksDueToday: Found ${maps.length} tasks due today/overdue');

    return maps.map((task) {
      return {
        'id': task['id'],
        'task': task['name'],
        'name': task['name'],
        'category': task['category'],
        'frequency': task['frequency'],
        'linkType': task['linkType'],
        'linkedEntities': task['linkedEntities'] != null
            ? json.decode(task['linkedEntities'] as String)
            : [],
        'dueDate': task['dueDate'],
        'createdAt': task['createdAt'],
        'completedAt': task['completedAt'],
      };
    }).toList();
  }

  Future<List<Map<String, dynamic>>> getUpcomingScheduledTasks() async {
    final db = await database;
    await _ensureScheduledTasksTable(db);

    final now = DateTime.now();
    final todayEnd = DateTime(now.year, now.month, now.day, 23, 59, 59);

    final todayStart = DateTime(now.year, now.month, now.day).toIso8601String();

    final List<Map<String, dynamic>> maps = await db.query(
      'scheduled_tasks',
      where: 'dueDate > ? AND (completedAt IS NULL OR completedAt >= ?)',
      whereArgs: [
        todayEnd.toIso8601String(),
        todayStart,
      ],
      orderBy: 'dueDate ASC',
    );

    return maps.map((task) {
      return {
        'id': task['id'],
        'task': task['name'],
        'name': task['name'],
        'category': task['category'],
        'frequency': task['frequency'],
        'linkType': task['linkType'],
        'linkedEntities': task['linkedEntities'] != null
            ? json.decode(task['linkedEntities'] as String)
            : [],
        'dueDate': task['dueDate'],
        'createdAt': task['createdAt'],
        'completedAt': task['completedAt'],
      };
    }).toList();
  }

  Future<void> updateScheduledTaskDueDate(int id, String newDueDate) async {
    final db = await database;
    await db.update(
      'scheduled_tasks',
      {'dueDate': newDueDate},
      where: 'id = ?',
      whereArgs: [id],
    );
    print('✅ Updated due date for scheduled task id: $id');
  }

  /// Get all scheduled tasks linked to a specific rabbit by ID.
  /// Returns tasks where linkType='rabbit' and linkedEntities contains the rabbitId.
  Future<List<Map<String, dynamic>>> getScheduledTasksByRabbit(
      String rabbitId) async {
    final db = await database;
    await _ensureScheduledTasksTable(db);

    // Get all tasks that are linked to rabbits
    final List<Map<String, dynamic>> rabbitTasks = await db.query(
      'scheduled_tasks',
      where: "linkType = 'rabbit'",
      orderBy: 'dueDate ASC',
    );

    // Filter to only tasks whose linkedEntities contain this rabbit's ID
    final filtered = rabbitTasks.where((task) {
      try {
        final entities = task['linkedEntities'] != null
            ? (task['linkedEntities'] is String ? json.decode(task['linkedEntities'] as String) : task['linkedEntities'])
            : [];
        if (entities is List) {
          return entities.any((e) {
            if (e is Map) return e['id']?.toString() == rabbitId.toString();
            if (e is String) return e.toString() == rabbitId.toString();
            return false;
          });
        }
      } catch (_) {}
      return false;
    }).toList();

    // Also get litter-linked tasks where this rabbit is the doe
    final litterTasks = await db.query(
      'scheduled_tasks',
      where: "linkType = 'litter'",
      orderBy: 'dueDate ASC',
    );

    // Find litters belonging to this rabbit (as doe)
    final litters =
        await db.query('litters', where: 'doeId = ?', whereArgs: [rabbitId]);
    final litterIds = litters
        .map((l) => l['id']?.toString())
        .where((id) => id != null)
        .toSet();

    final litterFiltered = litterTasks.where((task) {
      try {
        final entities = task['linkedEntities'] != null
            ? (task['linkedEntities'] is String ? json.decode(task['linkedEntities'] as String) : task['linkedEntities'])
            : [];
        if (entities is List) {
          return entities.any((e) {
            if (e is Map) return litterIds.contains(e['id']?.toString());
            if (e is String) return litterIds.contains(e.toString());
            return false;
          });
        }
      } catch (_) {}
      return false;
    }).toList();

    final allFiltered = [...filtered, ...litterFiltered];

    print(
        '📋 getScheduledTasksByRabbit($rabbitId): Found ${filtered.length} rabbit-linked + ${litterFiltered.length} litter-linked tasks');

    return allFiltered.map((task) {
      return {
        'id': task['id'],
        'task': task['name'],
        'name': task['name'],
        'category': task['category'],
        'frequency': task['frequency'],
        'linkType': task['linkType'],
        'linkedEntities': task['linkedEntities'] != null
            ? json.decode(task['linkedEntities'] as String)
            : [],
        'dueDate': task['dueDate'],
        'createdAt': task['createdAt'],
        'completedAt': task['completedAt'],
      };
    }).toList();
  }

  // ==================== TASK DIRECTORY ====================

  Future<void> _ensureTaskDirectoryTable() async {
    final db = await database;
    await db.execute('''
      CREATE TABLE IF NOT EXISTS task_directory(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        category TEXT NOT NULL,
        createdAt TEXT NOT NULL
      )
    ''');
  }

  Future<int> insertTaskDirectoryItem(String name, String category) async {
    await _ensureTaskDirectoryTable();
    final db = await database;
    final id = await db.insert('task_directory', {
      'name': name,
      'category': category,
      'createdAt': DateTime.now().toIso8601String(),
    });
    print('✅ Inserted task directory item: $name ($category)');
    return id;
  }

  Future<List<Map<String, dynamic>>> getAllTaskDirectoryItems() async {
    await _ensureTaskDirectoryTable();
    await seedDefaultTaskDirectoryIfEmpty();
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'task_directory',
      orderBy: 'category ASC, id ASC',
    );
    return maps;
  }

  Future<void> seedDefaultTaskDirectoryIfEmpty() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final alreadySeeded = prefs.getBool('task_directory_seeded_defaults_v2') ?? false;
      if (alreadySeeded) return;

      final db = await database;
      final existing = await db.query('task_directory');
      final existingNames = existing
          .map((e) => '${(e['name'] as String).trim().toLowerCase()}_${(e['category'] as String).trim().toLowerCase()}')
          .toSet();

      final defaults = [
        {'name': 'Clean Trays', 'category': 'Operations'},
        {'name': 'Top Off Feed', 'category': 'Operations'},
        {'name': 'Check Water', 'category': 'Operations'},
        {'name': 'Deep Clean', 'category': 'Operations'},
        {'name': 'Cage Maintenance', 'category': 'Operations'},
        {'name': 'Nail Trim', 'category': 'Health'},
        {'name': 'Deworm', 'category': 'Health'},
        {'name': 'Coccidiosis Med', 'category': 'Health'},
        {'name': 'Teeth Check', 'category': 'Health'},
        {'name': 'Weight Check', 'category': 'Health'},
        {'name': 'Palpation', 'category': 'Breeding'},
        {'name': 'Add Nest Box', 'category': 'Breeding'},
        {'name': 'Check for Kindle', 'category': 'Breeding'},
      ];

      for (final item in defaults) {
        final key = '${item['name']!.trim().toLowerCase()}_${item['category']!.trim().toLowerCase()}';
        if (!existingNames.contains(key)) {
          await db.insert('task_directory', {
            'name': item['name'],
            'category': item['category'],
            'createdAt': DateTime.now().toIso8601String(),
          });
        }
      }

      await prefs.setBool('task_directory_seeded_defaults_v2', true);
      print('✅ Seeded default task directory items');
    } catch (e) {
      print('Error seeding default task directory: $e');
    }
  }

  Future<void> updateTaskDirectoryItem(int id, String name, String category) async {
    await _ensureTaskDirectoryTable();
    final db = await database;
    await db.update(
      'task_directory',
      {
        'name': name,
        'category': category,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
    print('✅ Updated task directory item: $name ($category) with id: $id');
  }

  Future<List<Map<String, dynamic>>> getTaskDirectoryByCategory(
      String category) async {
    await _ensureTaskDirectoryTable();
    await seedDefaultTaskDirectoryIfEmpty();
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'task_directory',
      where: 'category = ?',
      whereArgs: [category],
      orderBy: 'id ASC',
    );
    return maps;
  }

  Future<void> deleteTaskDirectoryItem(int id) async {
    await _ensureTaskDirectoryTable();
    final db = await database;
    await db.delete(
      'task_directory',
      where: 'id = ?',
      whereArgs: [id],
    );
    print('✅ Deleted task directory item with id: $id');
  }

  // ✅ Add this method to migrate existing tables
  Future<void> _migrateLittersTable(Database db) async {
    if (_isLittersTableMigrated) return;
    try {
      // Check if columns exist, add them if missing
      final columns = await db.rawQuery("PRAGMA table_info(litters)");
      final columnNames = columns.map((c) => c['name'] as String).toSet();

      if (!columnNames.contains('dob')) {
        await db.execute('ALTER TABLE litters ADD COLUMN dob TEXT');
        print('✅ Added dob column');
      }
      if (!columnNames.contains('location')) {
        await db.execute('ALTER TABLE litters ADD COLUMN location TEXT');
        print('✅ Added location column');
      }
      if (!columnNames.contains('cage')) {
        await db.execute('ALTER TABLE litters ADD COLUMN cage TEXT');
        print('✅ Added cage column');
      }
      if (!columnNames.contains('breed')) {
        await db.execute('ALTER TABLE litters ADD COLUMN breed TEXT');
        print('✅ Added breed column');
      }
      if (!columnNames.contains('status')) {
        await db.execute('ALTER TABLE litters ADD COLUMN status TEXT');
        print('✅ Added status column');
      }
      if (!columnNames.contains('sire')) {
        await db.execute('ALTER TABLE litters ADD COLUMN sire TEXT');
        print('✅ Added sire column');
      }
      if (!columnNames.contains('dam')) {
        await db.execute('ALTER TABLE litters ADD COLUMN dam TEXT');
        print('✅ Added dam column');
      }
      if (!columnNames.contains('kits')) {
        await db.execute('ALTER TABLE litters ADD COLUMN kits TEXT');
        print('✅ Added kits column');
      }

      _isLittersTableMigrated = true;
      print('✅ Litters table migration complete');
    } catch (e) {
      print('❌ Error migrating litters table: $e');
    }
  }

  // ==================== DOCUMENTS CRUD ====================

  Future<void> insertDocument(RabbitDocument doc) async {
    final db = await database;
    // Aggressive hot-patch for the 'folder' column to fix SQLite errors
    try {
      await db.execute("ALTER TABLE documents ADD COLUMN folder TEXT DEFAULT 'Other'");
    } catch (_) {
      // Column likely already exists
    }
    
    await db.insert('documents', doc.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace);
    print('✅ Inserted document: ${doc.name}');
  }

  Future<List<RabbitDocument>> getDocumentsByRabbit(String rabbitId) async {
    final db = await database;
    final maps = await db.query(
      'documents',
      where: 'rabbitId = ?',
      whereArgs: [rabbitId],
      orderBy: 'createdAt DESC',
    );
    return maps.map((m) => RabbitDocument.fromMap(m)).toList();
  }

  Future<List<RabbitDocument>> getDocumentsByFolder(String rabbitId, String folder) async {
    final db = await database;
    final maps = await db.query(
      'documents',
      where: 'rabbitId = ? AND folder = ?',
      whereArgs: [rabbitId, folder],
      orderBy: 'createdAt DESC',
    );
    return maps.map((m) => RabbitDocument.fromMap(m)).toList();
  }

  Future<void> updateDocument(RabbitDocument doc) async {
    final db = await database;
    await db.update(
      'documents',
      doc.toMap(),
      where: 'id = ?',
      whereArgs: [doc.id],
    );
    print('✅ Updated document: ${doc.name}');
  }

  Future<void> deleteDocument(String id) async {
    final db = await database;
    await db.delete('documents', where: 'id = ?', whereArgs: [id]);
    print('✅ Deleted document: $id');
  }

  // ==================== PEDIGREE ====================

  Future<PedigreeRabbit> buildPedigreeTree(String rabbitId,
      {int maxGenerations = 5, int currentGen = 0, Rabbit? initialRabbit}) async {
    final rabbit = (currentGen == 0 && initialRabbit != null)
        ? initialRabbit
        : await getRabbit(rabbitId);

    if (rabbit == null) {
      return PedigreeRabbit(
        id: rabbitId,
        name: 'Unknown',
        generation: currentGen,
      );
    }

    PedigreeRabbit node = PedigreeRabbit(
      id: rabbit.id,
      name: rabbit.name,
      breederPrefix: rabbit.breederPrefix,
      breed: rabbit.breed,
      color: rabbit.color,
      weight: rabbit.weight != null && rabbit.weight! > 0 ? rabbit.weight!.toString() : null,
      registrationNumber: rabbit.registrationNumber,
      grandChampionNumber: rabbit.grandChampionNumber,
      earNumber: rabbit.earNumber,
      legs: rabbit.grandChampionLegs,
      winnings: rabbit.winnings,
      dateOfBirth: rabbit.dateOfBirth,
      sex: rabbit.type == RabbitType.doe ? 'Doe' : 'Buck',
      profileImage: (rabbit.photos != null && rabbit.photos!.isNotEmpty)
          ? rabbit.photos!.first
          : null,
      generation: currentGen,
      isExternal: rabbit.type == RabbitType.pedigree,
    );

    if (currentGen < maxGenerations) {
      if (rabbit.sireId != null && rabbit.sireId!.isNotEmpty) {
        node.sire = await buildPedigreeTree(rabbit.sireId!,
            maxGenerations: maxGenerations, currentGen: currentGen + 1);
      }
      if (rabbit.damId != null && rabbit.damId!.isNotEmpty) {
        node.dam = await buildPedigreeTree(rabbit.damId!,
            maxGenerations: maxGenerations, currentGen: currentGen + 1);
      }
    }

    return node;
  }

  // ==================== CONTACTS CRUD ====================

  Future<void> insertContact(Map<String, dynamic> contact) async {
    try {
      final db = await database;
      await db.insert('contacts', contact,
          conflictAlgorithm: ConflictAlgorithm.replace);
      print('✅ Inserted contact: ${contact['name']}');
    } catch (e) {
      print('❌ Error inserting contact: $e');
      rethrow;
    }
  }

  Future<List<Map<String, dynamic>>> getAllContacts() async {
    final db = await database;
    return await db.query('contacts', orderBy: 'name ASC');
  }

  /// Alias for getAllContacts() to maintain consistency with other naming patterns
  Future<List<Map<String, dynamic>>> getContacts() async {
    return await getAllContacts();
  }

  Future<void> updateContact(Map<String, dynamic> contact) async {
    final db = await database;
    await db.update('contacts', contact,
        where: 'id = ?', whereArgs: [contact['id']]);
    print('✅ Updated contact: ${contact['name']}');
  }

  Future<void> deleteContact(String id) async {
    final db = await database;
    await db.delete('contacts', where: 'id = ?', whereArgs: [id]);
    print('✅ Deleted contact with id: $id');
  }

  // ==================== BREEDING PLANS CRUD ====================

  Future<void> insertBreedingPlan(Map<String, dynamic> plan) async {
    final db = await database;
    await db.insert('breeding_plans', plan,
        conflictAlgorithm: ConflictAlgorithm.replace);
    print('✅ Inserted breeding plan for Doe ID: ${plan['doeId']}');
  }

  Future<void> updateBreedingPlan(Map<String, dynamic> plan) async {
    final db = await database;
    await db.update('breeding_plans', plan,
        where: 'id = ?', whereArgs: [plan['id']]);
    print('✅ Updated breeding plan with id: ${plan['id']}');
  }

  Future<List<Map<String, dynamic>>> getAllBreedingPlans() async {
    final db = await database;
    return await db.query('breeding_plans', orderBy: 'plannedDate ASC');
  }

  Future<void> deleteBreedingPlan(String id) async {
    final db = await database;
    await db.delete('breeding_plans', where: 'id = ?', whereArgs: [id]);
    print('✅ Deleted breeding plan with id: $id');
  }

  // ==================== WAITLIST CRUD ====================

  Future<void> insertWaitlistEntry(Map<String, dynamic> entry) async {
    final db = await database;
    await db.insert('waitlist', entry,
        conflictAlgorithm: ConflictAlgorithm.replace);
    print('✅ Inserted waitlist entry for: ${entry['name']}');
  }

  Future<void> updateWaitlistEntry(Map<String, dynamic> entry) async {
    final db = await database;
    await db.update('waitlist', entry,
        where: 'id = ?', whereArgs: [entry['id']]);
    print('✅ Updated waitlist entry: ${entry['name']}');
  }

  Future<List<Map<String, dynamic>>> getAllWaitlist() async {
    final db = await database;
    return await db.query('waitlist', orderBy: 'createdAt DESC');
  }

  Future<void> deleteWaitlistEntry(String id) async {
    final db = await database;
    await db.delete('waitlist', where: 'id = ?', whereArgs: [id]);
    print('✅ Deleted waitlist entry with id: $id');
  }
}
