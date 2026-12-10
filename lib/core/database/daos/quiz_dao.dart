import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import '../../../models/app_models.dart';
import '../../services/supabase_service.dart';
import 'user_dao.dart';

/// Data Access Object (DAO) untuk kuis teori, pindaian kuis praktikum AI, dan riwayat penilaian
class QuizDao {
  final Future<Database?> Function() _getDb;

  QuizDao(this._getDb);

  List<QuizQuestionModel> _shuffleQuestionOptionsBalanced(
    List<QuizQuestionModel> questions,
  ) {
    if (questions.isEmpty) return questions;
    final rng = Random();
    const letters = ['A', 'B', 'C', 'D'];
    final targetLetters = <String>[
      for (int i = 0; i < questions.length; i++) letters[i % letters.length],
    ]..shuffle(rng);

    return [
      for (int i = 0; i < questions.length; i++)
        questions[i].withShuffledOptions(
          random: rng,
          preferredCorrectOption: targetLetters[i],
        ),
    ];
  }

  /// Ambil butir soal kuis pilihan ganda berdasarkan modul (default 10 soal acak dari 25 bank soal)
  Future<List<QuizQuestionModel>> getQuizQuestions(int moduleId, {int limit = 10, bool shuffle = true}) async {
    final db = await _getDb();
    if (db != null) {
      try {
        final rows = await db.query(
          'quiz_questions',
          where: 'module_id = ?',
          whereArgs: [moduleId],
          orderBy: shuffle ? 'RANDOM()' : 'id ASC',
          limit: limit,
        );

        if (rows.isNotEmpty) {
          final list = rows.map((r) => QuizQuestionModel.fromMap(r)).toList();
          return shuffle ? _shuffleQuestionOptionsBalanced(list) : list;
        }
      } catch (e) {
        debugPrint('QuizDao getQuizQuestions SQLite error: $e');
      }
    }

    // Fallback ke Cloud Supabase jika SQLite kosong atau di web
    if (SupabaseService.instance.isReady) {
      try {
        final cloudRows = await SupabaseService.instance.fetchQuizQuestions(moduleId);
        if (cloudRows.isNotEmpty) {
          if (db != null) {
            final batch = db.batch();
            for (final r in cloudRows) {
              batch.insert('quiz_questions', r, conflictAlgorithm: ConflictAlgorithm.replace);
            }
            await batch.commit(noResult: true);
          }

          var list = cloudRows.map((r) => QuizQuestionModel.fromMap(r)).toList();
          if (shuffle) list.shuffle();
          if (list.length > limit) list = list.sublist(0, limit);
          return shuffle ? _shuffleQuestionOptionsBalanced(list) : list;
        }
      } catch (e) {
        debugPrint('QuizDao getQuizQuestions Supabase fallback error: $e');
      }
    }

    return [];
  }

  /// Menyinkronkan bank soal kuis dari Cloud Supabase ke SQLite lokal
  Future<void> upsertQuizQuestions(
    List<Map<String, dynamic>> cloudQuestions,
  ) async {
    if (cloudQuestions.isEmpty) return;
    final db = await _getDb();
    if (db == null) return;

    try {
      await db.transaction((txn) async {
        final batch = txn.batch();
        for (final row in cloudQuestions) {
          final id = row['id'];
          final moduleId = row['module_id'];
          final question = row['question']?.toString();
          final optA = row['option_a']?.toString();
          final optB = row['option_b']?.toString();
          final optC = row['option_c']?.toString();
          final optD = row['option_d']?.toString();
          final correct = row['correct_option']?.toString();
          if (id == null ||
              moduleId == null ||
              question == null ||
              optA == null ||
              optB == null ||
              optC == null ||
              optD == null ||
              correct == null) {
            continue;
          }

          batch.insert(
            'quiz_questions',
            {
              'id': id,
              'module_id': moduleId,
              'question': question,
              'option_a': optA,
              'option_b': optB,
              'option_c': optC,
              'option_d': optD,
              'correct_option': correct.trim().toUpperCase(),
              'explanation': row['explanation']?.toString(),
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        await batch.commit(noResult: true);
      });
    } catch (e) {
      debugPrint('QuizDao upsertQuizQuestions error: $e');
    }
  }

  /// Simpan hasil pengerjaan kuis teori dan sinkronkan dengan progres kelulusan modul
  Future<void> saveQuizAttempt({
    required int userId,
    String? userEmail,
    required int moduleId,
    required int score,
    required bool passed,
    int totalQuestions = 10,
    bool isSynced = false,
  }) async {
    final db = await _getDb();
    if (db == null) return;
    try {
      final effectiveUserId = await UserDao.resolveEffectiveUserId(
        db,
        userId,
        userEmail: userEmail,
      );
      final now = DateTime.now().toIso8601String();
      await db.insert('quiz_attempts', {
        'user_id': effectiveUserId,
        'module_id': moduleId,
        'score': score,
        'passed': passed ? 1 : 0,
        'attempted_at': now,
        'is_synced': isSynced ? 1 : 0,
      });

      final rows = await db.query(
        'user_module_progress',
        where: 'user_id = ? AND module_id = ?',
        whereArgs: [effectiveUserId, moduleId],
      );

      int h = 0, c = 0, g = 0, p = 0;
      int? pS;
      int passScore = 70;
      if (rows.isNotEmpty) {
        h = rows.first['history_done'] as int? ?? 0;
        c = rows.first['character_done'] as int? ?? 0;
        g = rows.first['gallery_done'] as int? ?? 0;
        p = rows.first['practice_done'] as int? ?? 0;
        pS = rows.first['practice_score'] as int?;
        passScore = rows.first['passing_score'] as int? ?? 70;
      }

      final int existingScore = rows.isNotEmpty ? (rows.first['quiz_score'] as int? ?? 0) : 0;
      final int bestScore = score > existingScore ? score : existingScore;
      const int q = 1; // Kuis telah dikerjakan
      int completedComponents = (h == 1 ? 1 : 0) +
          (c == 1 ? 1 : 0) +
          (g == 1 ? 1 : 0) +
          (bestScore >= passScore ? 1 : 0) +
          (p == 1 && (pS ?? 0) >= passScore ? 1 : 0);
      int percent = (completedComponents * 20).clamp(0, 100);
      String status = percent >= 100 ? 'completed' : (percent > 0 ? 'in_progress' : 'not_started');
      int isPassed = percent >= 100 ? 1 : 0;

      if (rows.isEmpty) {
        await db.insert('user_module_progress', {
          'user_id': effectiveUserId,
          'module_id': moduleId,
          'status': status,
          'progress_percent': percent,
          'history_done': h,
          'character_done': c,
          'gallery_done': g,
          'quiz_done': q,
          'practice_done': p,
          'quiz_score': bestScore,
          'practice_score': pS,
          'passing_score': passScore,
          'is_passed': isPassed,
          'last_accessed_at': now,
          'is_synced': isSynced ? 1 : 0,
        });
      } else {
        await db.update(
          'user_module_progress',
          {
            'status': status,
            'progress_percent': percent,
            'quiz_done': q,
            'quiz_score': bestScore,
            'is_passed': isPassed,
            'last_accessed_at': now,
            if (percent >= 100) 'completed_at': now,
            'is_synced': isSynced ? 1 : 0,
          },
          where: 'user_id = ? AND module_id = ?',
          whereArgs: [effectiveUserId, moduleId],
        );
      }
    } catch (e) {
      debugPrint('QuizDao saveQuizAttempt error: $e');
    }
  }

  /// Simpan hasil evaluasi praktikum AI membatik (1 rekaman per modul: menimpa pindaian lama)
  Future<void> savePracticeAttempt({
    required int userId,
    String? userEmail,
    required int moduleId,
    int? topMotifId,
    required double confidence,
    required bool passed,
    String? imagePath,
    bool isSynced = false,
  }) async {
    final db = await _getDb();
    if (db == null) return;
    try {
      final effectiveUserId = await UserDao.resolveEffectiveUserId(
        db,
        userId,
        userEmail: userEmail,
      );
      final now = DateTime.now().toIso8601String();
      int? effectiveMotifId = topMotifId;
      if (effectiveMotifId == null) {
        final modRows = await db.query('modules', columns: ['motif_id'], where: 'id = ?', whereArgs: [moduleId]);
        if (modRows.isNotEmpty) {
          effectiveMotifId = modRows.first['motif_id'] as int?;
        }
      }

      // Bersihkan scan praktikum lama modul ini dan hapus file foto lama jika beda (1 rekaman per modul)
      final oldScans = await db.query(
        'scans',
        columns: ['id', 'image_path'],
        where: 'user_id = ? AND module_id = ? AND scan_type = ?',
        whereArgs: [effectiveUserId, moduleId, 'kuismu'],
      );

      for (var old in oldScans) {
        final oldImg = old['image_path'] as String?;
        if (oldImg != null && oldImg.isNotEmpty && oldImg != imagePath && !kIsWeb && !oldImg.startsWith('http')) {
          try {
            final f = File(oldImg);
            if (f.existsSync()) {
              f.deleteSync();
            }
          } catch (_) {}
        }
      }

      await db.delete(
        'scans',
        where: 'user_id = ? AND module_id = ? AND scan_type = ?',
        whereArgs: [effectiveUserId, moduleId, 'kuismu'],
      );

      await db.insert('scans', {
        'user_id': effectiveUserId,
        'scan_type': 'kuismu',
        'module_id': moduleId,
        'top_motif_id': effectiveMotifId,
        'image_path': imagePath,
        'confidence': confidence,
        'fit_score': confidence,
        'passed': passed ? 1 : 0,
        'inference_time_ms': 120,
        'created_at': now,
        'is_synced': isSynced ? 1 : 0,
      });

      final intScore = (confidence > 1.0 ? confidence : confidence * 100).round().clamp(0, 100);

      final rows = await db.query(
        'user_module_progress',
        where: 'user_id = ? AND module_id = ?',
        whereArgs: [effectiveUserId, moduleId],
      );

      int h = 0, c = 0, g = 0, q = 0;
      int? qS;
      int passScore = 70;
      if (rows.isNotEmpty) {
        h = rows.first['history_done'] as int? ?? 0;
        c = rows.first['character_done'] as int? ?? 0;
        g = rows.first['gallery_done'] as int? ?? 0;
        q = rows.first['quiz_done'] as int? ?? 0;
        qS = rows.first['quiz_score'] as int?;
        passScore = rows.first['passing_score'] as int? ?? 70;
      }

      int p = passed ? 1 : 0;
      int completedComponents = (h == 1 ? 1 : 0) +
          (c == 1 ? 1 : 0) +
          (g == 1 ? 1 : 0) +
          (q == 1 && (qS ?? 0) >= passScore ? 1 : 0) +
          (p == 1 && intScore >= passScore ? 1 : 0);
      int percent = (completedComponents * 20).clamp(0, 100);
      String status = percent >= 100 ? 'completed' : (percent > 0 ? 'in_progress' : 'not_started');
      int isPassed = percent >= 100 ? 1 : 0;

      if (rows.isEmpty) {
        await db.insert('user_module_progress', {
          'user_id': effectiveUserId,
          'module_id': moduleId,
          'status': status,
          'progress_percent': percent,
          'history_done': h,
          'character_done': c,
          'gallery_done': g,
          'quiz_done': q,
          'practice_done': p,
          'quiz_score': qS,
          'practice_score': intScore,
          'passing_score': passScore,
          'is_passed': isPassed,
          'last_accessed_at': now,
          'is_synced': isSynced ? 1 : 0,
        });
      } else {
        await db.update(
          'user_module_progress',
          {
            'status': status,
            'progress_percent': percent,
            'practice_done': p,
            'practice_score': intScore,
            'is_passed': isPassed,
            'last_accessed_at': now,
            if (percent >= 100) 'completed_at': now,
            'is_synced': isSynced ? 1 : 0,
          },
          where: 'user_id = ? AND module_id = ?',
          whereArgs: [effectiveUserId, moduleId],
        );
      }
    } catch (e) {
      debugPrint('QuizDao savePracticeAttempt error: $e');
    }
  }

  /// Ambil riwayat seluruh pindaian (Universal scan dan kuis praktikum)
  Future<List<ScanHistoryModel>> getScanHistories(int? userId, {String? userEmail}) async {
    final db = await _getDb();
    if (db == null) return [];
    try {
      int? effectiveUserId = userId;
      if (userEmail != null && userEmail.trim().isNotEmpty) {
        effectiveUserId = await UserDao.resolveEffectiveUserId(
          db,
          userId ?? -1,
          userEmail: userEmail,
        );
        if (effectiveUserId == -1 && userId == null) effectiveUserId = null;
      }
      if (effectiveUserId == null) return [];

      final rows = await db.rawQuery('''
        SELECT s.id, s.scan_type, s.confidence, s.fit_score, s.passed, s.created_at, s.image_path, s.module_id,
               COALESCE(b.name, m_b.name, m.title, 'Motif Batik') as motif_name
        FROM scans s
        LEFT JOIN batik_motifs b ON s.top_motif_id = b.id
        LEFT JOIN modules m ON s.module_id = m.id
        LEFT JOIN batik_motifs m_b ON m.motif_id = m_b.id
        WHERE s.user_id = ?
        ORDER BY s.id DESC
      ''', [effectiveUserId]);

      return rows.map((r) {
        final rawScore = (r['fit_score'] ?? r['confidence'] ?? 0.0) as num;
        return ScanHistoryModel(
          id: r['id'] as int,
          scanType: r['scan_type'] as String? ?? 'universal',
          motifName: r['motif_name'] as String?,
          score: rawScore.toDouble(),
          passed: (r['passed'] as int? ?? 0) == 1,
          createdAt: r['created_at'] as String? ?? '',
          imagePath: r['image_path'] as String?,
          moduleId: r['module_id'] as int?,
        );
      }).toList();
    } catch (e) {
      debugPrint('QuizDao getScanHistories error: $e');
      return [];
    }
  }

  /// Ambil riwayat percobaan kuis praktikum dari SQLite lokal
  Future<List<Map<String, dynamic>>> getPracticeAttempts({
    required int userId,
    int? moduleId,
    String? userEmail,
  }) async {
    final db = await _getDb();
    if (db == null) return [];
    try {
      final effectiveUserId = await UserDao.resolveEffectiveUserId(
        db,
        userId,
        userEmail: userEmail,
      );
      String query = '''
        SELECT s.id, s.scan_type, s.module_id, s.confidence, s.fit_score, s.passed, 
               s.created_at, s.image_path,
               COALESCE(b.name, m_b.name, m.title, 'Batik Praktikum') as motif_name,
               m.title as module_title
        FROM scans s
        LEFT JOIN modules m ON s.module_id = m.id
        LEFT JOIN batik_motifs b ON s.top_motif_id = b.id
        LEFT JOIN batik_motifs m_b ON m.motif_id = m_b.id
        WHERE s.user_id = ? AND (s.scan_type = 'kuismu' OR s.module_id IS NOT NULL)
      ''';
      List<dynamic> args = [effectiveUserId];
      if (moduleId != null) {
        query += ' AND s.module_id = ?';
        args.add(moduleId);
      }
      query += ' ORDER BY s.id DESC';

      final rows = await db.rawQuery(query, args);
      return rows;
    } catch (e) {
      debugPrint('QuizDao getPracticeAttempts error: $e');
      return [];
    }
  }
}
