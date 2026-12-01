import 'package:flutter/material.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'nabeeh_colors.dart';
// 👇 Added Sign Language Imports
import '../services/sign_language_mode.dart';
import '../widgets/sign_language_box.dart';
import '../services/reminder_alarm_service.dart';

/// أيام الأسبوع بنفس ترتيب وكتابة اختيار "التكرار".
const List<String> kReminderWeekDays = [
  'الأحد',
  'الاثنين',
  'الثلاثاء',
  'الأربعاء',
  'الخميس',
  'الجمعة',
  'السبت',
];

/// نص التكرار المختصر (يُستخدم هنا وبقائمة المنبهات) — عشان ما يطلع النص
/// برا حدود الخانة لما تنختار أيام كثيرة: ٦ أيام تظهر "كل يوم عدا ..."
/// بدل قائمة طويلة.
String reminderRepeatText(List<dynamic> days) {
  final selected = days.map((d) => d.toString()).toSet();
  if (selected.isEmpty) return 'مطلقاً';
  if (selected.length == 7) return 'يوميًا';
  if (selected.length == 6) {
    final missing = kReminderWeekDays.where((d) => !selected.contains(d));
    if (missing.length == 1) return 'كل يوم عدا ${missing.first}';
  }
  final ordered = [
    ...kReminderWeekDays.where(selected.contains),
    ...selected.where((d) => !kReminderWeekDays.contains(d)),
  ];
  return ordered.join('، ');
}

class AddReminderScreen extends StatefulWidget {
  final String? reminderId;
  final Map<String, dynamic>? existingData;

  const AddReminderScreen({super.key, this.reminderId, this.existingData});

  @override
  State<AddReminderScreen> createState() => _AddReminderScreenState();
}

class _AddReminderScreenState extends State<AddReminderScreen> {
  late int selectedHour;
  late int selectedMinute;
  late bool isAm;

  late FixedExtentScrollController _hourController;
  late FixedExtentScrollController _minuteController;
  late FixedExtentScrollController _amPmController;

  List<String> selectedDays = []; 
  
  // العنوان الافتراضي — يظهر كنص توضيحي بالخانة، ويُستخدم لو ما كتب المستخدم شي
  static const String _kDefaultLabel = "منبه";
  String label = _kDefaultLabel;
  String repeat = "مطلقاً";
  double vibrationPowerValue = 1.0;
  // أنماط الاهتزاز أُلغيت — يبقى نمط ثابت واحد وتتحكم المستخدمة بالقوة فقط
  static const int _kFixedVibrationPattern = 1;

  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();

    if (widget.existingData != null) {
      final data = widget.existingData!;
      final savedLabel = (data['label'] as String?)?.trim() ?? '';
      label = savedLabel.isEmpty ? _kDefaultLabel : savedLabel;

      List<dynamic> daysArray = data['daysActive'] ?? [];
      selectedDays = List<String>.from(daysArray);
      repeat = reminderRepeatText(selectedDays);

      int vp = data['vibrationPower'] ?? 2;
      vibrationPowerValue = (vp - 1).clamp(0, 2).toDouble();

      String timeStr = data['time'] ?? "12:00 ص";
      isAm = timeStr.contains('ص');
      String cleanStr = timeStr.replaceAll('ص', '').replaceAll('م', '').trim();
      List<String> parts = cleanStr.split(':');
      selectedHour = int.tryParse(parts.isNotEmpty ? parts[0] : '12') ?? 12;
      selectedMinute = int.tryParse(parts.length > 1 ? parts[1] : '0') ?? 0;
    } else {
      selectedHour = now.hour > 12
          ? now.hour - 12
          : (now.hour == 0 ? 12 : now.hour);
      selectedMinute = now.minute;
      isAm = now.hour < 12;
    }

    _hourController = FixedExtentScrollController(
      initialItem: selectedHour - 1,
    );
    _minuteController = FixedExtentScrollController(
      initialItem: selectedMinute,
    );
    _amPmController = FixedExtentScrollController(initialItem: isAm ? 0 : 1);
  }

  Future<void> _saveReminder() async {
    setState(() => _isLoading = true);
    try {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      if (uid == null) return;

      final timeString =
          '${selectedHour.toString().padLeft(2, '0')}:${selectedMinute.toString().padLeft(2, '0')} ${isAm ? 'ص' : 'م'}';

      int powerInt = vibrationPowerValue.toInt() + 1;
      const int patternInt = _kFixedVibrationPattern;

      final reminderData = {
        'label': label,
        'time': timeString,
        'daysActive': selectedDays, 
        'isEnabled': widget.existingData?['isEnabled'] ?? true,
        'vibrationPower': powerInt,
        'vibrationPattern': patternInt,
      };

      final remindersRef = FirebaseFirestore.instance
          .collection('User')
          .doc(uid)
          .collection('Reminders');

      String reminderId;
      if (widget.reminderId == null) {
        final doc = await remindersRef.add(reminderData);
        reminderId = doc.id;
      } else {
        reminderId = widget.reminderId!;
        await remindersRef.doc(reminderId).update(reminderData);
      }

      // نجدول (أو نلغي) إنذار المنبّه الحقيقي بمجرد الحفظ — بدل ما ننتظر
      // مزامنة لاحقة. حساب الساعة بصيغة ٢٤ ساعة: ١٢ص تصير ٠، والباقي +١٢
      // للفترة المسائية. بـ try منفصل عشان فشل جدولة الإنذار (مثلاً صلاحية
      // مرفوضة) ما يوقف حفظ المنبّه نفسه في Firestore أو يظهر كخطأ عام
      // مربك — التذكير المحفوظ بيتزامن لاحقًا من شاشة القائمة على أي حال.
      try {
        final isEnabled = reminderData['isEnabled'] as bool;
        if (isEnabled) {
          final hour24 = isAm ? (selectedHour % 12) : (selectedHour % 12) + 12;
          await ReminderAlarmService.scheduleReminder(
            reminderId: reminderId,
            label: label,
            hour24: hour24,
            minute: selectedMinute,
            daysActive: selectedDays,
            vibrationPattern: patternInt,
            vibrationPower: powerInt,
          );
        } else {
          await ReminderAlarmService.cancelReminder(reminderId);
        }
      } catch (e) {
        debugPrint('_saveReminder: alarm scheduling failed — $e');
      }

      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'حدث خطأ: $e',
              style: const TextStyle(fontFamily: 'IBMPlexSansArabic'),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  void dispose() {
    _hourController.dispose();
    _minuteController.dispose();
    _amPmController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        // الكتابة فقط داخل نافذة العنوان — ما نحتاج الصفحة تنضغط خلفها
        resizeToAvoidBottomInset: false,
        body: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Color(0xFFDDEEF8), Color(0xFFF2F9FE), Colors.white],
              stops: [0.0, 0.35, 0.6],
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
            ),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              children: [
                _buildHeader(),
                const SizedBox(height: 40),
                // بوكس لغة الإشارة ثابت فوق المحتوى
                SignLanguageVideoBox(
                  videoAsset: widget.reminderId == null
                      ? 'assets/videos/sign_add_reminder.mp4'
                      : 'assets/videos/sign_edit_reminder.mp4',
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildCustomTimePicker(),
                        const SizedBox(height: 32),
                        _buildSettingCard(
                          icon: LucideIcons.calendarDays,
                          title: 'التكرار',
                          value: repeat,
                          onTap: _showRepeatPicker,
                        ),
                        const SizedBox(height: 12),
                        _buildSettingCard(
                          icon: LucideIcons.tag,
                          title: 'العنوان',
                          value: label,
                          onTap: _showLabelDialog,
                        ),
                        const SizedBox(height: 12),
                        _buildSliderCard(),
                        const SizedBox(height: 40),
                      ],
                    ),
                  ),
                ),
                _buildBottomActions(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.only(top: 64, bottom: 20, right: 20, left: 20),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              GestureDetector(
                onTap: () => Navigator.pop(context),
                child: Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white.withValues(alpha: 0.15),
                    border: Border.all(
                      color: const Color(0xFF181059),
                      width: 1.5,
                    ),
                  ),
                  child: const Directionality(
                    textDirection: TextDirection.ltr,
                    child: Icon(
                      Icons.arrow_forward_ios_rounded,
                      color: Color(0xFF181059),
                      size: 18,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Text(
                widget.reminderId == null ? 'إضافة منبه' : 'تعديل منبه',
                style: const TextStyle(
                  fontFamily: 'IBMPlexSansArabic',
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF181059),
                ),
              ),
            ],
          ),
          // 👇 Replaced with active Toggle logic
          ValueListenableBuilder<bool>(
            valueListenable: signLanguageModeNotifier,
            builder: (context, isActive, _) => GestureDetector(
              onTap: () {
                signLanguageModeNotifier.value = !isActive;
              },
              child: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: isActive
                      ? const LinearGradient(
                          colors: [
                            Color(0xFF0B4D2C),
                            Color(0xFF0B4D2C),
                            NabeehColors.green,
                          ],
                          stops: [0.09, 0.30, 1.0],
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                        )
                      : const LinearGradient(
                          colors: [
                            Color(0xFF181059),
                            Color(0xFF181059),
                            Color(0xFF1773CF),
                          ],
                          stops: [0.09, 0.30, 1.0],
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                        ),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.25),
                    width: 1.5,
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Image.asset(
                    'assets/images/icon_signLan.png',
                    color: Colors.white,
                    colorBlendMode: BlendMode.srcIn,
                    fit: BoxFit.contain,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCustomTimePicker() {
    return Container(
      height: 240,
      decoration: BoxDecoration(
        color: NabeehColors.slate50,
        borderRadius: BorderRadius.circular(32),
        border: Border.all(color: NabeehColors.slate100),
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            height: 64,
            margin: const EdgeInsets.symmetric(horizontal: 16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              boxShadow: [
                BoxShadow(
                  color: NabeehColors.dark.withValues(alpha: 0.05),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SizedBox(
                width: 80,
                child: ListWheelScrollView.useDelegate(
                  controller: _minuteController,
                  itemExtent: 64,
                  perspective: 0.005,
                  physics: const FixedExtentScrollPhysics(),
                  onSelectedItemChanged: (index) =>
                      setState(() => selectedMinute = index),
                  childDelegate: ListWheelChildBuilderDelegate(
                    childCount: 60,
                    builder: (context, index) {
                      final isSelected = index == selectedMinute;
                      return Center(
                        child: Text(
                          index.toString().padLeft(2, '0'),
                          style: TextStyle(
                            fontFamily: 'IBMPlexSansArabic',
                            fontSize: isSelected ? 28 : 20,
                            fontWeight: isSelected
                                ? FontWeight.w900
                                : FontWeight.bold,
                            color: isSelected
                                ? NabeehColors.darkBlue
                                : NabeehColors.slate300,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
              const Text(
                ':',
                style: TextStyle(
                  fontSize: 32,
                  fontWeight: FontWeight.bold,
                  color: NabeehColors.slate400,
                  height: 0.8,
                ),
              ),
              SizedBox(
                width: 80,
                child: ListWheelScrollView.useDelegate(
                  controller: _hourController,
                  itemExtent: 64,
                  perspective: 0.005,
                  physics: const FixedExtentScrollPhysics(),
                  onSelectedItemChanged: (index) =>
                      setState(() => selectedHour = index + 1),
                  childDelegate: ListWheelChildBuilderDelegate(
                    childCount: 12,
                    builder: (context, index) {
                      final val = index + 1;
                      final isSelected = val == selectedHour;
                      return Center(
                        child: Text(
                          val.toString().padLeft(2, '0'),
                          style: TextStyle(
                            fontFamily: 'IBMPlexSansArabic',
                            fontSize: isSelected ? 28 : 20,
                            fontWeight: isSelected
                                ? FontWeight.w900
                                : FontWeight.bold,
                            color: isSelected
                                ? NabeehColors.darkBlue
                                : NabeehColors.slate300,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(width: 16),
              SizedBox(
                width: 70,
                child: ListWheelScrollView.useDelegate(
                  controller: _amPmController,
                  itemExtent: 64,
                  perspective: 0.005,
                  physics: const FixedExtentScrollPhysics(),
                  onSelectedItemChanged: (index) =>
                      setState(() => isAm = index == 0),
                  childDelegate: ListWheelChildListDelegate(
                    children: [
                      Center(
                        child: Icon(
                          LucideIcons.sun,
                          size: isAm ? 32 : 24,
                          color: isAm
                              ? NabeehColors.yellow
                              : NabeehColors.slate300,
                        ),
                      ),
                      Center(
                        child: Icon(
                          LucideIcons.moon,
                          size: !isAm ? 32 : 24,
                          color: !isAm
                              ? NabeehColors.darkBlue
                              : NabeehColors.slate300,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSettingCard({
    required IconData icon,
    required String title,
    required String value,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
        decoration: BoxDecoration(
          color: NabeehColors.slate50,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: NabeehColors.slate100),
        ),
        child: Row(
          children: [
            Icon(icon, color: NabeehColors.slate400, size: 20),
            const SizedBox(width: 16),
            Text(
              title,
              style: const TextStyle(
                fontFamily: 'IBMPlexSansArabic',
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: NabeehColors.dark,
              ),
            ),
            const SizedBox(width: 16),
            // القيمة تاخذ المساحة الباقية فقط، والنص الطويل يلتف لسطرين
            // ثم يختصر بـ "..." بدل ما يطلع برا الخانة
            Expanded(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Flexible(
                    child: Text(
                      value,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.end,
                      style: const TextStyle(
                        fontFamily: 'IBMPlexSansArabic',
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: NabeehColors.darkBlue,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Icon(
                    Icons.arrow_forward_ios_rounded,
                    color: NabeehColors.slate300,
                    size: 14,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSliderCard() {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: NabeehColors.slate50,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: NabeehColors.slate100),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(LucideIcons.zap, color: NabeehColors.slate400, size: 20),
              SizedBox(width: 16),
              Text(
                'قوة الاهتزاز',
                style: TextStyle(
                  fontFamily: 'IBMPlexSansArabic',
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: NabeehColors.dark,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              const Text(
                'خفيف',
                style: TextStyle(
                  fontFamily: 'IBMPlexSansArabic',
                  color: NabeehColors.slate400,
                  fontSize: 12,
                  fontWeight: FontWeight.w900,
                ),
              ),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 4,
                    activeTrackColor: NabeehColors.darkBlue,
                    inactiveTrackColor: NabeehColors.slate200,
                    thumbColor: NabeehColors.background,
                    thumbShape: const RoundSliderThumbShape(
                      enabledThumbRadius: 12,
                    ),
                    overlayColor: NabeehColors.darkBlue.withValues(alpha: 0.2),
                  ),
                  child: Slider(
                    value: vibrationPowerValue,
                    min: 0,
                    max: 2,
                    divisions: 2,
                    onChanged: (val) =>
                        setState(() => vibrationPowerValue = val),
                  ),
                ),
              ),
              const Text(
                'قوي',
                style: TextStyle(
                  fontFamily: 'IBMPlexSansArabic',
                  color: NabeehColors.slate400,
                  fontSize: 12,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _showRepeatPicker() {
    final days = [
      'الأحد',
      'الاثنين',
      'الثلاثاء',
      'الأربعاء',
      'الخميس',
      'الجمعة',
      'السبت',
    ];

    showModalBottomSheet(
      context: context,
      backgroundColor: NabeehColors.background,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
      ),
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            return Directionality(
              textDirection: TextDirection.rtl,
              child: Column(
                children: [
                  const Padding(
                    padding: EdgeInsets.all(24.0),
                    child: Text(
                      'التكرار',
                      style: TextStyle(
                        fontFamily: 'IBMPlexSansArabic',
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: NabeehColors.dark,
                      ),
                    ),
                  ),
                  Expanded(
                    child: ListView.builder(
                      itemCount: days.length,
                      itemBuilder: (context, index) {
                        final day = days[index];
                        final isSelected = selectedDays.contains(day);
                        return CheckboxListTile(
                          title: Text(
                            day,
                            style: const TextStyle(
                              fontFamily: 'IBMPlexSansArabic',
                              fontWeight: FontWeight.w600,
                              color: NabeehColors.dark,
                            ),
                          ),
                          value: isSelected,
                          activeColor: NabeehColors.darkBlue,
                          side: const BorderSide(
                            color: NabeehColors.slate300,
                            width: 2,
                          ),
                          checkboxShape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(6),
                          ),
                          onChanged: (bool? val) {
                            setSheetState(() {
                              if (val == true) {
                                selectedDays.add(day);
                              } else {
                                selectedDays.remove(day);
                              }
                              selectedDays.sort((a, b) => days.indexOf(a).compareTo(days.indexOf(b)));
                            });
                            setState(() {
                              repeat = reminderRepeatText(selectedDays);
                            });
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  void _showLabelDialog() {
    // لو العنوان هو الافتراضي تبدأ الخانة فاضية (والافتراضي يظهر كنص توضيحي)،
    // فالمستخدم يكتب مباشرة بدون ما يمسح "منبه" بنفسه
    TextEditingController controller = TextEditingController(
      text: label == _kDefaultLabel ? '' : label,
    );
    showDialog(
      context: context,
      builder: (context) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          scrollable: true,
          backgroundColor: NabeehColors.background,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          title: const Text(
            'العنوان',
            style: TextStyle(
              fontFamily: 'IBMPlexSansArabic',
              color: NabeehColors.dark,
              fontWeight: FontWeight.w900,
            ),
          ),
          content: TextField(
            controller: controller,
            autofocus: true,
            maxLength: 30,
            style: const TextStyle(
              fontFamily: 'IBMPlexSansArabic',
              fontWeight: FontWeight.w600,
            ),
            decoration: InputDecoration(
              hintText: _kDefaultLabel,
              hintStyle: const TextStyle(
                fontFamily: 'IBMPlexSansArabic',
                fontWeight: FontWeight.w600,
                color: NabeehColors.slate400,
              ),
              filled: true,
              fillColor: NabeehColors.slate50,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 20,
                vertical: 16,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide.none,
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: const BorderSide(
                  color: NabeehColors.darkBlue,
                  width: 1.5,
                ),
              ),
            ),
          ),
          actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          actions: [
            Row(
              children: [
                Expanded(
                  child: Container(
                    height: 52,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      gradient: const LinearGradient(
                        colors: [Color(0xFF181059), Color(0xFF1773CF)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                    ),
                    child: ElevatedButton(
                      onPressed: () {
                        final typed = controller.text.trim();
                        setState(
                          () => label = typed.isEmpty ? _kDefaultLabel : typed,
                        );
                        Navigator.pop(context);
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.transparent,
                        shadowColor: Colors.transparent,
                        padding: EdgeInsets.zero,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(LucideIcons.save, color: Colors.white, size: 18),
                          SizedBox(width: 6),
                          Text(
                            'حفظ',
                            style: TextStyle(
                              fontFamily: 'IBMPlexSansArabic',
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Container(
                    height: 52, 
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: NabeehColors.slate200,
                        width: 1.5,
                      ),
                    ),
                    child: TextButton(
                      onPressed: () => Navigator.pop(context),
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            LucideIcons.x,
                            color: NabeehColors.slate500,
                            size: 18,
                          ),
                          SizedBox(width: 6),
                          Text(
                            'إلغاء',
                            style: TextStyle(
                              fontFamily: 'IBMPlexSansArabic',
                              color: NabeehColors.slate500,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomActions() {
    return Container(
      padding: const EdgeInsets.all(32),
      decoration: const BoxDecoration(
        color: NabeehColors.background,
        border: Border(top: BorderSide(color: NabeehColors.slate100)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Container(
              height: 54,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                gradient: const LinearGradient(
                  colors: [Color(0xFF181059), Color(0xFF1773CF)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.25),
                  width: 1.5,
                ),
              ),
              child: TextButton(
                onPressed: _isLoading 
                    ? null 
                    : _saveReminder,
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                child: _isLoading
                    ? const SizedBox(
                        height: 20,
                        width: 20,
                        child: CircularProgressIndicator(
                          color: Colors.white,
                          strokeWidth: 2,
                        ),
                      )
                    : Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(
                            LucideIcons.save,
                            color: Colors.white,
                            size: 18,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            widget.reminderId == null
                                ? 'إضافة المنبه'
                                : 'تحديث المنبه',
                            style: const TextStyle(
                              fontFamily: 'IBMPlexSansArabic',
                              fontWeight: FontWeight.bold,
                              fontSize: 16,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Container(
              height: 54,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: const Color.fromARGB(255, 235, 233, 229),
                ),
              ),
              child: TextButton(
                onPressed: () => Navigator.pop(context),
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                child: const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(LucideIcons.x, color: NabeehColors.slate500, size: 18),
                    SizedBox(width: 6),
                    Text(
                      'إلغاء',
                      style: TextStyle(
                        color: NabeehColors.slate500,
                        fontWeight: FontWeight.bold,
                        fontFamily: 'IBMPlexSansArabic',
                        fontSize: 16,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}