import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/database/database_helper.dart';
import '../core/services/supabase_service.dart';
import '../models/app_models.dart';
import 'quiz_provider.dart';

/// Provider pengelola kurikulum 20 modul belajar, pilar materi, dan progres pembelajaran
class ModuleProvider with ChangeNotifier {
  List<ModuleModel> _modules = [];
  List<BatikMotifModel> _motifs = [];
  String? _activeUserEmail;

  List<ModuleModel> get modules => _modules;
  List<BatikMotifModel> get motifs => _motifs;

  int get completedModulesCount => _modules.where((m) => m.progressPercent >= 100).length;
  int get totalModulesCount => _modules.length;
  int get overallProgressPercent => totalModulesCount > 0 ? ((completedModulesCount / totalModulesCount) * 100).round() : 0;

  void clearLoadedUserTrack() {
    _activeUserEmail = null;
  }

  void setModules(List<ModuleModel> mods) {
    _modules = mods;
    notifyListeners();
  }

  void setMotifs(List<BatikMotifModel> m) {
    _motifs = m;
    notifyListeners();
  }

  /// Muat daftar motif dan modul dari SQLite lokal
  Future<void> loadMasterData({int? userId, String? userEmail}) async {
    final db = await DatabaseHelper.instance.database;
    if (db != null) {
      if (userEmail != null && userEmail.trim().isNotEmpty) {
        _activeUserEmail = userEmail.trim().toLowerCase();
      }
      final dbMotifs = await DatabaseHelper.instance.getAllMotifs();
      if (dbMotifs.isNotEmpty) {
        _motifs = dbMotifs;
      }

      final dbModules = await DatabaseHelper.instance.getAllModules(
        userId: userId,
        userEmail: userEmail,
      );
      if (dbModules.isNotEmpty) {
        _modules = dbModules;
      }
      notifyListeners();
    }
  }

  /// Reset progres seluruh modul di memori ke kondisi awal (0%) saat logout/ganti user
  void resetModuleProgressInMemory() {
    _activeUserEmail = null;
    for (int i = 0; i < _modules.length; i++) {
      _modules[i] = _modules[i].copyWith(
        historyDone: false,
        characterDone: false,
        galleryDone: false,
        quizDone: false,
        practiceDone: false,
        quizScore: null,
        practiceScore: null,
        progressPercent: 0,
      );
    }
    notifyListeners();
  }

  /// Memuat progres modul khusus untuk user tertentu (berdasarkan email & SQLite)
  Future<void> loadUserModuleProgress(String email, {int? userId}) async {
    try {
      final cleanEmail = email.trim().toLowerCase();
      final effectiveUserId = userId ?? 1;
      final sameUser = _activeUserEmail == cleanEmail;
      _activeUserEmail = cleanEmail;

      final list = await DatabaseHelper.instance.getUserModuleProgressList(
        effectiveUserId,
        userEmail: cleanEmail,
      );
      final Map<int, Map<String, dynamic>> sqliteProgressMap = {
        for (final row in list) row['module_id'] as int: row,
      };

      final prefs = await SharedPreferences.getInstance();

      for (int i = 0; i < _modules.length; i++) {
        final currentMem = _modules[i];
        final mId = currentMem.id;
        final sqlRow = sqliteProgressMap[mId];
        final userKeyPrefix = 'user_${cleanEmail}_module_$mId';

        bool h;
        bool c;
        bool g;
        bool q;
        bool p;
        int? qS;
        int? pS;

        if (sqlRow != null) {
          h = (sqlRow['history_done'] as int? ?? 0) == 1;
          c = (sqlRow['character_done'] as int? ?? 0) == 1;
          g = (sqlRow['gallery_done'] as int? ?? 0) == 1;
          q = (sqlRow['quiz_done'] as int? ?? 0) == 1;
          p = (sqlRow['practice_done'] as int? ?? 0) == 1;
          qS = sqlRow['quiz_score'] as int?;
          pS = sqlRow['practice_score'] as int?;

          // Simpan ke SharedPreferences hanya bila nilai berubah untuk menghindari I/O berlebih
          if (prefs.getBool('${userKeyPrefix}_history') != h) {
            await prefs.setBool('${userKeyPrefix}_history', h);
          }
          if (prefs.getBool('${userKeyPrefix}_character') != c) {
            await prefs.setBool('${userKeyPrefix}_character', c);
          }
          if (prefs.getBool('${userKeyPrefix}_gallery') != g) {
            await prefs.setBool('${userKeyPrefix}_gallery', g);
          }
          if (prefs.getBool('${userKeyPrefix}_quiz') != q) {
            await prefs.setBool('${userKeyPrefix}_quiz', q);
          }
          if (prefs.getBool('${userKeyPrefix}_practice') != p) {
            await prefs.setBool('${userKeyPrefix}_practice', p);
          }
          if (qS != null && prefs.getInt('${userKeyPrefix}_quizScore') != qS) {
            await prefs.setInt('${userKeyPrefix}_quizScore', qS);
          }
          if (pS != null && prefs.getInt('${userKeyPrefix}_practiceScore') != pS) {
            await prefs.setInt('${userKeyPrefix}_practiceScore', pS);
          }
        } else {
          h = prefs.getBool('${userKeyPrefix}_history') ?? false;
          c = prefs.getBool('${userKeyPrefix}_character') ?? false;
          g = prefs.getBool('${userKeyPrefix}_gallery') ?? false;
          q = prefs.getBool('${userKeyPrefix}_quiz') ?? false;
          p = prefs.getBool('${userKeyPrefix}_practice') ?? false;
          qS = prefs.getInt('${userKeyPrefix}_quizScore');
          pS = prefs.getInt('${userKeyPrefix}_practiceScore');
        }

        // Local-Wins Merge in-memory: sinkronisasi latar tidak boleh menimpa progres aktif yang lebih baru
        if (sameUser) {
          h = h || currentMem.historyDone;
          c = c || currentMem.characterDone;
          g = g || currentMem.galleryDone;
          q = q || currentMem.quizDone;
          p = p || currentMem.practiceDone;
          if (currentMem.quizScore != null) {
            qS = qS != null ? max(qS, currentMem.quizScore!) : currentMem.quizScore;
          }
          if (currentMem.practiceScore != null) {
            pS = pS != null ? max(pS, currentMem.practiceScore!) : currentMem.practiceScore;
          }
        }

        final tempMod = currentMem.copyWith(
          historyDone: h,
          characterDone: c,
          galleryDone: g,
          quizDone: q,
          practiceDone: p,
          quizScore: qS,
          practiceScore: pS,
        );
        final computedPercent = tempMod.calculateProgressPercent();
        _modules[i] = tempMod.copyWith(progressPercent: computedPercent);
      }
      notifyListeners();
    } catch (_) {}
  }

  /// Dipanggil dari ModuleDetailScreen saat user menyelesaikan satu page/pillar
  Future<void> updatePillarProgress(
    int moduleId,
    String pillar, {
    required int userId,
    required String? userEmail,
  }) =>
      updatePillarsProgress(
        moduleId,
        [pillar],
        userId: userId,
        userEmail: userEmail,
      );

  /// Memperbarui satu atau beberapa pilar modul sekaligus secara atomik (hanya jika berubah)
  Future<void> updatePillarsProgress(
    int moduleId,
    List<String> pillars, {
    required int userId,
    required String? userEmail,
  }) async {
    if (pillars.isEmpty) return;
    final index = _modules.indexWhere((m) => m.id == moduleId);
    if (index == -1) return;

    final old = _modules[index];
    final changedPillars = <String>[];
    bool h = old.historyDone;
    bool c = old.characterDone;
    bool g = old.galleryDone;
    final bool q = old.quizDone;
    final bool p = old.practiceDone;

    if (pillars.contains('history') && !h) {
      h = true;
      changedPillars.add('history');
    }
    if (pillars.contains('character') && !c) {
      c = true;
      changedPillars.add('character');
    }
    if (pillars.contains('gallery') && !g) {
      g = true;
      changedPillars.add('gallery');
    }

    // Change-only guard: lewati penulisan disk dan network jika pilar sudah selesai
    if (changedPillars.isEmpty) return;

    if (userEmail != null && userEmail.trim().isNotEmpty) {
      _activeUserEmail = userEmail.trim().toLowerCase();
    }

    final tempMod = old.copyWith(
      historyDone: h,
      characterDone: c,
      galleryDone: g,
    );
    final int percent = tempMod.calculateProgressPercent();
    final bool isPassed = tempMod.isCompleted;

    _modules[index] = tempMod.copyWith(progressPercent: percent);
    notifyListeners();

    try {
      final prefs = await SharedPreferences.getInstance();
      final userKey = userEmail?.trim().toLowerCase() ?? 'guest';
      final userKeyPrefix = 'user_${userKey}_module_$moduleId';
      await prefs.setInt('${userKeyPrefix}_progress', percent);
      await prefs.setBool('${userKeyPrefix}_history', h);
      await prefs.setBool('${userKeyPrefix}_character', c);
      await prefs.setBool('${userKeyPrefix}_gallery', g);
      await prefs.setBool('${userKeyPrefix}_quiz', q);
      await prefs.setBool('${userKeyPrefix}_practice', p);

      await DatabaseHelper.instance.updatePillarsProgress(
        userId,
        moduleId,
        changedPillars,
        userEmail: userEmail,
      );

      if (userEmail != null && SupabaseService.instance.isReady) {
        SupabaseService.instance.syncUserModuleProgress(
          userEmail: userEmail,
          moduleId: moduleId,
          progressPercent: percent,
          historyDone: h,
          characterDone: c,
          galleryDone: g,
          quizDone: q,
          practiceDone: p,
          quizScore: old.quizScore,
          practiceScore: old.practiceScore,
          passingScore: old.passingScore,
          isPassed: isPassed,
        ).then((success) {
          if (success) {
            DatabaseHelper.instance.markUserModuleProgressSynced(
              userId,
              moduleId,
              userEmail: userEmail,
            );
          }
        }).catchError((e) {
          debugPrint('Cloud sync pillar fallback: $e');
        });
      }
    } catch (_) {}
  }

  /// Memperbarui skor kuis pada modul in-memory
  void updateModuleQuizResult(int moduleId, int score, bool passed) {
    final index = _modules.indexWhere((m) => m.id == moduleId);
    if (index != -1) {
      final old = _modules[index];
      final existingScore = old.quizScore ?? 0;
      final bestScore = score > existingScore ? score : existingScore;
      final tempMod = old.copyWith(
        quizDone: true,
        quizScore: bestScore,
      );
      final int percent = tempMod.calculateProgressPercent();
      _modules[index] = tempMod.copyWith(progressPercent: percent);
      notifyListeners();
    }
  }

  /// Memperbarui skor praktikum pada modul in-memory (dengan Best Score Retention)
  void updateModulePracticeResult(int moduleId, int intScore, bool passed) {
    final index = _modules.indexWhere((m) => m.id == moduleId);
    if (index != -1) {
      final old = _modules[index];
      final hasExisting = old.practiceDone || old.practiceScore != null;
      if (!QuizProvider.shouldReplacePracticeResult(
        newScore: intScore,
        newPassed: passed,
        existingScore: old.practiceScore,
        existingPassed: old.practiceDone,
        hasExistingAttempt: hasExisting,
        passingScore: old.passingScore,
      )) {
        return;
      }
      final tempMod = old.copyWith(
        practiceDone: passed,
        practiceScore: intScore,
      );
      final int percent = tempMod.calculateProgressPercent();
      _modules[index] = tempMod.copyWith(progressPercent: percent);
      notifyListeners();
    }
  }
}
