import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';
import '../../models/app_models.dart';
import 'daos/module_dao.dart';
import 'daos/offline_queue_dao.dart';
import 'daos/quiz_dao.dart';
import 'daos/user_dao.dart';

/// DatabaseHelper bertindak sebagai Connection Lifecycle Manager dan Central Facade
/// untuk seluruh operasi database SQLite lokal melalui Data Access Objects (DAOs).
class DatabaseHelper {
  static final DatabaseHelper instance = DatabaseHelper._init();
  static Database? _database;
  static Completer<Database>? _initCompleter;

  // Domain DAOs (Data Access Objects)
  late final UserDao userDao = UserDao(() => database);
  late final ModuleDao moduleDao = ModuleDao(() => database);
  late final QuizDao quizDao = QuizDao(() => database);
  late final OfflineQueueDao offlineQueueDao = OfflineQueueDao(() => database);

  DatabaseHelper._init();

  Future<Database?> get database async {
    if (kIsWeb) return null;
    if (_database != null) return _database!;

    if (_initCompleter != null) {
      return await _initCompleter!.future;
    }

    _initCompleter = Completer<Database>();
    try {
      final db = await _initDB('kenali_batikmu.db');
      _database = db;
      // Dijalankan setelah database benar-benar terbuka (di luar callback
      // onOpen) agar operasi transaksi tidak bertabrakan dengan proses open.
      await ensureMasterContent(db);
      _initCompleter!.complete(db);
      return db;
    } catch (e) {
      _initCompleter!.completeError(e);
      _initCompleter = null;
      debugPrint('DatabaseHelper notice: $e (Fallback ke in-memory store)');
      return null;
    }
  }

  /// Melakukan reset total database lokal SQLite dan menyalin ulang segar (fresh) dari assets
  Future<Database?> migrateFresh() async {
    if (kIsWeb) return null;
    try {
      final dbPath = await getDatabasesPath();
      final path = join(dbPath, 'kenali_batikmu.db');

      if (_database != null && _database!.isOpen) {
        await _database!.close();
        _database = null;
      }
      _initCompleter = null;

      final file = File(path);
      if (await file.exists()) {
        await file.delete();
        debugPrint('DatabaseHelper: Database lokal lama dihapus untuk migrate fresh.');
      }

      // Inisialisasi ulang bersih dari asset
      return await database;
    } catch (e) {
      debugPrint('DatabaseHelper migrateFresh error: $e');
      return null;
    }
  }

  Future<Database> _initDB(String filePath) async {
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, filePath);

    final exists = await databaseExists(path);

    if (!exists) {
      // Buat folder jika belum tersedia
      try {
        await Directory(dirname(path)).create(recursive: true);
      } catch (_) {}

      // Salin dari asset pre-populated kenali_batikmu.db (20 Modul & 500 Soal)
      try {
        final ByteData data = await rootBundle.load('assets/database/kenali_batikmu.db');
        final List<int> bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
        await File(path).writeAsBytes(bytes, flush: true);
        debugPrint('DatabaseHelper: Berhasil menyalin database master 20 modul dari assets.');
      } catch (e) {
        debugPrint('DatabaseHelper notice: Gagal menyalin assets: $e. Membuat database baru.');
      }
    }

    return await openDatabase(
      path,
      version: 10,
      onCreate: _createDB,
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 3) {
          try {
            final count = Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM batik_motifs')) ?? 0;
            if (count < 20) {
              final ByteData data = await rootBundle.load('assets/database/kenali_batikmu.db');
              final List<int> bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
              await File(path).writeAsBytes(bytes, flush: true);
              debugPrint('DatabaseHelper: Berhasil upgrade database lokal ke 20 modul.');
            }
          } catch (_) {}
        }
        await _ensureSeedData(db);
        if (oldVersion < 8) {
          await _applyCuratedModuleDefaults(db);
        }
        await _ensureQuizQuestionsSeeded(db, forceReplace: oldVersion < 9);
      },
      onOpen: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
        bool seedReady = false;
        try {
          final meta = await db.rawQuery(
            "SELECT value FROM _app_meta WHERE key = 'seed_v10' LIMIT 1",
          );
          seedReady = meta.isNotEmpty && meta.first['value'] == '1';
        } catch (_) {
          seedReady = false;
        }
        if (!seedReady) {
          await _ensureSeedData(db);
          await _ensureQuizQuestionsSeeded(db);
        }
      },
    );
  }

  /// Memastikan seluruh 500 butir soal kuis (25 butir x 20 modul) tersimpan di SQLite lokal
  Future<void> _ensureQuizQuestionsSeeded(
    Database db, {
    bool forceReplace = false,
  }) async {
    try {
      final count = Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM quiz_questions')) ?? 0;
      if (forceReplace || count < 500) {
        debugPrint('DatabaseHelper: menyinkronkan 500 butir soal kuis dari asset (count=$count, force=$forceReplace)...');
        final dbPath = await getDatabasesPath();
        final tempPath = join(dbPath, 'kenali_batikmu_seed_temp.db');
        final ByteData data = await rootBundle.load('assets/database/kenali_batikmu.db');
        final List<int> bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
        final tempFile = File(tempPath);
        await tempFile.writeAsBytes(bytes, flush: true);

        final seedDb = await openReadOnlyDatabase(tempPath);
        final questions = await seedDb.query('quiz_questions');
        if (questions.isNotEmpty) {
          final batch = db.batch();
          for (final q in questions) {
            batch.insert(
              'quiz_questions',
              q,
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          }
          await batch.commit(noResult: true);
          debugPrint('DatabaseHelper: Berhasil memasukkan ${questions.length} butir soal kuis ke database lokal.');
        }
        await seedDb.close();
        if (tempFile.existsSync()) {
          tempFile.deleteSync();
        }
      }
    } catch (e) {
      debugPrint('DatabaseHelper notice _ensureQuizQuestionsSeeded: $e');
    }
  }

  /// Menjaga integritas master data kurikulum (20 modul, konten pilar, galeri).
  /// Dijalankan pada onOpen agar tidak berada di dalam transaksi onUpgrade,
  /// sehingga aman membuka berkas asset sementara.
  Future<void> ensureMasterContent([Database? target]) async {
    final db = target ?? await database;
    if (db == null) return;
    try {
      // Penanda kurasi terbaru dalam 1 query gabungan agar cold-start tetap ringan
      int moduleCount = 0;
      int sumberCount = 0;
      int galleryCount = 0;
      int karakterImageCount = 0;
      try {
        final summary = await db.rawQuery('''
          SELECT
            (SELECT COUNT(*) FROM modules) AS m_cnt,
            (SELECT COUNT(*) FROM module_contents WHERE title = 'Sumber & Rujukan') AS s_cnt,
            (SELECT COUNT(*) FROM module_gallery_images WHERE image_url IS NOT NULL AND TRIM(image_url) <> '') AS g_cnt,
            (SELECT COUNT(*) FROM module_contents WHERE pillar = 'karakteristik' AND image_url IS NOT NULL AND TRIM(image_url) <> '') AS k_cnt
        ''');
        if (summary.isNotEmpty) {
          moduleCount = (summary.first['m_cnt'] as int?) ?? 0;
          sumberCount = (summary.first['s_cnt'] as int?) ?? 0;
          galleryCount = (summary.first['g_cnt'] as int?) ?? 0;
          karakterImageCount = (summary.first['k_cnt'] as int?) ?? 0;
        }
      } catch (_) {
        // Kolom image_url belum ada pada database versi lama
        moduleCount = 0;
      }

      final isComplete = moduleCount >= 20 &&
          sumberCount >= 20 &&
          galleryCount >= 100 &&
          karakterImageCount >= 60;
      if (isComplete) return;

      debugPrint(
        'DatabaseHelper: master data belum lengkap (modul=$moduleCount, '
        'rujukan=$sumberCount, galeri=$galleryCount, gambarKarakter=$karakterImageCount). '
        'Menyegarkan dari asset...',
      );

      final dbPath = await getDatabasesPath();
      final tempPath = join(dbPath, 'kenali_batikmu_seed_content.db');
      final ByteData data = await rootBundle.load('assets/database/kenali_batikmu.db');
      final List<int> bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      final tempFile = File(tempPath);
      await tempFile.writeAsBytes(bytes, flush: true);

      List<Map<String, Object?>> seedModules = [];
      List<Map<String, Object?>> seedMotifs = [];
      List<Map<String, Object?>> seedContents = [];
      List<Map<String, Object?>> seedGallery = [];

      final seedDb = await openReadOnlyDatabase(tempPath);
      try {
        seedModules = await seedDb.query('modules');
        seedMotifs = await seedDb.query('batik_motifs');
        seedContents = await seedDb.query('module_contents');
        seedGallery = await seedDb.query('module_gallery_images');
      } finally {
        await seedDb.close();
        if (tempFile.existsSync()) {
          tempFile.deleteSync();
        }
      }

      if (seedModules.isEmpty || seedContents.isEmpty) {
        debugPrint('DatabaseHelper: asset master data kosong, penyegaran dibatalkan.');
        return;
      }

      await db.transaction((txn) async {
        // Skema lama belum memiliki kolom gambar pendukung karakteristik
        try {
          await txn.execute('ALTER TABLE module_contents ADD COLUMN image_url TEXT');
        } catch (_) {}

        await txn.rawUpdate('UPDATE modules SET order_no = order_no + 1000');

        for (final m in seedModules) {
          await txn.update(
            'modules',
            {
              'title': m['title'],
              'description': m['description'],
              'cover_image': m['cover_image'],
              'video_url': m['video_url'],
              'passing_score': m['passing_score'],
              'order_no': m['order_no'],
            },
            where: 'id = ?',
            whereArgs: [m['id']],
          );
        }

        for (final m in seedMotifs) {
          await txn.update(
            'batik_motifs',
            {
              'name': m['name'],
              'origin_region': m['origin_region'],
              'short_description': m['short_description'],
              'thumbnail_url': m['thumbnail_url'],
            },
            where: 'id = ?',
            whereArgs: [m['id']],
          );
        }

        await txn.delete('module_contents');
        for (final c in seedContents) {
          await txn.insert('module_contents', c);
        }

        await txn.delete('module_gallery_images');
        for (final g in seedGallery) {
          await txn.insert('module_gallery_images', g);
        }
      });

      debugPrint(
        'DatabaseHelper: master data disegarkan '
        '(${seedModules.length} modul, ${seedContents.length} konten, ${seedGallery.length} galeri).',
      );
    } catch (e) {
      debugPrint('DatabaseHelper _ensureMasterContent error: $e');
    }
  }

  Future<void> _ensureSeedData(Database db) async {
    // Pastikan kolom is_verified tersedia di tabel users (akun lama otomatis terverifikasi)
    try {
      await db.execute('ALTER TABLE users ADD COLUMN is_verified INTEGER NOT NULL DEFAULT 1');
    } catch (_) {
      // Kolom sudah ada
    }

    // Pastikan kolom is_synced tersedia di tabel transaksi lokal untuk antrean offline
    for (var table in ['quiz_attempts', 'scans', 'user_module_progress']) {
      try {
        await db.execute('ALTER TABLE $table ADD COLUMN is_synced INTEGER NOT NULL DEFAULT 0');
      } catch (_) {
        // Kolom sudah ada
      }
    }

    // Pastikan kolom skor dan kelulusan tersedia di user_module_progress
    final progressColumns = [
      'ALTER TABLE user_module_progress ADD COLUMN quiz_score INTEGER',
      'ALTER TABLE user_module_progress ADD COLUMN practice_score INTEGER',
      'ALTER TABLE user_module_progress ADD COLUMN passing_score INTEGER NOT NULL DEFAULT 70',
      'ALTER TABLE user_module_progress ADD COLUMN is_passed INTEGER NOT NULL DEFAULT 0',
    ];
    for (var colSql in progressColumns) {
      try {
        await db.execute(colSql);
      } catch (_) {}
    }

    // Kolom gambar pendukung kartu karakteristik (struktur, ornamen, warna)
    try {
      await db.execute('ALTER TABLE module_contents ADD COLUMN image_url TEXT');
    } catch (_) {}

    // Pastikan hanya ada 1 baris rekaman kuis praktikum per modul per user (Storage Hygiene)
    try {
      await db.execute('CREATE UNIQUE INDEX IF NOT EXISTS idx_scans_user_module_kuismu ON scans(user_id, module_id) WHERE scan_type = \'kuismu\'');
    } catch (_) {}

    // Migrasi path aset gambar lokal lama (.jpg/.jpeg/.png -> .webp) pada database perangkat lama
    const assetImageColumns = {
      'batik_motifs': 'thumbnail_url',
      'modules': 'cover_image',
      'module_contents': 'image_url',
      'module_gallery_images': 'image_url',
    };
    for (final entry in assetImageColumns.entries) {
      for (final ext in ['.jpg', '.jpeg', '.png']) {
        try {
          await db.rawUpdate(
            "UPDATE ${entry.key} SET ${entry.value} = "
            "SUBSTR(${entry.value}, 1, LENGTH(${entry.value}) - ${ext.length}) || '.webp' "
            "WHERE ${entry.value} LIKE 'assets/images/%$ext'",
          );
        } catch (_) {}
      }
    }

    // Migrasi kredensial akun bawaan (hanya bila hash masih bawaan/ belum diubah
    // pengguna). Kata sandi pengguna yang sudah diganti tidak akan disentuh.
    const shippedDemoHashes = {
      'sekar@batikmu.id': r'scrypt$16384$8$1$zbrWPS+S0/jlqYeDvOGmnA==$fow1obJAcTSUZYYj3k0NgxSOCZfJQUiCrG8bO/BR+iM=',
      'kenalibatikmu@gmail.com': r'scrypt$16384$8$1$AmBBs0TFWg2EGcznFFrCAw==$ka/YpHQY7l7o7oBAtW9Wm4sa0mR7UgO7W352NoGDSCw=',
    };
    const refreshedDemoHashes = {
      'sekar@batikmu.id': r'scrypt$16384$8$1$9c0R6c5+ShvUikyZ5Crtng==$bt+8mFGo294+k9PoZ3YmWg6d3N8fjfIX9bcNZ0HSTXc=',
      'kenalibatikmu@gmail.com': r'scrypt$16384$8$1$WTIJ0QDb0wecvsfiMAvuKA==$BFuIufSKQ6TDsLh/8EdzENd2yG/N0VfMz40HCDbwoAk=',
    };
    for (final entry in shippedDemoHashes.entries) {
      try {
        await db.update(
          'users',
          {
            'password_hash': refreshedDemoHashes[entry.key],
            'updated_at': DateTime.now().toIso8601String(),
          },
          where: 'email = ? AND password_hash = ?',
          whereArgs: [entry.key, entry.value],
        );
      } catch (e) {
        debugPrint('DatabaseHelper demo credential patch: $e');
      }
    }

    // Isi cover_image hanya jika kosong agar pembaruan cover dari Supabase tidak ditimpa ulang
    const moduleCoverImages = {
      1:  'assets/images/batik/betawi_cover.webp',
      2:  'assets/images/batik/bokor_kencono_cover.webp',
      3:  'assets/images/batik/buketan_cover.webp',
      4:  'assets/images/batik/dayak_cover.webp',
      5:  'assets/images/batik/jlamprang_cover.webp',
      6:  'assets/images/batik/kawung_cover.webp',
      7:  'assets/images/batik/liong_cover.webp',
      8:  'assets/images/batik/mega_mendung_cover.webp',
      9:  'assets/images/batik/parang_cover.webp',
      10: 'assets/images/batik/sekarjagad_cover.webp',
      11: 'assets/images/batik/sidoluhur_cover.webp',
      12: 'assets/images/batik/sidomukti_cover.webp',
      13: 'assets/images/batik/sidomulyo_cover.webp',
      14: 'assets/images/batik/singa_barong_cover.webp',
      15: 'assets/images/batik/srikaton_cover.webp',
      16: 'assets/images/batik/tribusono_cover.webp',
      17: 'assets/images/batik/tujuh_rupa_cover.webp',
      18: 'assets/images/batik/tuntrum_cover.webp',
      19: 'assets/images/batik/wahyu_tumurun_cover.webp',
      20: 'assets/images/batik/wirasat_cover.webp',
    };
    for (final entry in moduleCoverImages.entries) {
      try {
        await db.rawUpdate(
          "UPDATE modules SET cover_image = ? WHERE id = ? AND (cover_image IS NULL OR TRIM(cover_image) = '')",
          [entry.value, entry.key],
        );
      } catch (e) {
        debugPrint('DatabaseHelper _ensureSeedData cover patch: $e');
      }
    }

    // Jika database lokal masih menyimpan tautan YouTube lawas, migrasikan sekali ke
    // kurasi Google Drive & urutan terbaru tanpa menimpa sinkronisasi cloud berikutnya.
    try {
      final legacyYtCount = Sqflite.firstIntValue(
            await db.rawQuery(
              "SELECT COUNT(*) FROM modules WHERE video_url LIKE '%youtube.com%' OR video_url LIKE '%youtu.be%'",
            ),
          ) ??
          0;
      if (legacyYtCount > 0) {
        await _applyCuratedModuleDefaults(db);
      }
    } catch (e) {
      debugPrint('DatabaseHelper legacy video check: $e');
    }

    // Tandai migrasi v10 selesai agar cold-start berikutnya melewati 40+ query migrasi
    try {
      await db.execute(
        'CREATE TABLE IF NOT EXISTS _app_meta (key TEXT PRIMARY KEY, value TEXT)',
      );
      await db.insert(
        '_app_meta',
        {'key': 'seed_v10', 'value': '1'},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    } catch (_) {}
  }

  /// Migrasi sekali jalan dari skema lama (YouTube & urutan lama) ke kurasi
  /// 9 modul Google Drive + urutan terbaru (order_no 1-9 bervideo, 10-20 kosong).
  Future<void> _applyCuratedModuleDefaults(Database db) async {
    const moduleVideoUrls = {
      1: 'https://drive.google.com/file/d/1wCprvyE7H7dvK3kbeeKWOCSIwGev5eHa/view?usp=drive_link',
      3: 'https://drive.google.com/file/d/1TxOdFCpY3PXECAxO_zNBXL_t4sFeJKlJ/view?usp=sharing',
      4: 'https://drive.google.com/file/d/1UTzKK1pr1JQd6ugdDPnjM-uPvCC_qDla/view?usp=drive_link',
      5: 'https://drive.google.com/file/d/13-bbKljs9g_sv8Qe0q0LFGKNOSY529t1/view?usp=drive_link',
      8: 'https://drive.google.com/file/d/1dZJLSXVDyAekLf1W7Wx_1fEahvNZA_eN/view?usp=drive_link',
      11: 'https://drive.google.com/file/d/1qwgEab6uXGxloKLKRxBaFdTyQnhxfwg3/view?usp=drive_link',
      12: 'https://drive.google.com/file/d/17ftU2UNQIqhGmzc3WVaxMzmF5kCOhQ8b/view?usp=drive_link',
      19: 'https://drive.google.com/file/d/1D1sSJXc_u6yPgVOPbALFuhzHPLQFa0_O/view?usp=drive_link',
      20: 'https://drive.google.com/file/d/1BPCNY60B90BhFRFDInqaXoN0Krz9xc6E/view?usp=sharing',
    };
    for (final entry in moduleVideoUrls.entries) {
      try {
        await db.rawUpdate(
          "UPDATE modules SET video_url = ? WHERE id = ? AND COALESCE(video_url, '') <> ?",
          [entry.value, entry.key, entry.value],
        );
      } catch (e) {
        debugPrint('DatabaseHelper _applyCuratedModuleDefaults video patch: $e');
      }
    }
    try {
      await db.rawUpdate(
        "UPDATE modules SET video_url = '' WHERE id NOT IN (1, 3, 4, 5, 8, 11, 12, 19, 20) AND (video_url IS NOT NULL AND TRIM(video_url) <> '')",
      );
    } catch (e) {
      debugPrint('DatabaseHelper _applyCuratedModuleDefaults clear video patch: $e');
    }

    const moduleOrderNumbers = {
      1: 1,
      3: 2,
      4: 3,
      5: 4,
      8: 5,
      11: 6,
      12: 7,
      19: 8,
      20: 9,
      2: 10,
      6: 11,
      7: 12,
      9: 13,
      10: 14,
      13: 15,
      14: 16,
      15: 17,
      16: 18,
      17: 19,
      18: 20,
    };
    try {
      final currentRows = await db.rawQuery('SELECT id, order_no FROM modules');
      final needsReorder = currentRows.any((r) {
        final id = r['id'] as int?;
        final expected = moduleOrderNumbers[id];
        return expected != null && r['order_no'] != expected;
      });
      if (needsReorder) {
        await db.transaction((txn) async {
          await txn.rawUpdate('UPDATE modules SET order_no = id + 1000');
          for (final entry in moduleOrderNumbers.entries) {
            await txn.rawUpdate(
              'UPDATE modules SET order_no = ? WHERE id = ?',
              [entry.value, entry.key],
            );
          }
        });
      }
    } catch (e) {
      debugPrint('DatabaseHelper _applyCuratedModuleDefaults order_no patch: $e');
    }
  }


  Future<void> _createDB(Database db, int version) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS users (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        email TEXT NOT NULL UNIQUE,
        phone TEXT,
        password_hash TEXT NOT NULL,
        is_verified INTEGER NOT NULL DEFAULT 1,
        failed_attempts INTEGER DEFAULT 0,
        lockout_until TEXT,
        profile_image_path TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS batik_motifs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        slug TEXT NOT NULL UNIQUE,
        origin_region TEXT NOT NULL,
        short_description TEXT NOT NULL,
        thumbnail_url TEXT,
        ml_class_index INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS modules (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        motif_id INTEGER NOT NULL,
        title TEXT NOT NULL,
        description TEXT NOT NULL,
        cover_image TEXT,
        video_url TEXT,
        passing_score INTEGER DEFAULT 70,
        order_no INTEGER NOT NULL,
        FOREIGN KEY (motif_id) REFERENCES batik_motifs (id)
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS module_contents (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        module_id INTEGER NOT NULL,
        pillar TEXT NOT NULL,
        title TEXT NOT NULL,
        body TEXT NOT NULL,
        badge TEXT,
        order_no INTEGER NOT NULL,
        FOREIGN KEY (module_id) REFERENCES modules (id)
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS module_gallery_images (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        module_id INTEGER NOT NULL,
        image_url TEXT NOT NULL,
        caption TEXT,
        order_no INTEGER NOT NULL,
        FOREIGN KEY (module_id) REFERENCES modules (id)
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS quiz_questions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        module_id INTEGER NOT NULL,
        question TEXT NOT NULL,
        option_a TEXT NOT NULL,
        option_b TEXT NOT NULL,
        option_c TEXT NOT NULL,
        option_d TEXT NOT NULL,
        correct_option TEXT NOT NULL,
        explanation TEXT,
        FOREIGN KEY (module_id) REFERENCES modules (id)
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS user_module_progress (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id INTEGER NOT NULL,
        module_id INTEGER NOT NULL,
        status TEXT NOT NULL,
        progress_percent INTEGER NOT NULL DEFAULT 0,
        history_done INTEGER NOT NULL DEFAULT 0,
        character_done INTEGER NOT NULL DEFAULT 0,
        gallery_done INTEGER NOT NULL DEFAULT 0,
        quiz_done INTEGER NOT NULL DEFAULT 0,
        practice_done INTEGER NOT NULL DEFAULT 0,
        quiz_score INTEGER,
        practice_score INTEGER,
        passing_score INTEGER NOT NULL DEFAULT 70,
        is_passed INTEGER NOT NULL DEFAULT 0,
        completed_at TEXT,
        last_accessed_at TEXT NOT NULL,
        is_synced INTEGER NOT NULL DEFAULT 0,
        UNIQUE(user_id, module_id),
        FOREIGN KEY (user_id) REFERENCES users (id),
        FOREIGN KEY (module_id) REFERENCES modules (id)
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS quiz_attempts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id INTEGER NOT NULL,
        module_id INTEGER NOT NULL,
        score INTEGER NOT NULL,
        passed INTEGER NOT NULL,
        total_questions INTEGER DEFAULT 10,
        attempted_at TEXT NOT NULL,
        is_synced INTEGER NOT NULL DEFAULT 0,
        FOREIGN KEY (user_id) REFERENCES users (id),
        FOREIGN KEY (module_id) REFERENCES modules (id)
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS scans (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id INTEGER NOT NULL,
        scan_type TEXT NOT NULL,
        module_id INTEGER,
        image_path TEXT,
        top_motif_id INTEGER,
        confidence REAL,
        fit_score REAL,
        passed INTEGER,
        inference_time_ms INTEGER,
        created_at TEXT NOT NULL,
        is_synced INTEGER NOT NULL DEFAULT 0,
        FOREIGN KEY (user_id) REFERENCES users (id),
        FOREIGN KEY (module_id) REFERENCES modules (id),
        FOREIGN KEY (top_motif_id) REFERENCES batik_motifs (id)
      )
    ''');

    await _ensureSeedData(db);
  }

  // ─────────────────────────────────────────────────────────────────────────
  // DELEGATION METHODS (Backward Compatibility - Zero Breaking Changes)
  // Seluruh pemanggil lama (AppProvider, screens, unit test) tetap berfungsi 100%
  // ─────────────────────────────────────────────────────────────────────────

  // --- Module & Motif Delegation ---
  Future<List<BatikMotifModel>> getAllMotifs() => moduleDao.getAllMotifs();
  Future<int> upsertMotifs(List<Map<String, dynamic>> motifs) => moduleDao.upsertMotifs(motifs);
  Future<int> upsertModules(List<Map<String, dynamic>> modules) => moduleDao.upsertModules(modules);
  Future<int> deleteMotifById(int id) => moduleDao.deleteMotifById(id);
  Future<List<ModuleModel>> getAllModules({int? userId, String? userEmail}) =>
      moduleDao.getAllModules(userId: userId, userEmail: userEmail);
  Future<ModuleContentModel?> getModuleContent(int moduleId) => moduleDao.getModuleContent(moduleId);
  Future<void> updatePillarProgress(
    int userId,
    int moduleId,
    String pillar, {
    String? userEmail,
  }) =>
      moduleDao.updatePillarProgress(userId, moduleId, pillar, userEmail: userEmail);
  Future<void> updatePillarsProgress(
    int userId,
    int moduleId,
    List<String> pillars, {
    String? userEmail,
  }) =>
      moduleDao.updatePillarsProgress(userId, moduleId, pillars, userEmail: userEmail);
  Future<List<Map<String, dynamic>>> getUserModuleProgressList(int userId, {String? userEmail}) =>
      moduleDao.getUserModuleProgressList(userId, userEmail: userEmail);
  Future<Map<String, dynamic>?> getUserModuleProgress(int userId, int moduleId) =>
      moduleDao.getUserModuleProgress(userId, moduleId);
  Future<bool> upsertUserModuleProgress({
    required int userId,
    String? userEmail,
    required int moduleId,
    required int progressPercent,
    required bool historyDone,
    required bool characterDone,
    required bool galleryDone,
    required bool quizDone,
    required bool practiceDone,
    int? quizScore,
    int? practiceScore,
    int passingScore = 70,
    bool isPassed = false,
    bool isSynced = false,
  }) =>
      moduleDao.upsertUserModuleProgress(
        userId: userId,
        userEmail: userEmail,
        moduleId: moduleId,
        progressPercent: progressPercent,
        historyDone: historyDone,
        characterDone: characterDone,
        galleryDone: galleryDone,
        quizDone: quizDone,
        practiceDone: practiceDone,
        quizScore: quizScore,
        practiceScore: practiceScore,
        passingScore: passingScore,
        isPassed: isPassed,
        isSynced: isSynced,
      );

  // --- Quiz & Practice Delegation ---
  Future<List<QuizQuestionModel>> getQuizQuestions(int moduleId, {int limit = 10, bool shuffle = true}) =>
      quizDao.getQuizQuestions(moduleId, limit: limit, shuffle: shuffle);
  Future<void> saveQuizAttempt({
    required int userId,
    String? userEmail,
    required int moduleId,
    required int score,
    required bool passed,
    int totalQuestions = 10,
    bool isSynced = false,
  }) =>
      quizDao.saveQuizAttempt(
        userId: userId,
        userEmail: userEmail,
        moduleId: moduleId,
        score: score,
        passed: passed,
        totalQuestions: totalQuestions,
        isSynced: isSynced,
      );
  Future<void> savePracticeAttempt({
    required int userId,
    String? userEmail,
    required int moduleId,
    int? topMotifId,
    required double confidence,
    required bool passed,
    String? imagePath,
    bool isSynced = false,
  }) =>
      quizDao.savePracticeAttempt(
        userId: userId,
        userEmail: userEmail,
        moduleId: moduleId,
        topMotifId: topMotifId,
        confidence: confidence,
        passed: passed,
        imagePath: imagePath,
        isSynced: isSynced,
      );
  Future<List<ScanHistoryModel>> getScanHistories(int? userId, {String? userEmail}) =>
      quizDao.getScanHistories(userId, userEmail: userEmail);
  Future<List<Map<String, dynamic>>> getPracticeAttempts({
    required int userId,
    int? moduleId,
    String? userEmail,
  }) =>
      quizDao.getPracticeAttempts(userId: userId, moduleId: moduleId, userEmail: userEmail);

  // --- User Delegation ---
  Future<bool> checkEmailExists(String email) => userDao.checkEmailExists(email);
  Future<Map<String, dynamic>?> getUserByEmail(String email) => userDao.getUserByEmail(email);
  Future<bool> updateUserPassword(String email, String newPasswordHash) =>
      userDao.updateUserPassword(email, newPasswordHash);
  Future<int> insertUser({
    int? id,
    required String name,
    required String email,
    required String passwordHash,
    String? phone,
    String? profileImagePath,
    bool isVerified = true,
  }) =>
      userDao.insertUser(
        id: id,
        name: name,
        email: email,
        passwordHash: passwordHash,
        phone: phone,
        profileImagePath: profileImagePath,
        isVerified: isVerified,
      );
  Future<bool> updateUserProfile({
    required int userId,
    required String name,
    required String email,
    String? phone,
    String? profileImagePath,
  }) =>
      userDao.updateUserProfile(
        userId: userId,
        name: name,
        email: email,
        phone: phone,
        profileImagePath: profileImagePath,
      );

  // --- Offline Queue Delegation ---
  Future<List<Map<String, dynamic>>> getUnsyncedQuizAttempts(int userId, {String? userEmail}) =>
      offlineQueueDao.getUnsyncedQuizAttempts(userId, userEmail: userEmail);
  Future<void> markQuizAttemptSynced(int id) => offlineQueueDao.markQuizAttemptSynced(id);
  Future<List<Map<String, dynamic>>> getUnsyncedScans(int userId, {String? userEmail}) =>
      offlineQueueDao.getUnsyncedScans(userId, userEmail: userEmail);
  Future<void> markScanSynced(int id) => offlineQueueDao.markScanSynced(id);
  Future<List<Map<String, dynamic>>> getUnsyncedUserModuleProgress(int userId, {String? userEmail}) =>
      offlineQueueDao.getUnsyncedUserModuleProgress(userId, userEmail: userEmail);
  Future<void> markUserModuleProgressSynced(
    int userId,
    int moduleId, {
    String? userEmail,
  }) =>
      offlineQueueDao.markUserModuleProgressSynced(
        userId,
        moduleId,
        userEmail: userEmail,
      );
}
