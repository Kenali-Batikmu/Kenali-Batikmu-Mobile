import 'dart:convert';
import 'package:http/http.dart' as http;
import '../config/env_config.dart';

class EmailSendResult {
  final bool isSuccess;
  final bool isDemoSimulated;
  final String message;

  const EmailSendResult({
    required this.isSuccess,
    required this.isDemoSimulated,
    required this.message,
  });
}

class EmailService {
  // EmailJS API Credentials (dibaca dari .env / --dart-define-from-file=.env)
  static String get _serviceId => EnvConfig.get('EMAILJS_SERVICE_ID');
  static String get _templateId => EnvConfig.get('EMAILJS_TEMPLATE_ID');
  static String get _registerTemplateId {
    final custom = EnvConfig.get('EMAILJS_REGISTER_TEMPLATE_ID');
    return custom.isNotEmpty ? custom : _templateId;
  }

  static String get _publicKey => EnvConfig.get('EMAILJS_PUBLIC_KEY');

  static bool get isConfigured => EnvConfig.hasAllConfigured(const [
        'EMAILJS_SERVICE_ID',
        'EMAILJS_TEMPLATE_ID',
        'EMAILJS_PUBLIC_KEY',
      ]);

  /// Mengirim OTP untuk pemulihan kata sandi melalui EmailJS (wajib produksi, tanpa simulasi).
  static Future<EmailSendResult> sendPasswordResetOtp({
    required String recipientEmail,
    required String recipientName,
    required String otpCode,
  }) {
    return _sendOtpEmail(
      recipientEmail: recipientEmail,
      recipientName: recipientName,
      otpCode: otpCode,
      templateId: _templateId,
      purpose: 'Pemulihan Kata Sandi',
    );
  }

  /// Mengirim OTP untuk verifikasi email pendaftaran akun baru (wajib produksi, tanpa simulasi).
  static Future<EmailSendResult> sendRegistrationOtp({
    required String recipientEmail,
    required String recipientName,
    required String otpCode,
  }) {
    return _sendOtpEmail(
      recipientEmail: recipientEmail,
      recipientName: recipientName,
      otpCode: otpCode,
      templateId: _registerTemplateId,
      purpose: 'Verifikasi Pendaftaran Akun',
    );
  }

  static Future<EmailSendResult> _sendOtpEmail({
    required String recipientEmail,
    required String recipientName,
    required String otpCode,
    required String templateId,
    required String purpose,
  }) async {
    if (!isConfigured || templateId.isEmpty) {
      return const EmailSendResult(
        isSuccess: false,
        isDemoSimulated: false,
        message: 'Layanan email verifikasi belum dikonfigurasi.',
      );
    }

    try {
      final url = Uri.parse('https://api.emailjs.com/api/v1.0/email/send');
      final payload = {
        'service_id': _serviceId,
        'template_id': templateId,
        'user_id': _publicKey,
        'template_params': {
          'to_email': recipientEmail,
          'to_name': recipientName,
          'otp_code': otpCode,
          'purpose': purpose,
          'app_name': 'Kenali Batikmu',
          'valid_minutes': '5',
          'sent_at': DateTime.now().toLocal().toString().split('.').first,
        },
      };

      final response = await http
          .post(
            url,
            headers: {
              'Content-Type': 'application/json',
              'origin': 'http://localhost',
            },
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 10));

      if (response.statusCode == 200 || response.statusCode == 201) {
        return const EmailSendResult(
          isSuccess: true,
          isDemoSimulated: false,
          message: 'Kode verifikasi berhasil dikirim ke alamat email.',
        );
      }

      if (response.statusCode == 403 || response.body.contains('non-browser')) {
        return const EmailSendResult(
          isSuccess: false,
          isDemoSimulated: false,
          message: 'Layanan email menolak permintaan. Pastikan pengaturan API EmailJS aktif.',
        );
      }

      return EmailSendResult(
        isSuccess: false,
        isDemoSimulated: false,
        message: 'Gagal mengirim email verifikasi (kode ${response.statusCode}). Silakan coba lagi.',
      );
    } catch (_) {
      return const EmailSendResult(
        isSuccess: false,
        isDemoSimulated: false,
        message: 'Gagal menghubungi server email. Periksa koneksi internet.',
      );
    }
  }
}
