import 'package:flutter/material.dart';

/// ارتفاع بوكس لغة الإشارة — غيّره من هنا وينطبق على كل الصفحات
const double kSignVideoCardHeight = 300;

const Color _navy = Color(0xFF181059);
const Color _cardBorder = Color(0xFFA4ACB0);

// ═════════════════════════════════════════════════════════════════════════════
//  مساحة الفيديو بخلفية زرقاء
// ═════════════════════════════════════════════════════════════════════════════
class SignVideoView extends StatelessWidget {
  final String videoAsset;

  const SignVideoView({super.key, required this.videoAsset});

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(color: _navy);
  }
}

// ═════════════════════════════════════════════════════════════════════════════
//  بوكس كامل مع زر إغلاق
// ═════════════════════════════════════════════════════════════════════════════
class SignVideoCard extends StatelessWidget {
  final String videoAsset;
  final VoidCallback onClose;
  final double height;

  const SignVideoCard({
    super.key,
    required this.videoAsset,
    required this.onClose,
    this.height = kSignVideoCardHeight,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      height: height,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _cardBorder),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(15),
        child: Stack(
          fit: StackFit.expand,
          children: [
            SignVideoView(videoAsset: videoAsset),
            PositionedDirectional(
              top: 8,
              end: 8,
              child: GestureDetector(
                onTap: onClose,
                child: Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: _navy.withValues(alpha: 0.85),
                  ),
                  child: const Icon(
                    Icons.close_rounded,
                    color: Colors.white,
                    size: 20,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

