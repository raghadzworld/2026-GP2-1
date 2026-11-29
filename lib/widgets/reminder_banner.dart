import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons/lucide_icons.dart';

import '../screens/nabeeh_colors.dart';
import '../services/reminder_alarm_service.dart';

/// بانر أعلى الشاشة داخل التطبيق لما يوصل وقت تذكير والتطبيق مفتوح — يبان
/// فوق أي شاشة (مركّب بـ MaterialApp.builder) ويضل ظاهر لين المستخدم يضغط
/// "تم"، لأنه منبّه ولازم ينتبه له.
class ReminderBanner extends StatefulWidget {
  const ReminderBanner({super.key});

  @override
  State<ReminderBanner> createState() => _ReminderBannerState();
}

class _ReminderBannerState extends State<ReminderBanner> {
  /// آخر قائمة انعرضت — نحتفظ فيها عشان النص ما يختفي أثناء حركة الإخفاء.
  List<String> _lastLabels = const [];

  @override
  void initState() {
    super.initState();
    inAppReminderLabels.addListener(_onChange);
  }

  @override
  void dispose() {
    inAppReminderLabels.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    final labels = inAppReminderLabels.value;
    if (labels.isNotEmpty) {
      _lastLabels = labels;
      _vibrate();
    }
    if (mounted) setState(() {});
  }

  /// إشعار النظام ما يطلع والتطبيق مفتوح (البانر بداله)، فاهتزازه كمان ما
  /// يصير — نعوّضه بثلاث نبضات.
  Future<void> _vibrate() async {
    for (var i = 0; i < 3; i++) {
      await HapticFeedback.vibrate();
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
  }

  @override
  Widget build(BuildContext context) {
    final visible = inAppReminderLabels.value.isNotEmpty;

    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: IgnorePointer(
        ignoring: !visible,
        child: AnimatedSlide(
          offset: visible ? Offset.zero : const Offset(0, -1.5),
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
          child: AnimatedOpacity(
            opacity: visible ? 1 : 0,
            duration: const Duration(milliseconds: 300),
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: _ReminderCard(
                  labels: _lastLabels,
                  onDismiss: () => inAppReminderLabels.value = const [],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ReminderCard extends StatelessWidget {
  final List<String> labels;
  final VoidCallback onDismiss;

  const _ReminderCard({required this.labels, required this.onDismiss});

  @override
  Widget build(BuildContext context) {
    const accent = NabeehColors.lightBlue;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Material(
        color: Colors.transparent,
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: accent.withValues(alpha: 0.6), width: 1.6),
            boxShadow: [
              BoxShadow(
                color: accent.withValues(alpha: 0.22),
                blurRadius: 18,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: const Icon(LucideIcons.alarmClock, color: accent, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'تذكير',
                      style: TextStyle(
                        fontFamily: 'IBMPlexSansArabic',
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: NabeehColors.dark,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      labels.join('، '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: 'IBMPlexSansArabic',
                        fontSize: 13,
                        color: NabeehColors.slate500,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: onDismiss,
                style: OutlinedButton.styleFrom(
                  foregroundColor: NabeehColors.darkBlue,
                  backgroundColor: accent.withValues(alpha: 0.08),
                  side: BorderSide(color: accent.withValues(alpha: 0.6)),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  minimumSize: const Size(0, 36),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text(
                  'تم',
                  style: TextStyle(
                    fontFamily: 'IBMPlexSansArabic',
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
