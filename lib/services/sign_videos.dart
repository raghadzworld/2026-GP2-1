import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:video_player/video_player.dart';

/// روابط مقاطع لغة الإشارة في Cloudinary.
/// المفتاح = اسم المقطع المستخدم في الكود (بدون assets/videos/ و .mp4)
/// المقاطع اللي ما وصلت للحين تستخدم _kTempVideo مؤقتًا — بدّليه برابطها لما يوصل.
const String _kTempVideo =
    'https://res.cloudinary.com/uawgdtyg/video/upload/v1796114472/Teset.mp4';

const Map<String, String> kSignVideoUrls = {
  'welcomeVideo':
      'https://res.cloudinary.com/uawgdtyg/video/upload/v1796113854/welcome.mp4',
  'sign_categories':
      'https://res.cloudinary.com/uawgdtyg/video/upload/v1796113771/sign_categories.mp4',
  'sign_add_edit_category':
      'https://res.cloudinary.com/uawgdtyg/video/upload/v1796113708/sign_add_edit_category.mp4',
  'sign_reminders':
      'https://res.cloudinary.com/uawgdtyg/video/upload/v1796113787/sign_reminders.mp4',
  'sign_emergency':
      'https://res.cloudinary.com/uawgdtyg/video/upload/v1796113684/sign_emergency.mp4',
  'sign_add_reminder': _kTempVideo,
  'sign_edit_reminder': _kTempVideo,
  'sign_change_password': _kTempVideo,
  'sign_communication': _kTempVideo,
  'sign_contacts': _kTempVideo,
  'sign_edit_profile': _kTempVideo,
  'sign_faq': _kTempVideo,
  'sign_listening': _kTempVideo,
  'sign_location': _kTempVideo,
  'sign_settings': _kTempVideo,
};

/// إذا المقطع محفوظ في الجوال يشغّله منه (بدون إنترنت)،
/// وإذا لا يشغّله من الرابط ويحفظه بالخلفية للمرات الجاية.
Future<VideoPlayerController> signVideoController(String videoAsset) async {
  final name = videoAsset.split('/').last.replaceAll('.mp4', '');
  final url = kSignVideoUrls[name];
  if (url == null || url.isEmpty) {
    throw Exception('No sign video URL for $name');
  }

  final cached = await DefaultCacheManager()
      .getFileFromCache(url)
      .timeout(const Duration(seconds: 3), onTimeout: () => null);
  if (cached != null) return VideoPlayerController.file(cached.file);

  DefaultCacheManager().downloadFile(url).ignore();
  return VideoPlayerController.networkUrl(Uri.parse(url));
}
