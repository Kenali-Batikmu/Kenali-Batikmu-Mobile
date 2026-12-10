import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/theme/app_theme.dart';

/// Komponen verifikasi kode OTP multi-digit yang dipakai ulang oleh alur Registrasi dan Lupa Kata Sandi.
class OtpVerificationStep extends StatelessWidget {
  final int otpLength;
  final String title;
  final String subtitle;
  final String email;
  final List<TextEditingController> otpControllers;
  final List<FocusNode> otpFocusNodes;
  final VoidCallback onVerifyOtp;
  final VoidCallback onResendOtp;
  final VoidCallback onChangeEmail;
  final int resendSeconds;
  final bool canResend;
  final bool isLoading;
  final String? deliveryNotice;
  final String verifyButtonText;
  final String changeEmailText;

  const OtpVerificationStep({
    super.key,
    required this.otpLength,
    required this.title,
    required this.subtitle,
    required this.email,
    required this.otpControllers,
    required this.otpFocusNodes,
    required this.onVerifyOtp,
    required this.onResendOtp,
    required this.onChangeEmail,
    required this.resendSeconds,
    required this.canResend,
    required this.isLoading,
    this.deliveryNotice,
    this.verifyButtonText = 'Verifikasi Kode',
    this.changeEmailText = 'Ubah Alamat Email',
  }) : assert(otpControllers.length == otpLength),
       assert(otpFocusNodes.length == otpLength);

  void _handleDigitChange(int index, String value) {
    final digitsOnly = value.replaceAll(RegExp(r'\D'), '');

    if (digitsOnly.length > 1) {
      // Mendukung paste kode OTP penuh sekaligus ke salah satu kotak input.
      final startIdx = digitsOnly.length >= otpLength ? 0 : index;
      for (int offset = 0; offset < digitsOnly.length; offset++) {
        final target = startIdx + offset;
        if (target >= otpLength) break;
        final ch = digitsOnly[offset];
        otpControllers[target].value = TextEditingValue(
          text: ch,
          selection: const TextSelection.collapsed(offset: 1),
        );
      }

      final allFilled = otpControllers.every((c) => c.text.length == 1);
      if (allFilled) {
        otpFocusNodes[otpLength - 1].unfocus();
        onVerifyOtp();
      } else {
        final nextIdx = (startIdx + digitsOnly.length).clamp(0, otpLength - 1);
        otpFocusNodes[nextIdx].requestFocus();
      }
      return;
    }

    if (digitsOnly.length == 1) {
      if (index < otpLength - 1) {
        otpFocusNodes[index + 1].requestFocus();
      } else {
        otpFocusNodes[index].unfocus();
        onVerifyOtp();
      }
    } else if (index > 0) {
      otpFocusNodes[index - 1].requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFF7F3EA),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: const Color(0xFFE8DFC8)),
              ),
              child: const Icon(
                Icons.pin_outlined,
                color: Color(0xFFC07F35),
                size: 24,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: AppTheme.notoSerif(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      color: const Color(0xFF2C1B10),
                    ),
                  ),
                  Text(
                    subtitle,
                    style: AppTheme.plusJakartaSans(
                      fontSize: 12,
                      color: const Color(0xFF6B5D52),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Text.rich(
          TextSpan(
            text: 'Kode $otpLength-digit telah dikirimkan ke ',
            style: AppTheme.plusJakartaSans(
              fontSize: 13.5,
              color: const Color(0xFF55473C),
              height: 1.45,
            ),
            children: [
              TextSpan(
                text: email.trim(),
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF2C1B10),
                ),
              ),
              const TextSpan(text: '. Masukkan kode tersebut di bawah ini.'),
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (deliveryNotice != null) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFFE8F5E9),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: const Color(0xFF81C784),
                width: 1.2,
              ),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.mark_email_read_rounded,
                  size: 18,
                  color: Color(0xFF2E7D32),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    deliveryNotice!,
                    style: AppTheme.plusJakartaSans(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: const Color(0xFF1B5E20),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
        ],
        LayoutBuilder(
          builder: (context, constraints) {
            final gap = otpLength > 4 ? (constraints.maxWidth < 260 ? 5.0 : 8.0) : 12.0;
            final totalGap = gap * (otpLength - 1);
            final rawWidth = (constraints.maxWidth - totalGap) / otpLength;
            final boxWidth = rawWidth.clamp(24.0, 58.0);
            final boxHeight = otpLength > 4 ? 54.0 : 62.0;

            return Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List.generate(otpLength, (index) {
                return Padding(
                  padding: EdgeInsets.only(right: index < otpLength - 1 ? gap : 0),
                  child: SizedBox(
                    width: boxWidth,
                    height: boxHeight,
                    child: TextFormField(
                      controller: otpControllers[index],
                      focusNode: otpFocusNodes[index],
                      enabled: !isLoading,
                      keyboardType: TextInputType.number,
                      autofillHints: index == 0 ? const [AutofillHints.oneTimeCode] : null,
                      textAlign: TextAlign.center,
                      style: AppTheme.plusJakartaSans(
                        fontSize: otpLength > 4 ? 20 : 24,
                        fontWeight: FontWeight.bold,
                        color: const Color(0xFF2C1B10),
                      ),
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                      ],
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: const Color(0xFFF7F3EA),
                        contentPadding: EdgeInsets.zero,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: const BorderSide(color: Color(0xFFE8DFC8), width: 1.5),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: const BorderSide(color: Color(0xFFE8DFC8), width: 1.5),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: const BorderSide(color: Color(0xFFC07F35), width: 2),
                        ),
                      ),
                      onChanged: (value) => _handleDigitChange(index, value),
                    ),
                  ),
                );
              }),
            );
          },
        ),
        const SizedBox(height: 20),
        Center(
          child: canResend
              ? TextButton.icon(
                  onPressed: isLoading ? null : onResendOtp,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 44),
                  ),
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: Text(
                    'Kirim Ulang Kode OTP',
                    style: AppTheme.plusJakartaSans(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: AppTheme.primary,
                    ),
                  ),
                )
              : Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    const Icon(
                      Icons.schedule_rounded,
                      size: 15,
                      color: Color(0xFF6B5D52),
                    ),
                    Text(
                      'Kirim ulang kode dalam 00:${resendSeconds.toString().padLeft(2, '0')}',
                      textAlign: TextAlign.center,
                      style: AppTheme.plusJakartaSans(
                        fontSize: 12.5,
                        color: const Color(0xFF6B5D52),
                      ),
                    ),
                  ],
                ),
        ),
        const SizedBox(height: 18),
        SizedBox(
          width: double.infinity,
          height: 52,
          child: ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primary,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            onPressed: isLoading ? null : onVerifyOtp,
            child: isLoading
                ? const SizedBox(
                    height: 22,
                    width: 22,
                    child: CircularProgressIndicator(
                      color: Colors.white,
                      strokeWidth: 2.2,
                    ),
                  )
                : Text(
                    verifyButtonText,
                    style: AppTheme.plusJakartaSans(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
          ),
        ),
        const SizedBox(height: 12),
        Center(
          child: TextButton(
            onPressed: isLoading ? null : onChangeEmail,
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 44),
            ),
            child: Text(
              changeEmailText,
              style: AppTheme.plusJakartaSans(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: const Color(0xFF7A4B29),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
