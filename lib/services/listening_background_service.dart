import 'dart:async';
import 'dart:typed_data';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../firebase_options.dart';
import '../features/categories/data/models/sound_setting_model.dart';
import '../features/categories/data/services/category_service.dart';
import 'audio_utils.dart';
import 'event_classifier_service.dart';
import 'location_category_switcher.dart';
import 'watch_audio_socket.dart';
import 'watch_auth.dart';
import 'watch_link.dart';

const kListeningNotificationChannelId = 'nabeeh_listening_channel';
const kListeningNotificationId = 8901;

const Map<String, String> _kCategoryLabels = {
  'doorbell': 'جرس الباب',
  'knock': 'طرق على الباب',
  'baby_cry': 'بكاء طفل',
  'fire_alarm': 'إنذار حريق',
  'adhan': 'أذان',
};

const Map<String, String> _kAlertEmojis = {
  'fire_alarm': '🚨',
  'adhan': '🕌',
  'baby_cry': '👶🏻',
  'doorbell': '🔔',
  'knock': '✊🏻',
};

const Map<String, String> _kWatchDetectionCodes = {
  'doorbell': 'D',
  'knock': 'K',
  'baby_cry': 'B',
  'fire_alarm': 'F',
  'adhan': 'A',
};

const Map<String, String> _kApiLabelToSoundId = {
  'doorbell': 'door_bell',
  'knock': 'door_knock',
  'baby_cry': 'baby_cry',
  'fire_alarm': 'fire_alarm',
  'adhan': 'adhan',
};

int _toWatchVibrationCode(int appValue) => 4 - appValue;

const int _kChunkSeconds = 3;
const int _kBytesPerChunk = WatchAudioSocket.sampleRate * 2 * _kChunkSeconds;
const int _kMaxDetectionEntries = 100;

/// يُستدعى مرة وحدة من main() قبل runApp — يجهّز قناة الإشعار الإلزامية
/// ويهيّئ خدمة الخلفية بدون تشغيلها (تشتغل فقط لما المستخدم يضغط المايك).
Future<void> initializeBackgroundService() async {
  final notifications = FlutterLocalNotificationsPlugin();
  const channel = AndroidNotificationChannel(
    kListeningNotificationChannelId,
    'استماع نبيه',
    description: 'يظهر طول ما التطبيق يستمع لصوت الساعة في الخلفية',
    importance: Importance.low,
  );
  await notifications
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >()
      ?.createNotificationChannel(channel);

  await configureListeningService(withLocation: false);
}

/// الواجهة تبلّغ خدمة الاستماع (لو شغالة) إن المجموعات تغيّرت — حفظ مجموعة
/// أو تفعيلها يدويًا — عشان تعيد فحص الموقع وتحمّل إعدادات الأصوات فورًا
/// بدل ما تنتظر الدورة الجاية (دقيقة) أو تكمل بإعدادات قديمة.
Future<void> notifyListeningServiceCategoriesChanged() async {
  final service = FlutterBackgroundService();
  if (await service.isRunning()) service.invoke('categories_changed');
}

/// ‏withLocation يضيف نوع "location" للخدمة، وهذا شرط بأندرويد ١٤+ عشان
/// نقدر نقرا الموقع والتطبيق بالخلفية (لتفعيل المجموعة حسب المكان). ما
/// نضيفه إلا لو صلاحية الموقع ممنوحة فعلاً — بدونها أندرويد يرفض تشغيل
/// الخدمة كلها بـ SecurityException ويوقف الاستماع. لذلك شاشة الاستماع
/// تعيد استدعاء هذي الدالة قبل كل تشغيل حسب حالة الصلاحية وقتها.
Future<void> configureListeningService({required bool withLocation}) async {
  final service = FlutterBackgroundService();
  await service.configure(
    iosConfiguration: IosConfiguration(autoStart: false),
    androidConfiguration: AndroidConfiguration(
      onStart: onListeningServiceStart,
      autoStart: false,
      autoStartOnBoot: false,
      isForegroundMode: true,
      notificationChannelId: kListeningNotificationChannelId,
      foregroundServiceNotificationId: kListeningNotificationId,
      initialNotificationTitle: 'نبيه',
      initialNotificationContent: 'جاري التحضير...',
      // connectedDevice يتطلب صلاحية بلوتوث/USB/NFC حاصلة فعلياً وقت التشغيل
      // (Android يرفضه بـ SecurityException بدونها) — اتصالنا بالساعة واي
      // فاي/TCP عادي وما له علاقة بالبلوتوث، فـ dataSync وحده يوصف حالتنا صح
      // بدون هذا الشرط الإضافي.
      foregroundServiceTypes: [
        AndroidForegroundType.dataSync,
        if (withLocation) AndroidForegroundType.location,
      ],
    ),
  );
}

/// نقطة دخول الخدمة الخلفية — تشتغل بـ isolate منفصل تمامًا عن واجهة التطبيق،
/// فلازم تهيّئ Firebase من جديد وتدير كل شيء بنفسها (اتصال الساعة، التصنيف،
/// إعدادات المجموعة الصوتية، وإرسال النتيجة والاهتزاز للساعة).
@pragma('vm:entry-point')
void onListeningServiceStart(ServiceInstance service) async {
  WidgetsFlutterBinding.ensureInitialized();
  // نأجّل انتظار تهيئة Firebase لآخر لحظة ممكنة (داخل الـ handler وقت
  // الحاجة الفعلية له) بدل ما نوقف تسجيل مستمعي service.on(...) خلفه —
  // لو المستخدم ضغط المايك بسرعة ووصل أول invoke قبل ما نسجّل المستمع،
  // البلجن يتجاهله بصمت بدون أي إعادة محاولة (لا استثناء ولا خطأ)، فتضل
  // الواجهة عالقة على "جاري الاتصال" للأبد. تسجيل المستمعين فورًا يقلّل
  // نافذة السباق هذي لأقل قدر ممكن.
  final firebaseReady = Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );

  // الاتصال الدائم بالساعة — الخدمة تستلمه من عزلة الواجهة طول جلسة
  // الاستماع (takeOver) وترجّعه لها بعدها (release).
  final watchLink = WatchLink.instance;
  // ما نبنيه إلا بعد ما نتأكد إن Firebase انتهت تهيئته — بناؤه فورًا هنا
  // كان يفجّر استثناء غير ملتقط (Firebase.app() قبل ما initializeApp يخلص)
  // يوقف onListeningServiceStart بالكامل قبل ما يوصل لتسجيل service.on(...)،
  // يعني كل ضغطة مايك تعلّق للأبد بدون ما يوصل أي رد للواجهة أبدًا.
  CategoryService? categoryService;
  final pcmBuffer = <int>[];
  final detections = <Map<String, String>>[];
  Map<String, SoundSettingModel> activeSoundSettings = {
    for (final sound in CategoryService.defaultSounds) sound.soundId: sound,
  };

  Timer? locationTimer;
  Timer? batteryTimer;
  bool isCheckingLocation = false;
  bool locationRecheckPending = false;

  bool isListening = false;
  bool isConnecting = false;
  bool isClassifying = false;
  bool hasReceivedAudio = false;
  double audioLevel = 0.0;
  String statusText = 'الميكروفون متوقف';

  void emitUpdate() {
    service.invoke('update', {
      'isListening': isListening,
      'isConnecting': isConnecting,
      'statusText': statusText,
      'audioLevel': audioLevel,
      'detections': detections,
    });
  }

  Future<void> setNotification(String content) async {
    if (service is AndroidServiceInstance) {
      await service.setForegroundNotificationInfo(
        title: 'نبيه يستمع',
        content: content,
      );
    }
  }

  Future<void> loadActiveSoundSettings() async {
    try {
      categoryService ??= CategoryService.withDefaults();
      final categories = await categoryService!.getCategories();
      final activeMatches = categories.where((c) => c.isEnabled);
      if (activeMatches.isEmpty) return;
      final active = activeMatches.first;
      activeSoundSettings = {
        for (final sound in active.sounds) sound.soundId: sound,
      };
    } catch (_) {
      // نكمل بالإعدادات الافتراضية لو تعذر التحميل
    }
  }

  // تفعيل المجموعة حسب الموقع — نتحقق أول ما يبدأ الاستماع وبعدها كل دقيقة
  Future<void> checkLocationCategory({bool isNewSession = false}) async {
    if (!isListening) return;
    // فحص شغّال الحين ممكن يكون قرا المجموعات قبل آخر تعديل — نعيد بعده
    if (isCheckingLocation) {
      locationRecheckPending = true;
      return;
    }
    isCheckingLocation = true;
    try {
      categoryService ??= CategoryService.withDefaults();
      final switched = await LocationCategorySwitcher.checkAndSwitch(
        categoryService!,
        isNewListeningSession: isNewSession,
      );
      if (switched != null && isListening) {
        final category = switched.category;
        activeSoundSettings = {
          for (final sound in category.sounds) sound.soundId: sound,
        };
        if (switched.isReturn) {
          statusText = 'تمت العودة لمجموعة "${category.name}"';
          await setNotification(
            'غادرت موقع المجموعة، فتمت العودة لمجموعة "${category.name}"',
          );
        } else {
          statusText = 'تم تفعيل "${category.name}" حسب موقعك';
          await setNotification('تم تفعيل مجموعة "${category.name}" حسب موقعك');
        }
        emitUpdate();
        // شاشة المجموعات (لو مفتوحة) تحدّث نفسها
        service.invoke('category_switched', {'categoryId': category.id});
      }
    } finally {
      isCheckingLocation = false;
      if (locationRecheckPending) {
        locationRecheckPending = false;
        unawaited(checkLocationCategory());
      }
    }
  }

  // البث يمنع وصول حالة الساعة، فنوقفه لحظيًا كل ٣ دقايق عشان نقرا
  // البطارية (WatchLink يطلّع تنبيه الشحن المنخفض لما يقرا الحالة).
  void startBatteryChecks() {
    batteryTimer?.cancel();
    batteryTimer = Timer.periodic(const Duration(minutes: 3), (_) {
      if (isListening) unawaited(watchLink.pollStatusPausingAudio());
    });
  }

  void startLocationChecks() {
    locationTimer?.cancel();
    unawaited(checkLocationCategory(isNewSession: true));
    locationTimer = Timer.periodic(
      const Duration(minutes: 1),
      (_) => checkLocationCategory(),
    );
  }

  Future<void> classifyChunk(Uint8List pcmChunk) async {
    isClassifying = true;
    final wavBytes = pcm16ToWav(
      pcmChunk,
      sampleRate: WatchAudioSocket.sampleRate,
    );
    try {
      final result = await EventClassifierService.classifyWavChunk(wavBytes);
      if (!isListening) return;

      final emoji = _kAlertEmojis[result.label];
      final soundId = _kApiLabelToSoundId[result.label];
      final soundSetting = soundId != null
          ? activeSoundSettings[soundId]
          : null;
      final isSoundEnabled = soundSetting?.isEnabled ?? false;

      if (result.shouldAlert && emoji != null && isSoundEnabled) {
        final hour = DateTime.now().hour;
        final isAm = hour < 12;
        final hour12 = hour % 12 == 0 ? 12 : hour % 12;
        final minute = DateTime.now().minute.toString().padLeft(2, '0');
        final label = _kCategoryLabels[result.label] ?? result.label;

        detections.insert(0, {
          'emoji': emoji,
          'label': label,
          'time': '$hour12:$minute ${isAm ? 'ص' : 'م'}',
        });
        if (detections.length > _kMaxDetectionEntries) {
          detections.removeLast();
        }

        statusText = label;
        await setNotification('آخر اكتشاف: $label');
        emitUpdate();

        final watchCode = _kWatchDetectionCodes[result.label];
        if (watchCode != null) {
          await watchLink.sendDetectionCode(
            watchCode,
            pattern: _toWatchVibrationCode(soundSetting!.vibrationPattern),
            power: _toWatchVibrationCode(soundSetting.vibrationPower),
          );
        }
      }
    } catch (_) {
      // نتجاهل فشل تصنيف مقطع واحد ونكمل بالمقطع اللي بعده
    } finally {
      isClassifying = false;
    }
  }

  DateTime lastLevelEmit = DateTime.fromMillisecondsSinceEpoch(0);
  void onAudioData(Uint8List data) {
    if (!hasReceivedAudio) {
      hasReceivedAudio = true;
      debugPrint(
        'listening: first audio packet received (${data.length} bytes)',
      );
    }
    audioLevel = pcm16PeakAmplitude(data);
    // نحدّث التطبيق بمستوى الصوت كل ١٥٠ملي ثانية بس (مو كل حزمة توصل) —
    // كافي لرسم موجة حية بدون إغراق قناة الاتصال بين الـ isolate والواجهة.
    final now = DateTime.now();
    if (now.difference(lastLevelEmit) > const Duration(milliseconds: 150)) {
      lastLevelEmit = now;
      emitUpdate();
    }

    pcmBuffer.addAll(data);
    if (pcmBuffer.length >= _kBytesPerChunk) {
      final chunk = Uint8List.fromList(pcmBuffer.sublist(0, _kBytesPerChunk));
      pcmBuffer.removeRange(0, _kBytesPerChunk);
      if (!isClassifying) {
        classifyChunk(chunk);
      }
    }
  }

  Future<void> stopListening() async {
    locationTimer?.cancel();
    locationTimer = null;
    batteryTimer?.cancel();
    batteryTimer = null;
    await watchLink.stopAudio();
    await watchLink.release();
    pcmBuffer.clear();
    isListening = false;
    isConnecting = false;
    hasReceivedAudio = false;
    audioLevel = 0.0;
    statusText = 'الميكروفون متوقف';
    emitUpdate();
    await service.stopSelf();
  }

  // انقطاع الاتصال (واي فاي، إعادة تشغيل الساعة) ما يوقف الاستماع —
  // WatchLink يعيد الاتصال بتأخير متزايد ويرجّع البث تلقائيًا، واحنا بس
  // نوضّح للمستخدمة إن الاستماع معلّق مؤقتًا.
  void onLinkStateChanged() {
    if (!isListening) return;
    if (watchLink.connected.value) {
      statusText = 'جاري الاستماع من الساعة...';
      setNotification('يستمع لصوت الساعة الآن');
    } else if (watchLink.needsPairing.value) {
      // المفتاح انرفض/انمسح — إعادة الاتصال ما راح تنجح لين تعيد الإقران.
      statusText = kWatchRepairMessage;
      setNotification('الساعة تحتاج إعادة ربط');
    } else {
      pcmBuffer.clear();
      audioLevel = 0.0;
      statusText = 'انقطع الاتصال بالساعة — جاري إعادة المحاولة...';
      setNotification('انقطع الاتصال بالساعة — جاري إعادة المحاولة');
    }
    emitUpdate();
  }

  watchLink.connected.addListener(onLinkStateChanged);
  watchLink.needsPairing.addListener(onLinkStateChanged);

  service.on('start_listening').listen((event) async {
    // الواجهة تعيد إرسال هذا الطلب كم مرة لين تتأكد إنه وصل (تحسّبًا لسباق
    // بدء الخدمة) — لو أصلاً نتّصل أو متّصلين، بس نأكّد الحالة الحالية
    // ونتجاهل الطلب المكرر بدل ما نبدأ اتصال ثاني فوق الأول.
    if (isConnecting || isListening) {
      emitUpdate();
      return;
    }

    // Mark the request as in progress before discovery. Discovery can take
    // several seconds, and without this guard repeated UI retries could start
    // multiple TCP streams before the first one had finished resolving.
    isConnecting = true;
    statusText = 'جاري الاتصال بالساعة...';
    emitUpdate();

    // نغلّف كل خطوات الاتصال بسقف زمني واحد — لو أي خطوة تعلّقت لأي سبب
    // (تهيئة Firebase، جلب الإعدادات، أو اتصال الساعة نفسه)، ما نخلي
    // الواجهة تعلّق للأبد بانتظار رد ما راح يوصل؛ نطلع خطأ واضح بدلها.
    try {
      await Future(() async {
        await firebaseReady;
        await setNotification('جاري الاتصال بالساعة...');
        pcmBuffer.clear();
        detections.clear();
        await loadActiveSoundSettings();
        await watchLink.takeOver();
        if (!await watchLink.startAudio(
          onAudioData,
          timeout: const Duration(seconds: 25),
        )) {
          throw StateError('Nabeeh Watch was not found on the local network');
        }
      }).timeout(const Duration(seconds: 40));
      isConnecting = false;
      isListening = true;
      statusText = 'جاري الاستماع من الساعة...';
      emitUpdate();
      await setNotification('يستمع لصوت الساعة الآن');
      startLocationChecks();
      startBatteryChecks();
    } catch (e) {
      await watchLink.stopAudio();
      await watchLink.release();
      isConnecting = false;
      isListening = false;
      statusText = watchLink.needsPairing.value
          ? kWatchRepairMessage
          : 'تعذّر الاتصال بالساعة — تأكد من أن الجوال والساعة على نفس الشبكة';
      emitUpdate();
      await service.stopSelf();
    }
  });

  service.on('stop_listening').listen((_) => stopListening());

  service.on('request_status').listen((_) => emitUpdate());

  service.on('categories_changed').listen((_) async {
    if (!isListening) return;
    await checkLocationCategory();
    await loadActiveSoundSettings();
  });
}
