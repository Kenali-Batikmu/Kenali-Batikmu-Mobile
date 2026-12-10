import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:batikmu/core/database/database_helper.dart';
import 'package:batikmu/core/services/quiz_audio_service.dart';
import 'package:batikmu/models/app_models.dart';
import '../test_helper.dart';

void main() {
  setupTestEnvironment();

  group('Quiz Option Randomization & Audio Fallback Tests', () {
    test('withShuffledOptions preserves exact correct answer text when remapping letter', () {
      final q = QuizQuestionModel(
        id: 1,
        moduleId: 1,
        question: 'Apa ciri utama motif Parang?',
        optionA: 'Diagonal huruf S berulang',
        optionB: 'Empat bulatan simetris',
        optionC: 'Awan bergulung cerah',
        optionD: 'Bunga teratai besar',
        correctOption: 'A',
        explanation: 'Motif Parang berciri diagonal S.',
      );

      final rng = Random(42);
      for (final target in ['A', 'B', 'C', 'D']) {
        final shuffled = q.withShuffledOptions(
          random: rng,
          preferredCorrectOption: target,
        );
        expect(shuffled.correctOption, equals(target));

        final optionMap = {
          'A': shuffled.optionA,
          'B': shuffled.optionB,
          'C': shuffled.optionC,
          'D': shuffled.optionD,
        };
        expect(optionMap[target], equals('Diagonal huruf S berulang'));
        expect(optionMap.values.toSet().length, equals(4));
      }
    });

    test('getQuizQuestions distributes correctOption evenly across A, B, C, D in each session', () async {
      for (final moduleId in [1, 5, 10, 20]) {
        final questions = await DatabaseHelper.instance.quizDao.getQuizQuestions(
          moduleId,
          limit: 10,
          shuffle: true,
        );
        expect(questions.length, equals(10));

        final counts = <String, int>{'A': 0, 'B': 0, 'C': 0, 'D': 0};
        for (final q in questions) {
          counts[q.correctOption] = (counts[q.correctOption] ?? 0) + 1;
        }
        // 10 soal dibagi 4 huruf -> setiap huruf minimal 2, maksimal 3
        for (final letter in ['A', 'B', 'C', 'D']) {
          expect(counts[letter], inInclusiveRange(2, 3),
              reason: 'Modul $moduleId huruf $letter tidak seimbang: $counts');
        }
      }
    });

    test('QuizAudioService resolves quiz_pass.mp3 for pass and quiz_retry.mp3 for retry', () async {
      QuizAudioService.clearCacheForTest();
      final passAsset = await QuizAudioService.resolveOutcomeAsset(passed: true);
      final retryAsset = await QuizAudioService.resolveOutcomeAsset(passed: false);

      expect(passAsset, equals(QuizAudioService.passSfxAsset));
      expect(retryAsset, equals(QuizAudioService.retrySfxAsset));
    });

    test('upsertQuizQuestions syncs cloud rows and getQuizQuestions still balances A/B/C/D', () async {
      final db = await DatabaseHelper.instance.database;
      expect(db, isNotNull);

      final cloudRows = List.generate(10, (i) {
        return {
          'id': 9001 + i,
          'module_id': 1,
          'question': 'Pertanyaan cloud #$i',
          'option_a': 'Jawaban benar #$i',
          'option_b': 'Pengecoh 1 #$i',
          'option_c': 'Pengecoh 2 #$i',
          'option_d': 'Pengecoh 3 #$i',
          'correct_option': 'A',
          'explanation': 'Pembahasan #$i',
        };
      });

      try {
        await DatabaseHelper.instance.quizDao.upsertQuizQuestions(cloudRows);

        final inserted = await db!.query(
          'quiz_questions',
          where: 'id >= 9001 AND id <= 9010',
          orderBy: 'id ASC',
        );
        expect(inserted.length, equals(10));
        expect(inserted.first['question'], equals('Pertanyaan cloud #0'));

        final loaded = await DatabaseHelper.instance.quizDao.getQuizQuestions(
          1,
          limit: 10,
          shuffle: true,
        );
        expect(loaded.length, equals(10));

        final counts = <String, int>{'A': 0, 'B': 0, 'C': 0, 'D': 0};
        for (final q in loaded) {
          counts[q.correctOption] = (counts[q.correctOption] ?? 0) + 1;
        }
        for (final letter in ['A', 'B', 'C', 'D']) {
          expect(counts[letter], inInclusiveRange(2, 3));
        }
      } finally {
        await db?.delete('quiz_questions', where: 'id >= 9001 AND id <= 9010');
      }
    });
  });
}
