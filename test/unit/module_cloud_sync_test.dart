import 'package:flutter_test/flutter_test.dart';
import 'package:batikmu/core/database/database_helper.dart';
import '../test_helper.dart';

void main() {
  setupTestEnvironment();

  group('Module Cloud Sync (Non-Empty Cloud Updates + Legacy Guard)', () {
    test('upsertModules memperbarui modul yang sudah ada termasuk swap order_no dan video_url', () async {
      final db = await DatabaseHelper.instance.database;
      expect(db, isNotNull);

      await DatabaseHelper.instance.upsertModules([
        {
          'id': 2,
          'motif_id': 2,
          'title': 'Batik Bokor Kencono (Cloud Update)',
          'description': 'Deskripsi terkurasi terbaru dari Supabase',
          'cover_image': 'assets/images/batik/bokor_kencono_cover.jpg',
          'video_url': 'https://drive.google.com/file/d/NEW_DRIVE_ID_123/view',
          'passing_score': 75,
          'order_no': 1,
        },
        {
          'id': 1,
          'motif_id': 1,
          'title': 'Batik Betawi',
          'description': 'Keceriaan budaya pesisir Batavia berhias ikon ondel-ondel, pucuk rebung, dan warna cerah berani.',
          'cover_image': 'assets/images/batik/betawi_cover.webp',
          'video_url': 'https://drive.google.com/file/d/1wCprvyE7H7dvK3kbeeKWOCSIwGev5eHa/view?usp=drive_link',
          'passing_score': 70,
          'order_no': 10,
        },
      ]);

      final rows = await db!.query('modules', where: 'id IN (1, 2)', orderBy: 'id ASC');
      final m1 = rows.firstWhere((r) => r['id'] == 1);
      final m2 = rows.firstWhere((r) => r['id'] == 2);

      expect(m2['title'], equals('Batik Bokor Kencono (Cloud Update)'));
      expect(m2['cover_image'], equals('assets/images/batik/bokor_kencono_cover.webp'));
      expect(m2['video_url'], equals('https://drive.google.com/file/d/NEW_DRIVE_ID_123/view'));
      expect(m2['passing_score'], equals(75));
      expect(m2['order_no'], equals(1));
      expect(m1['order_no'], equals(10));
    });

    test('upsertModuleContents dan upsertModuleGalleryImages menormalisasi .jpg ke .webp', () async {
      final db = await DatabaseHelper.instance.database;
      expect(db, isNotNull);

      await DatabaseHelper.instance.moduleDao.upsertModuleContents([
        {
          'id': 532,
          'module_id': 1,
          'pillar': 'karakteristik',
          'title': 'Struktur Utama Motif',
          'body': 'Isi materi terbaru dari cloud',
          'badge': 'Struktur Utama',
          'order_no': 5,
          'image_url': 'assets/images/batik/betawi_gal_1.jpg',
        },
      ]);

      await DatabaseHelper.instance.moduleDao.upsertModuleGalleryImages([
        {
          'id': 1,
          'module_id': 1,
          'image_url': 'assets/images/batik/betawi_gal_1.jpg',
          'caption': 'Caption cloud terbaru',
          'order_no': 1,
        },
      ]);

      final mc = await db!.query('module_contents', where: 'id = 532');
      final mg = await db.query('module_gallery_images', where: 'id = 1');

      expect(mc.first['body'], equals('Isi materi terbaru dari cloud'));
      expect(mc.first['image_url'], equals('assets/images/batik/betawi_gal_1.webp'));
      expect(mg.first['caption'], equals('Caption cloud terbaru'));
      expect(mg.first['image_url'], equals('assets/images/batik/betawi_gal_1.webp'));
    });
  });
}
