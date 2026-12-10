import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import '../../../models/app_models.dart';
import 'user_dao.dart';

/// Data Access Object (DAO) untuk kurikulum modul pembelajaran, motif batik, dan progres pilar
class ModuleDao {
  static final RegExp _legacyAssetExt = RegExp(
    r'^(assets/images/.+)\.(png|jpe?g)$',
    caseSensitive: false,
  );

  /// Menormalisasi path aset gambar lokal lama (.jpg/.jpeg/.png) ke format .webp
  /// agar cache lama maupun data dari cloud tetap cocok dengan aset bundel.
  static String normalizeAssetImagePath(String path) {
    final trimmed = path.trim();
    final match = _legacyAssetExt.firstMatch(trimmed);
    return match != null ? '${match.group(1)}.webp' : trimmed;
  }

  static String? normalizeNullableAssetPath(String? path) {
    if (path == null) return null;
    final normalized = normalizeAssetImagePath(path);
    return normalized.isEmpty ? null : normalized;
  }

  final Future<Database?> Function() _getDb;

  ModuleDao(this._getDb);

  /// Ambil seluruh daftar motif batik yang tersimpan di SQLite lokal
  Future<List<BatikMotifModel>> getAllMotifs() async {
    final db = await _getDb();
    if (db == null) return [];
    try {
      final rows = await db.query('batik_motifs', orderBy: 'id ASC');
      return rows.map((r) {
        final normalized = Map<String, dynamic>.from(r);
        normalized['thumbnail_url'] = normalizeNullableAssetPath(r['thumbnail_url'] as String?);
        return BatikMotifModel.fromMap(normalized);
      }).toList();
    } catch (e) {
      debugPrint('ModuleDao getAllMotifs error: $e');
      return [];
    }
  }

  /// Sinkronisasi daftar motif dari cloud ke SQLite lokal (UPSERT aman terhadap FK)
  Future<int> upsertMotifs(List<Map<String, dynamic>> motifs) async {
    final db = await _getDb();
    if (db == null || motifs.isEmpty) return 0;
    try {
      final existingRows = await db.query('batik_motifs', columns: ['id']);
      final existingIds = <int>{
        for (final r in existingRows)
          if (r['id'] is int) r['id'] as int,
      };
      await db.transaction((txn) async {
        final batch = txn.batch();
        for (final m in motifs) {
          final id = m['id'] as int?;
          final payload = <String, Object?>{
            'name': m['name'],
            'slug': m['slug'],
            'origin_region': m['origin_region'] ?? 'Nusantara',
            'short_description': m['short_description'] ?? '',
            'thumbnail_url': normalizeNullableAssetPath(m['thumbnail_url']?.toString()),
            'ml_class_index': m['ml_class_index'] ?? 0,
          };
          if (id != null && existingIds.contains(id)) {
            batch.update('batik_motifs', payload, where: 'id = ?', whereArgs: [id]);
          } else {
            if (id != null) payload['id'] = id;
            batch.insert(
              'batik_motifs',
              payload,
              conflictAlgorithm: ConflictAlgorithm.ignore,
            );
          }
        }
        await batch.commit(noResult: true);
      });
      return motifs.length;
    } catch (e) {
      debugPrint('ModuleDao upsertMotifs error: $e');
      return 0;
    }
  }

  /// Sinkronisasi daftar modul dari cloud ke SQLite lokal (Non-Empty Cloud Sync).
  /// Payload lengkap dari Supabase memperbarui judul, deskripsi, cover (.webp),
  /// video_url, passing_score, dan order_no dengan aman. Payload kosong/lawas
  /// (misal cover kosong atau judul generik) tetap ditolak agar data kurasi aman.
  Future<int> upsertModules(List<Map<String, dynamic>> modules) async {
    final db = await _getDb();
    if (db == null || modules.isEmpty) return 0;
    try {
      const defaultCovers = {
        1: 'assets/images/batik/betawi_cover.webp',
        2: 'assets/images/batik/bokor_kencono_cover.webp',
        3: 'assets/images/batik/buketan_cover.webp',
        4: 'assets/images/batik/dayak_cover.webp',
        5: 'assets/images/batik/jlamprang_cover.webp',
        6: 'assets/images/batik/kawung_cover.webp',
        7: 'assets/images/batik/liong_cover.webp',
        8: 'assets/images/batik/mega_mendung_cover.webp',
        9: 'assets/images/batik/parang_cover.webp',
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

      final existingRows = await db.query('modules');
      final existingById = <int, Map<String, Object?>>{
        for (final row in existingRows) (row['id'] as int): row,
      };

      String? nonEmpty(dynamic value) {
        final text = value?.toString().trim() ?? '';
        return text.isEmpty ? null : text;
      }

      await db.transaction((txn) async {
        // Kumpulkan modul terkurasi yang mengubah order_no agar digeser sementara
        final pendingOrders = <int, int>{};

        for (final m in modules) {
          final id = m['id'] as int?;
          if (id == null) continue;
          final existing = existingById[id];

          final incomingVideoRaw = m['video_url'];
          final incomingVideo = nonEmpty(incomingVideoRaw);
          final incomingCover = normalizeNullableAssetPath(nonEmpty(m['cover_image']));
          final incomingTitle = nonEmpty(m['title']);
          final incomingDesc = nonEmpty(m['description']);

          if (existing != null) {
            final existingCover = nonEmpty(existing['cover_image']);
            final existingTitle = nonEmpty(existing['title']) ?? '';
            final isStaleLegacyPayload = incomingCover == null &&
                (existingCover != null ||
                    (incomingTitle != null &&
                        incomingTitle.startsWith('Mengenal ') &&
                        !existingTitle.startsWith('Mengenal ')));

            if (isStaleLegacyPayload) {
              final incomingScore = m['passing_score'];
              if (incomingScore is int && incomingScore != existing['passing_score']) {
                await txn.update(
                  'modules',
                  {'passing_score': incomingScore},
                  where: 'id = ?',
                  whereArgs: [id],
                );
              }
              continue;
            }

            final updates = <String, Object?>{};
            if (incomingTitle != null &&
                !(incomingTitle.startsWith('Mengenal ') &&
                    !existingTitle.startsWith('Mengenal '))) {
              updates['title'] = incomingTitle;
            }
            if (incomingDesc != null) updates['description'] = incomingDesc;
            if (incomingCover != null) updates['cover_image'] = incomingCover;
            if (m.containsKey('video_url') && incomingVideoRaw != null) {
              updates['video_url'] = incomingVideoRaw.toString().trim();
            }
            if (m['passing_score'] is int) {
              updates['passing_score'] = m['passing_score'] as int;
            }

            if (updates.isNotEmpty) {
              await txn.update(
                'modules',
                updates,
                where: 'id = ?',
                whereArgs: [id],
              );
            }

            final incomingOrder = m['order_no'];
            if (incomingOrder is int && incomingOrder != existing['order_no']) {
              pendingOrders[id] = incomingOrder;
            }
            continue;
          }

          await txn.insert(
            'modules',
            {
              'id': id,
              'motif_id': m['motif_id'] ?? id,
              'title': incomingTitle ?? 'Modul $id',
              'description': incomingDesc ?? '',
              'cover_image': incomingCover ?? defaultCovers[id],
              'video_url': incomingVideo ?? (incomingVideoRaw != null ? '' : null),
              'passing_score': m['passing_score'] ?? 70,
              'order_no': m['order_no'] ?? id,
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }

        if (pendingOrders.isNotEmpty) {
          // Geser sementara ke offset aman agar swap order_no bebas bentrok UNIQUE
          for (final id in pendingOrders.keys) {
            await txn.rawUpdate(
              'UPDATE modules SET order_no = ? WHERE id = ?',
              [10000 + id, id],
            );
          }
          for (final entry in pendingOrders.entries) {
            await txn.rawUpdate(
              'UPDATE modules SET order_no = ? WHERE id = ?',
              [entry.value, entry.key],
            );
          }
        }
      });
      return modules.length;
    } catch (e) {
      debugPrint('ModuleDao upsertModules error: $e');
      return 0;
    }
  }

  /// Sinkronisasi materi konten pilar dari cloud ke SQLite lokal
  Future<int> upsertModuleContents(List<Map<String, dynamic>> contents) async {
    final db = await _getDb();
    if (db == null || contents.isEmpty) return 0;
    try {
      final batch = db.batch();
      for (final c in contents) {
        final id = c['id'] as int?;
        final moduleId = c['module_id'] as int?;
        final title = (c['title']?.toString() ?? '').trim();
        final body = (c['body']?.toString() ?? '').trim();
        if (id == null || moduleId == null || title.isEmpty || body.isEmpty) continue;
        batch.insert(
          'module_contents',
          {
            'id': id,
            'module_id': moduleId,
            'pillar': c['pillar'] ?? 'sejarah_filosofi',
            'title': title,
            'body': body,
            'badge': c['badge'],
            'order_no': c['order_no'] ?? 1,
            'image_url': normalizeNullableAssetPath(c['image_url']?.toString()),
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
      return contents.length;
    } catch (e) {
      debugPrint('ModuleDao upsertModuleContents error: $e');
      return 0;
    }
  }

  /// Sinkronisasi galeri foto modul dari cloud ke SQLite lokal
  Future<int> upsertModuleGalleryImages(List<Map<String, dynamic>> gallery) async {
    final db = await _getDb();
    if (db == null || gallery.isEmpty) return 0;
    try {
      final batch = db.batch();
      for (final g in gallery) {
        final id = g['id'] as int?;
        final moduleId = g['module_id'] as int?;
        final imageUrl = normalizeNullableAssetPath(g['image_url']?.toString());
        if (id == null || moduleId == null || imageUrl == null) continue;
        batch.insert(
          'module_gallery_images',
          {
            'id': id,
            'module_id': moduleId,
            'image_url': imageUrl,
            'caption': g['caption'] ?? '',
            'order_no': g['order_no'] ?? 1,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
      return gallery.length;
    } catch (e) {
      debugPrint('ModuleDao upsertModuleGalleryImages error: $e');
      return 0;
    }
  }

  /// Hapus satu motif spesifik (berguna untuk pembersihan uji coba atau sinkronisasi)
  Future<int> deleteMotifById(int id) async {
    final db = await _getDb();
    if (db == null) return 0;
    try {
      return await db.delete('batik_motifs', where: 'id = ?', whereArgs: [id]);
    } catch (e) {
      debugPrint('ModuleDao deleteMotifById error: $e');
      return 0;
    }
  }

  /// Ambil seluruh modul beserta progres pengguna (4 query massal bebas N+1)
  Future<List<ModuleModel>> getAllModules({int? userId, String? userEmail}) async {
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

      final Future<List<Map<String, dynamic>>> modulesFuture;
      if (effectiveUserId != null) {
        modulesFuture = db.rawQuery('''
          SELECT 
            m.id, m.motif_id, m.title, m.description, m.cover_image, m.video_url, m.passing_score, m.order_no,
            COALESCE(p.progress_percent, 0) as progress_percent,
            COALESCE(p.history_done, 0) as history_done,
            COALESCE(p.character_done, 0) as character_done,
            COALESCE(p.gallery_done, 0) as gallery_done,
            COALESCE(p.quiz_done, 0) as quiz_done,
            COALESCE(p.practice_done, 0) as practice_done,
            p.quiz_score,
            p.practice_score
          FROM modules m
          LEFT JOIN user_module_progress p 
            ON m.id = p.module_id AND p.user_id = ?
          ORDER BY m.order_no ASC
        ''', [effectiveUserId]);
      } else {
        modulesFuture = db.rawQuery('''
          SELECT 
            m.id, m.motif_id, m.title, m.description, m.cover_image, m.video_url, m.passing_score, m.order_no,
            0 as progress_percent,
            0 as history_done,
            0 as character_done,
            0 as gallery_done,
            0 as quiz_done,
            0 as practice_done,
            NULL as quiz_score,
            NULL as practice_score
          FROM modules m
          ORDER BY m.order_no ASC
        ''');
      }

      // Jalankan query massal paralel untuk menggantikan 80+ query N+1
      final bulkResults = await Future.wait([
        modulesFuture,
        db.query('batik_motifs', columns: ['id', 'name', 'origin_region']),
        db.query('module_contents', orderBy: 'module_id ASC, order_no ASC'),
        db.query('module_gallery_images', orderBy: 'module_id ASC, order_no ASC'),
      ]);

      final rows = bulkResults[0];
      final motifById = <int, Map<String, Object?>>{
        for (final m in bulkResults[1])
          if (m['id'] is int) m['id'] as int: m,
      };
      final contentsByModule = <int, List<Map<String, Object?>>>{};
      for (final c in bulkResults[2]) {
        final mId = c['module_id'] as int?;
        if (mId != null) contentsByModule.putIfAbsent(mId, () => []).add(c);
      }
      final galleryByModule = <int, List<Map<String, Object?>>>{};
      for (final g in bulkResults[3]) {
        final mId = g['module_id'] as int?;
        if (mId != null) galleryByModule.putIfAbsent(mId, () => []).add(g);
      }

      final list = <ModuleModel>[];
      for (final r in rows) {
        final mId = r['id'] as int;
        final motifId = r['motif_id'] as int;
        final motif = motifById[motifId];
        final content = _buildModuleContentModel(
          origin: (motif?['origin_region'] as String?) ?? 'Nusantara',
          motifName: (motif?['name'] as String?) ?? 'Batik Nusantara',
          videoUrl: ((r['video_url'] as String?) ?? '').trim(),
          coverImage: normalizeAssetImagePath((r['cover_image'] as String?) ?? ''),
          contents: contentsByModule[mId] ?? const [],
          galleryRows: galleryByModule[mId] ?? const [],
        );
        final tempMod = ModuleModel(
          id: mId,
          motifId: motifId,
          title: r['title'] as String,
          description: r['description'] as String,
          coverImage: normalizeNullableAssetPath(r['cover_image'] as String?),
          passingScore: r['passing_score'] as int? ?? 70,
          orderNo: r['order_no'] as int,
          historyDone: (r['history_done'] as int? ?? 0) == 1,
          characterDone: (r['character_done'] as int? ?? 0) == 1,
          galleryDone: (r['gallery_done'] as int? ?? 0) == 1,
          quizDone: (r['quiz_done'] as int? ?? 0) == 1,
          practiceDone: (r['practice_done'] as int? ?? 0) == 1,
          quizScore: r['quiz_score'] as int?,
          practiceScore: r['practice_score'] as int?,
          content: content,
        );
        list.add(tempMod.copyWith(
          progressPercent: tempMod.calculateProgressPercent(),
        ));
      }
      return list;
    } catch (e) {
      debugPrint('ModuleDao getAllModules error: $e');
      return [];
    }
  }

  /// Ambil konten 3 pilar lengkap untuk satu modul tertentu
  Future<ModuleContentModel?> getModuleContent(int moduleId) async {
    final db = await _getDb();
    if (db == null) return null;
    try {
      final motifRows = await db.rawQuery('''
        SELECT b.name, b.origin_region
        FROM batik_motifs b
        JOIN modules m ON m.motif_id = b.id
        WHERE m.id = ? LIMIT 1
      ''', [moduleId]);

      final origin = motifRows.isNotEmpty
          ? (motifRows.first['origin_region'] as String? ?? 'Nusantara')
          : 'Nusantara';
      final motifName = motifRows.isNotEmpty
          ? (motifRows.first['name'] as String? ?? 'Batik Nusantara')
          : 'Batik Nusantara';

      final videoRows = await db.query(
        'modules',
        columns: ['video_url', 'cover_image'],
        where: 'id = ?',
        whereArgs: [moduleId],
        limit: 1,
      );
      final videoUrl = videoRows.isNotEmpty
          ? (videoRows.first['video_url'] as String? ?? '').trim()
          : '';
      final coverImage = videoRows.isNotEmpty
          ? normalizeAssetImagePath(videoRows.first['cover_image'] as String? ?? '')
          : '';

      final contents = await db.query(
        'module_contents',
        where: 'module_id = ?',
        whereArgs: [moduleId],
        orderBy: 'order_no ASC',
      );
      final galleryRows = await db.query(
        'module_gallery_images',
        where: 'module_id = ?',
        whereArgs: [moduleId],
        orderBy: 'order_no ASC',
      );

      return _buildModuleContentModel(
        origin: origin,
        motifName: motifName,
        videoUrl: videoUrl,
        coverImage: coverImage,
        contents: contents,
        galleryRows: galleryRows,
      );
    } catch (e) {
      debugPrint('ModuleDao getModuleContent error: $e');
      return null;
    }
  }

  ModuleContentModel _buildModuleContentModel({
    required String origin,
    required String motifName,
    required String videoUrl,
    required String coverImage,
    required List<Map<String, Object?>> contents,
    required List<Map<String, Object?>> galleryRows,
  }) {
    final sejarahRows = contents.where((c) => c['pillar'] == 'sejarah_filosofi').toList();
    final karakterRows = contents.where((c) => c['pillar'] == 'karakteristik').toList();
    final sumberRujukan = <String>[];
    for (final row in sejarahRows) {
      if (((row['title'] as String?) ?? '').trim() == 'Sumber & Rujukan') {
        sumberRujukan.addAll(
          (((row['body'] as String?) ?? '')
                  .split('\n')
                  .map((e) => e.trim())
                  .where((e) => e.isNotEmpty))
              .toList(),
        );
      }
    }

    String bodyAt(List<Map<String, Object?>> rows, int index) {
      if (index < rows.length) return (rows[index]['body'] as String?) ?? '';
      return '';
    }

    String sejarahByTitle(String title, int index) {
      for (final row in sejarahRows) {
        if (((row['title'] as String?) ?? '').trim() == title) {
          return (row['body'] as String?) ?? '';
        }
      }
      return bodyAt(sejarahRows, index);
    }

    List<GaleriModel> galeri = galleryRows.map((g) {
      return GaleriModel(
        imageUrl: normalizeAssetImagePath(g['image_url'] as String? ?? ''),
        caption: g['caption'] as String? ?? 'Dokumentasi Motif',
      );
    }).toList();

    if (galeri.isEmpty) {
      galeri = [
        GaleriModel(
          imageUrl: coverImage,
          caption: 'Kain Batik $motifName',
        ),
      ];
    }

    String fallbackImageAt(int position) {
      if (galeri.length > position && galeri[position].imageUrl.isNotEmpty) {
        return galeri[position].imageUrl;
      }
      return coverImage;
    }

    KarakteristikDetailModel detailAt(int index, String defaultTitle, String defaultBadge) {
      if (index < karakterRows.length) {
        final row = karakterRows[index];
        final storedImage = normalizeAssetImagePath((row['image_url'] as String?) ?? '');
        return KarakteristikDetailModel(
          title: (row['title'] as String?) ?? defaultTitle,
          desc: (row['body'] as String?) ?? '',
          badge: ((row['badge'] as String?) ?? '').trim().isEmpty
              ? defaultBadge
              : (row['badge'] as String).trim(),
          image: storedImage.isNotEmpty ? storedImage : fallbackImageAt(index),
        );
      }
      return KarakteristikDetailModel(
        title: defaultTitle,
        desc: '',
        badge: defaultBadge,
        image: fallbackImageAt(index),
      );
    }

    final pakemList = <PakemModel>[
      for (final row in karakterRows.skip(4))
        PakemModel(
          title: (row['title'] as String?) ?? '',
          desc: (row['body'] as String?) ?? '',
        ),
    ];

    final sejarahBody = sejarahByTitle('Hakikat & Simbol', 0);

    return ModuleContentModel(
      origin: origin,
      sejarahDanFilosofi: SejarahFilosofiModel(
        youtubeUrl: videoUrl,
        deskripsiUtama: sejarahBody.isNotEmpty
            ? sejarahBody
            : 'Pelajari sejarah dan nilai luhur yang terkandung dalam motif $motifName.',
        asalDaerah: sejarahByTitle('Asal Daerah & Sejarah', 1).isNotEmpty
            ? sejarahByTitle('Asal Daerah & Sejarah', 1)
            : origin,
        maknaFilosofis: sejarahByTitle('Makna Filosofis Simbolik', 2).isNotEmpty
            ? sejarahByTitle('Makna Filosofis Simbolik', 2)
            : 'Mengajarkan nilai kesabaran, keluhuran budi, dan harmoni dengan alam.',
        penggunaan: sejarahByTitle('Penggunaan Tradisional & Pakem', 3).isNotEmpty
            ? sejarahByTitle('Penggunaan Tradisional & Pakem', 3)
            : 'Dikenakan dalam upacara adat tradisi, perayaan resmi, maupun busana kontemporer.',
      ),
      karakteristik: KarakteristikModel(
        deskripsi: bodyAt(karakterRows, 0).isNotEmpty
            ? bodyAt(karakterRows, 0)
            : 'Karakteristik khas motif $motifName dengan sapuan canting presisi.',
        strukturUtama: detailAt(1, 'Struktur Utama Motif', 'Struktur Utama'),
        ornamen: detailAt(2, 'Isen-isen Tradisional', 'Isen-Isen'),
        warna: detailAt(3, 'Pewarnaan Khas', 'Pewarnaan'),
        pakemList: pakemList,
      ),
      galeri: galeri,
      sumberRujukan: sumberRujukan,
    );
  }

  /// Memperbarui progres baca satu pilar modul (history, character, atau gallery)
  Future<void> updatePillarProgress(
    int userId,
    int moduleId,
    String pillar, {
    String? userEmail,
  }) =>
      updatePillarsProgress(userId, moduleId, [pillar], userEmail: userEmail);

  /// Memperbarui satu atau beberapa pilar modul secara atomik ke SQLite lokal
  Future<void> updatePillarsProgress(
    int userId,
    int moduleId,
    List<String> pillars, {
    String? userEmail,
  }) async {
    final db = await _getDb();
    if (db == null || pillars.isEmpty) return;
    try {
      final effectiveUserId = await UserDao.resolveEffectiveUserId(
        db,
        userId,
        userEmail: userEmail,
      );
      await db.transaction((txn) async {
        final now = DateTime.now().toIso8601String();
        final rows = await txn.query(
          'user_module_progress',
          where: 'user_id = ? AND module_id = ?',
          whereArgs: [effectiveUserId, moduleId],
        );

        int h = 0, c = 0, g = 0, q = 0, p = 0;
        int? qS, pS;
        int passScore = 70;
        if (rows.isNotEmpty) {
          h = rows.first['history_done'] as int? ?? 0;
          c = rows.first['character_done'] as int? ?? 0;
          g = rows.first['gallery_done'] as int? ?? 0;
          q = rows.first['quiz_done'] as int? ?? 0;
          p = rows.first['practice_done'] as int? ?? 0;
          qS = rows.first['quiz_score'] as int?;
          pS = rows.first['practice_score'] as int?;
          passScore = rows.first['passing_score'] as int? ?? 70;
        }

        final oldH = h, oldC = c, oldG = g;
        if (pillars.contains('history')) h = 1;
        if (pillars.contains('character')) c = 1;
        if (pillars.contains('gallery')) g = 1;
        if (rows.isNotEmpty && h == oldH && c == oldC && g == oldG) return;

        // 5 komponen masing-masing 20%: Kuis hanya menyumbang 20% jika lulus KKM (>= 70)
        int completedComponents = (h == 1 ? 1 : 0) +
            (c == 1 ? 1 : 0) +
            (g == 1 ? 1 : 0) +
            (q == 1 && (qS ?? 0) >= passScore ? 1 : 0) +
            (p == 1 && (pS ?? 0) >= passScore ? 1 : 0);
        int percent = (completedComponents * 20).clamp(0, 100);
        String status = percent >= 100 ? 'completed' : (percent > 0 ? 'in_progress' : 'not_started');
        int isPassed = percent >= 100 ? 1 : 0;

        if (rows.isEmpty) {
          await txn.insert('user_module_progress', {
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
            'practice_score': pS,
            'passing_score': passScore,
            'is_passed': isPassed,
            'last_accessed_at': now,
            'is_synced': 0,
          });
        } else {
          await txn.update(
            'user_module_progress',
            {
              'status': status,
              'progress_percent': percent,
              'history_done': h,
              'character_done': c,
              'gallery_done': g,
              'quiz_done': q,
              'practice_done': p,
              'quiz_score': qS,
              'practice_score': pS,
              'passing_score': passScore,
              'is_passed': isPassed,
              'last_accessed_at': now,
              if (percent >= 100) 'completed_at': now,
              'is_synced': 0,
            },
            where: 'user_id = ? AND module_id = ?',
            whereArgs: [effectiveUserId, moduleId],
          );
        }
      });
    } catch (e) {
      debugPrint('ModuleDao updatePillarsProgress error: $e');
    }
  }

  /// Ambil seluruh progres modul untuk satu pengguna tertentu
  Future<List<Map<String, dynamic>>> getUserModuleProgressList(int userId, {String? userEmail}) async {
    final db = await _getDb();
    if (db == null) return [];
    try {
      final effectiveUserId = await UserDao.resolveEffectiveUserId(
        db,
        userId,
        userEmail: userEmail,
      );

      return await db.query(
        'user_module_progress',
        where: 'user_id = ?',
        whereArgs: [effectiveUserId],
        orderBy: 'module_id ASC',
      );
    } catch (e) {
      debugPrint('ModuleDao getUserModuleProgressList error: $e');
      return [];
    }
  }

  /// Ambil progres satu modul spesifik untuk pengguna
  Future<Map<String, dynamic>?> getUserModuleProgress(int userId, int moduleId) async {
    final db = await _getDb();
    if (db == null) return null;
    try {
      final res = await db.query(
        'user_module_progress',
        where: 'user_id = ? AND module_id = ?',
        whereArgs: [userId, moduleId],
        limit: 1,
      );
      if (res.isNotEmpty) return res.first;
    } catch (e) {
      debugPrint('ModuleDao getUserModuleProgress error: $e');
    }
    return null;
  }

  /// Simpan atau perbarui progres modul pengguna ke SQLite secara atomik (UPSERT)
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
  }) async {
    final db = await _getDb();
    if (db == null) return false;
    try {
      final effectiveUserId = await UserDao.resolveEffectiveUserId(
        db,
        userId,
        userEmail: userEmail,
      );
      final now = DateTime.now().toIso8601String();
      final status = progressPercent >= 100
          ? 'completed'
          : (progressPercent > 0 ? 'in_progress' : 'not_started');

      final existing = await db.query(
        'user_module_progress',
        columns: ['id', 'completed_at'],
        where: 'user_id = ? AND module_id = ?',
        whereArgs: [effectiveUserId, moduleId],
        limit: 1,
      );

      final payload = <String, Object?>{
        'user_id': effectiveUserId,
        'module_id': moduleId,
        'status': status,
        'progress_percent': progressPercent,
        'history_done': historyDone ? 1 : 0,
        'character_done': characterDone ? 1 : 0,
        'gallery_done': galleryDone ? 1 : 0,
        'quiz_done': quizDone ? 1 : 0,
        'practice_done': practiceDone ? 1 : 0,
        'quiz_score': quizScore,
        'practice_score': practiceScore,
        'passing_score': passingScore,
        'is_passed': isPassed ? 1 : 0,
        'completed_at': progressPercent >= 100
            ? (existing.isNotEmpty ? (existing.first['completed_at'] ?? now) : now)
            : null,
        'last_accessed_at': now,
        'is_synced': isSynced ? 1 : 0,
      };

      if (existing.isEmpty) {
        await db.insert('user_module_progress', payload);
      } else {
        await db.update(
          'user_module_progress',
          payload,
          where: 'id = ?',
          whereArgs: [existing.first['id']],
        );
      }
      return true;
    } catch (e) {
      debugPrint('ModuleDao upsertUserModuleProgress error: $e');
      return false;
    }
  }

  static int? _maxNullableInt(int? a, int? b) {
    final best = (a ?? 0) > (b ?? 0) ? (a ?? 0) : (b ?? 0);
    return best > 0 ? best : null;
  }

  /// Menggabungkan satu baris progres modul dari cloud ke SQLite lokal secara atomik (Local-Wins).
  Future<bool> mergeCloudUserModuleProgress({
    required int userId,
    String? userEmail,
    required int moduleId,
    required bool cloudHistoryDone,
    required bool cloudCharacterDone,
    required bool cloudGalleryDone,
    required bool cloudQuizDone,
    required bool cloudPracticeDone,
    int? cloudQuizScore,
    int? cloudPracticeScore,
    int cloudPassingScore = 70,
  }) =>
      mergeCloudUserModuleProgressBatch(
        userId: userId,
        userEmail: userEmail,
        cloudRows: [
          {
            'module_id': moduleId,
            'history_done': cloudHistoryDone,
            'character_done': cloudCharacterDone,
            'gallery_done': cloudGalleryDone,
            'quiz_done': cloudQuizDone,
            'practice_done': cloudPracticeDone,
            'quiz_score': cloudQuizScore,
            'practice_score': cloudPracticeScore,
            'passing_score': cloudPassingScore,
          },
        ],
      );

  /// Menggabungkan banyak baris progres cloud dalam 1 transaksi SQLite tunggal (Local-Wins).
  /// Mencegah progres lokal yang baru dikerjakan tertimpa snapshot lama serta menghindari N+1 transaksi.
  Future<bool> mergeCloudUserModuleProgressBatch({
    required int userId,
    String? userEmail,
    required List<Map<String, dynamic>> cloudRows,
  }) async {
    if (cloudRows.isEmpty) return true;
    final db = await _getDb();
    if (db == null) return false;
    try {
      final effectiveUserId = await UserDao.resolveEffectiveUserId(
        db,
        userId,
        userEmail: userEmail,
      );
      await db.transaction((txn) async {
        final now = DateTime.now().toIso8601String();
        final existingRows = await txn.query(
          'user_module_progress',
          where: 'user_id = ?',
          whereArgs: [effectiveUserId],
        );
        final localByModule = <int, Map<String, Object?>>{
          for (final r in existingRows)
            if (r['module_id'] is int) r['module_id'] as int: r,
        };

        for (final row in cloudRows) {
          final moduleId = row['module_id'] as int? ?? 0;
          if (moduleId <= 0) continue;

          final cloudHistoryDone = row['history_done'] == true;
          final cloudCharacterDone = row['character_done'] == true;
          final cloudGalleryDone = row['gallery_done'] == true;
          final cloudQuizDone = row['quiz_done'] == true;
          final cloudPracticeDone = row['practice_done'] == true;
          final cloudQuizScore = row['quiz_score'] as int?;
          final cloudPracticeScore = row['practice_score'] as int?;
          final cloudPassingScore = row['passing_score'] as int? ?? 70;

          final localRow = localByModule[moduleId];
          final localH = (localRow?['history_done'] as int? ?? 0) == 1;
          final localC = (localRow?['character_done'] as int? ?? 0) == 1;
          final localG = (localRow?['gallery_done'] as int? ?? 0) == 1;
          final localQ = (localRow?['quiz_done'] as int? ?? 0) == 1;
          final localP = (localRow?['practice_done'] as int? ?? 0) == 1;
          final localQS = localRow?['quiz_score'] as int?;
          final localPS = localRow?['practice_score'] as int?;

          final h = localH || cloudHistoryDone;
          final c = localC || cloudCharacterDone;
          final g = localG || cloudGalleryDone;
          final q = localQ || cloudQuizDone;
          final p = localP || cloudPracticeDone;
          final int? qS = _maxNullableInt(localQS, cloudQuizScore);
          final int? pS = _maxNullableInt(localPS, cloudPracticeScore);

          final int completedComponents = (h ? 1 : 0) +
              (c ? 1 : 0) +
              (g ? 1 : 0) +
              (q && (qS ?? 0) >= cloudPassingScore ? 1 : 0) +
              (p && (pS ?? 0) >= cloudPassingScore ? 1 : 0);
          final percent = (completedComponents * 20).clamp(0, 100);
          final isPassed = percent >= 100;
          final status = percent >= 100
              ? 'completed'
              : (percent > 0 ? 'in_progress' : 'not_started');

          final bool localAhead = (localH && !cloudHistoryDone) ||
              (localC && !cloudCharacterDone) ||
              (localG && !cloudGalleryDone) ||
              (localQ && !cloudQuizDone) ||
              (localP && !cloudPracticeDone) ||
              ((localQS ?? 0) > (cloudQuizScore ?? 0)) ||
              ((localPS ?? 0) > (cloudPracticeScore ?? 0));

          final payload = <String, Object?>{
            'user_id': effectiveUserId,
            'module_id': moduleId,
            'status': status,
            'progress_percent': percent,
            'history_done': h ? 1 : 0,
            'character_done': c ? 1 : 0,
            'gallery_done': g ? 1 : 0,
            'quiz_done': q ? 1 : 0,
            'practice_done': p ? 1 : 0,
            'quiz_score': qS,
            'practice_score': pS,
            'passing_score': cloudPassingScore,
            'is_passed': isPassed ? 1 : 0,
            'completed_at': percent >= 100
                ? (localRow?['completed_at'] ?? now)
                : null,
            'last_accessed_at': now,
            'is_synced': localAhead ? 0 : 1,
          };

          if (localRow == null) {
            await txn.insert('user_module_progress', payload);
          } else {
            await txn.update(
              'user_module_progress',
              payload,
              where: 'id = ?',
              whereArgs: [localRow['id']],
            );
          }
        }
      });
      return true;
    } catch (e) {
      debugPrint('ModuleDao mergeCloudUserModuleProgressBatch error: $e');
      return false;
    }
  }
}
