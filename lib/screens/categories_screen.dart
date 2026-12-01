import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:lucide_icons/lucide_icons.dart';
import '../features/categories/data/models/category_model.dart';
import '../features/categories/data/models/location_trigger_model.dart';
import '../features/categories/data/models/sound_setting_model.dart';
import '../features/categories/data/services/category_service.dart';
import '../services/listening_background_service.dart';
import '../services/location_category_switcher.dart';
import '../services/sign_language_mode.dart';
import '../widgets/custom_widgets.dart';
import '../widgets/sign_video_card.dart';
import 'nabeeh_colors.dart';
import 'add_edit_category_screen.dart';

/// فيديو لغة الإشارة لهذي الصفحة — غيّر الاسم لاسم ملفك
const String _kSignVideoAsset = 'assets/videos/sign_categories.mp4';

class CategoriesScreen extends StatefulWidget {
  const CategoriesScreen({super.key});

  @override
  State<CategoriesScreen> createState() => _CategoriesScreenState();
}

class _CategoriesScreenState extends State<CategoriesScreen> {
  final CategoryService _service = CategoryService.withDefaults();
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  List<CategoryModel> _categories = [];
  bool _isLoading = true;
  String _searchQuery = '';
  StreamSubscription<Map<String, dynamic>?>? _switchSub;

  @override
  void initState() {
    super.initState();
    _initialize();
    // خدمة الاستماع فعّلت مجموعة حسب الموقع — نعيد التحميل عشان تبان فورًا
    _switchSub = FlutterBackgroundService()
        .on('category_switched')
        .listen((_) => _initialize());
  }

  @override
  void dispose() {
    _switchSub?.cancel();
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  List<CategoryModel> get _filteredCategories {
    final query = _searchQuery.trim().toLowerCase();
    if (query.isEmpty) return _categories;

    return _categories
        .where((category) => category.name.toLowerCase().contains(query))
        .toList();
  }

  // تضمن أن المجموعة المفعّلة تكون دائماً في أول القائمة
  List<CategoryModel> _sortActiveFirst(List<CategoryModel> list) {
    final sorted = [...list];
    final activeIndex = sorted.indexWhere((c) => c.isEnabled);
    if (activeIndex > 0) {
      final active = sorted.removeAt(activeIndex);
      sorted.insert(0, active);
    }
    return sorted;
  }

  Future<void> _initialize() async {
    try {
      final categories = await _service.initializeForUser();
      if (mounted) {
        setState(() {
          _categories = _sortActiveFirst(categories);
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('تعذّر تحميل الفئات: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  // تحديث الفئة في الذاكرة مباشرة — يمرر القائمة الحالية لتجنب قراءة Firestore
  Future<void> _setActiveCategory(String id) async {
    try {
      await _service.setActiveCategory(id, currentCategories: _categories);
      await LocationCategorySwitcher.onManualActivation();
      unawaited(notifyListeningServiceCategoriesChanged());
      setState(() {
        final updated = _categories
            .map((c) => c.copyWith(isEnabled: c.id == id))
            .toList();
        _categories = _sortActiveFirst(updated);
      });

      // نرجّع المستخدم لأعلى الصفحة عشان يشوف المجموعة المُفعَّلة
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          0,
          duration: const Duration(milliseconds: 400),
          curve: Curves.easeOut,
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('تعذّر التفعيل: $e'),
              backgroundColor: Colors.red),
        );
      }
    }
  }

  // حذف الفئة من الذاكرة مباشرة — wasActive يُحسب قبل العملية
  Future<void> _deleteCategory(String id) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Row(
            children: [
              Icon(LucideIcons.alertTriangle, color: Colors.red),
              SizedBox(width: 10),
              Text(
                'حذف المجموعة',
                style: TextStyle(
                  fontFamily: 'IBMPlexSansArabic',
                  fontWeight: FontWeight.bold,
                  color: Colors.red,
                ),
              ),
            ],
          ),
          content: const Text(
            'هل أنت متأكد من رغبتك في حذف هذه المجموعة نهائياً؟',
            style: TextStyle(fontFamily: 'IBMPlexSansArabic', fontSize: 16),
          ),
          actionsPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          actions: [
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    style: OutlinedButton.styleFrom(
                      fixedSize: const Size.fromHeight(50),
                      padding: EdgeInsets.zero,
                      side: const BorderSide(color: Colors.redAccent, width: 1.2),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(LucideIcons.trash2, color: Colors.redAccent, size: 18),
                        SizedBox(width: 6),
                        Text(
                          'حذف',
                          style: TextStyle(
                            fontFamily: 'IBMPlexSansArabic',
                            fontWeight: FontWeight.bold,
                            color: Colors.redAccent,
                            fontSize: 16,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    style: TextButton.styleFrom(
                      fixedSize: const Size.fromHeight(50),
                      padding: EdgeInsets.zero,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: const BorderSide(color: Color.fromARGB(255, 235, 233, 229)),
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
                            fontFamily: 'IBMPlexSansArabic',
                            color: NabeehColors.slate500,
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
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
      ),
    );

    if (confirm != true) return;

    // يُحسب قبل الاستدعاء لضمان الدقة
    final wasActive = _categories.any((c) => c.id == id && c.isEnabled);
    try {
      // يمرر القائمة الحالية ويستقبل ID الفئة التي فُعِّلت (إن وُجدت)
      final activatedId = await _service.deleteCategory(
        id,
        currentCategories: _categories,
      );
      setState(() {
        _categories = _categories.where((c) => c.id != id).toList();
        if (wasActive && activatedId != null) {
          final idx = _categories.indexWhere((c) => c.id == activatedId);
          if (idx >= 0) {
            _categories[idx] = _categories[idx].copyWith(isEnabled: true);
          }
        }
        _categories = _sortActiveFirst(_categories);
      });
    } on StateError {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('لا يمكن حذف الفئة الوحيدة'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('تعذّر الحذف: $e'),
              backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _navigateToAddEdit({CategoryModel? category}) async {
    final result = await Navigator.push<Object>(
      context,
      MaterialPageRoute(
        builder: (_) => AddEditCategoryScreen(
          category: category,
          service: _service,
          existingCategories: _categories,
        ),
      ),
    );

    if (result == null) return;

    if (result is CategoryModel) {
      setState(() {
        final index = _categories.indexWhere((c) => c.id == result.id);
        if (index >= 0) {
          // تعديل: استبدل في مكانه
          _categories[index] = result;
        } else {
          // إضافة: أضفه للقائمة
          _categories = [..._categories, result];
        }
        _categories = _sortActiveFirst(_categories);
      });
    } else if (result is DeletedCategoryResult) {
      setState(() {
        _categories = _categories.where((c) => c.id != result.id).toList();
        if (result.activatedId != null) {
          final idx = _categories.indexWhere((c) => c.id == result.activatedId);
          if (idx >= 0) {
            _categories[idx] = _categories[idx].copyWith(isEnabled: true);
          }
        }
        _categories = _sortActiveFirst(_categories);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final filteredCategories = _filteredCategories;

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Color(0xFFDDEEF8), Color(0xFFF2F9FE), Colors.white],
              stops: [0.0, 0.35, 0.6],
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
            ),
          ),
          child: Column(
            children: [
              _buildHeader(context),
              // بوكس لغة الإشارة ثابت فوق (مثل صفحة تسجيل الدخول)
              _buildSignVideoBox(),
              Expanded(
                child: _isLoading
                    ? const Center(child: CircularProgressIndicator())
                    : DefaultTextStyle.merge(
                        style: const TextStyle(fontFamily: 'IBMPlexSansArabic'),
                        child: SingleChildScrollView(
                          controller: _scrollController,
                          physics: const BouncingScrollPhysics(),
                          padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _buildCategoriesCountBadge(_categories.length),
                              const SizedBox(height: 12),
                              _buildSearchField(),
                              const SizedBox(height: 16),
                              if (filteredCategories.isEmpty &&
                                  _searchQuery.trim().isNotEmpty)
                                _buildNoSearchResults()
                              else
                                ...filteredCategories.map(
                                  (cat) => Padding(
                                    padding: const EdgeInsets.only(bottom: 16),
                                    child: _buildCategoryCard(cat),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
              ),
              _buildAddButton(),
            ],
          ),
        ),
      ),
    );
  }

  // ─── بوكس فيديو لغة الإشارة (يظهر فقط لما الوضع مفعّل) ─────────────────────
  Widget _buildSignVideoBox() {
    // لما ينفتح الكيبورد يصغر البوكس (مثل صفحة تسجيل الدخول)
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    return ValueListenableBuilder<bool>(
      valueListenable: signLanguageModeNotifier,
      builder: (context, isActive, _) => AnimatedSize(
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeInOut,
        alignment: Alignment.topCenter,
        child: isActive
            ? Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                child: SignVideoCard(
                  key: const ValueKey('sign_video_card'),
                  videoAsset: _kSignVideoAsset,
                  height: keyboardOpen ? 140 : kSignVideoCardHeight,
                  onClose: () => signLanguageModeNotifier.value = false,
                ),
              )
            : const SizedBox(width: double.infinity),
      ),
    );
  }

  // 👇 بادج عدد المجموعات (بنفس أسلوب صفحة المنبهات)
  Widget _buildCategoriesCountBadge(int count) {
    final label = count == 0
        ? 'لا توجد مجموعات'
        : count == 1
            ? 'مجموعة واحدة'
            : '$count مجموعات';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFF181059)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: const BoxDecoration(
              color: Color(0xFF181059),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: const TextStyle(
              fontFamily: 'IBMPlexSansArabic',
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: Color(0xFF181059),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAddButton() {
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
      child: Container(
        height: 60,
        width: double.infinity,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          gradient: const LinearGradient(
            colors: [Color(0xFF181059), Color(0xFF1773CF)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          border: Border.all(color: Colors.white.withValues(alpha: 0.25), width: 1.5),
        ),
        child: TextButton.icon(
          onPressed: () => _navigateToAddEdit(),
          icon: const Icon(LucideIcons.plus, color: Colors.white),
          label: const Text(
            'إضافة مجموعة جديدة',
            style: TextStyle(
              fontFamily: 'IBMPlexSansArabic',
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.bold,
              letterSpacing: 2,
            ),
          ),
          style: TextButton.styleFrom(
            padding: EdgeInsets.zero,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
        ),
      ),
    );
  }

  Widget _buildSearchField() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: NabeehColors.slate100),
      ),
      child: TextField(
        controller: _searchController,
        onChanged: (value) => setState(() => _searchQuery = value),
        textAlign: TextAlign.right,
        style: const TextStyle(
          fontFamily: 'IBMPlexSansArabic',
          color: NabeehColors.darkNavy,
          fontSize: 15,
        ),
        decoration: InputDecoration(
          hintText: 'ابحث عن مجموعة...',
          hintStyle: const TextStyle(
            fontFamily: 'IBMPlexSansArabic',
            color: NabeehColors.slate400,
            fontSize: 14,
          ),
          prefixIcon: const Icon(
            Icons.search_rounded,
            color: NabeehColors.darkNavy,
          ),
          suffixIcon: _searchQuery.isNotEmpty
              ? IconButton(
                  icon: const Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: NabeehColors.slate400,
                  ),
                  onPressed: () {
                    _searchController.clear();
                    setState(() => _searchQuery = '');
                  },
                )
              : null,
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 12,
          ),
        ),
      ),
    );
  }

  // 👇 رسالة "لا توجد نتائج" مُمركزة أفقياً، وتتكيف مع ظهور الكيبورد حتى لا يغطيها
  Widget _buildNoSearchResults() {
    final bool keyboardOpen = MediaQuery.of(context).viewInsets.bottom > 0;

    return Padding(
      padding: EdgeInsets.only(top: keyboardOpen ? 40 : 180),
      child: SizedBox(
        width: double.infinity,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            const Icon(
              Icons.search_off_rounded,
              size: 42,
              color: NabeehColors.slate300,
            ),
            const SizedBox(height: 12),
            const Text(
              'لا توجد مجموعات مطابقة',
              style: TextStyle(
                fontFamily: 'IBMPlexSansArabic',
                color: NabeehColors.slate500,
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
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
                    border: Border.all(color: const Color(0xFF181059), width: 1.5),
                  ),
                  child: const Directionality(
                    textDirection: TextDirection.ltr,
                    child: Icon(Icons.arrow_forward_ios_rounded, color: Color(0xFF181059), size: 18),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              const Text(
                'المجموعات الصوتية',
                style: TextStyle(
                  fontFamily: 'IBMPlexSansArabic',
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF181059),
                ),
              ),
            ],
          ),
          ValueListenableBuilder<bool>(
            valueListenable: signLanguageModeNotifier,
            builder: (context, isActive, _) => GestureDetector(
              onTap: () => signLanguageModeNotifier.value = !isActive,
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
                            NabeehColors.darkNavy,
                            NabeehColors.darkNavy,
                            NabeehColors.lightBlue,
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
                    color: NabeehColors.background,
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

  Widget _buildCategoryCard(CategoryModel category) {
    final enabledSounds =
        category.sounds.where((s) => s.isEnabled).toList();

    return BentoCard(
      border: category.isEnabled
          ? Border.all(color: const Color(0xFF181059), width: 2)
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      category.name,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                        color: NabeehColors.dark,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${enabledSounds.length} أصوات مراقبة',
                      style: const TextStyle(
                        fontSize: 14,
                        color: NabeehColors.slate400,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (category.locationTrigger?.isEnabled ?? false) ...[
                      const SizedBox(height: 10),
                      _buildLocationBadge(category.locationTrigger!),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: category.isEnabled
                      ? NabeehColors.green.withValues(alpha: 0.12)
                      : NabeehColors.slate100,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  category.isEnabled ? 'مفعل' : 'غير مفعل',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: category.isEnabled
                        ? NabeehColors.green
                        : NabeehColors.slate400,
                  ),
                ),
              ),
            ],
          ),
          if (enabledSounds.isNotEmpty) ...[
            const SizedBox(height: 20),
            Wrap(
              textDirection: TextDirection.rtl,
              spacing: 8,
              runSpacing: 8,
              children: enabledSounds.map(_buildSoundChip).toList(),
            ),
          ],
          const SizedBox(height: 24),
          const Divider(color: NabeehColors.slate50),
          const SizedBox(height: 20),

          // ── أزرار تعديل / حذف جنب بعض (بنفس أسلوب صفحة المنبّهات) ──
          Row(
            children: [
              Expanded(
                child: GestureDetector(
                  onTap: () => _navigateToAddEdit(category: category),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: NabeehColors.darkBlue, width: 1.2),
                    ),
                    child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(LucideIcons.edit2, size: 16, color: NabeehColors.darkBlue),
                        SizedBox(width: 6),
                        Text(
                          'تعديل',
                          style: TextStyle(
                            fontFamily: 'IBMPlexSansArabic',
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                            color: NabeehColors.darkBlue,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: GestureDetector(
                  onTap: _categories.length <= 1 ? null : () => _deleteCategory(category.id),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: _categories.length <= 1 ? NabeehColors.slate200 : Colors.redAccent,
                        width: 1.2,
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(LucideIcons.trash2, size: 16,
                            color: _categories.length <= 1 ? NabeehColors.slate300 : Colors.redAccent),
                        const SizedBox(width: 6),
                        Text(
                          'حذف',
                          style: TextStyle(
                            fontFamily: 'IBMPlexSansArabic',
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                            color: _categories.length <= 1 ? NabeehColors.slate300 : Colors.redAccent,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),

          // ── زر تفعيل المجموعة تحت زري تعديل/حذف ──
          if (!category.isEnabled) ...[
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  gradient: const LinearGradient(
                    colors: [Color(0xFF181059), Color(0xFF1773CF)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.25), width: 1.5),
                ),
                child: TextButton(
                  onPressed: () => _setActiveCategory(category.id),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    minimumSize: const Size(0, 36),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  child: const Text(
                    'تفعيل المجموعة',
                    style: TextStyle(
                      fontFamily: 'IBMPlexSansArabic',
                      fontWeight: FontWeight.w700,
                      fontSize: 16,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ─── شريحة "تشتغل تلقائيًا عند وصولك للمكان" ────────────────────────────────
  // ─── شريحة التفعيل حسب الموقع (بنفس شكل شرائح الأصوات) ──────────────────────
Widget _buildLocationBadge(LocationTriggerModel trigger) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    decoration: BoxDecoration(
      color: NabeehColors.slate50,
      border: Border.all(color: NabeehColors.slate100),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        const Icon(
          LucideIcons.mapPin,
          size: 13,
          color: NabeehColors.darkBlue,
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'تتفعل تلقائيًا عند وصولك للموقع',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: NabeehColors.slate500,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'ضمن نطاق ${trigger.radiusMeters.round()} م',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  color: NabeehColors.slate300,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}
  Widget _buildSoundChip(SoundSettingModel sound) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: NabeehColors.slate50,
        border: Border.all(color: NabeehColors.slate100),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(
            _soundIcon(sound.soundId),
            size: 13,
            color: NabeehColors.darkBlue,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  sound.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: NabeehColors.slate500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'اهتزاز ${_intensityLabel(sound.vibrationPower)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    color: NabeehColors.slate300,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  IconData _soundIcon(String soundId) {
    switch (soundId) {
      case 'fire_alarm':
        return LucideIcons.flame;
      case 'door_bell':
        return LucideIcons.bell;
      case 'door_knock':
        return Icons.sensor_door;
      case 'baby_cry':
        return LucideIcons.baby;
      case 'adhan':
        return Icons.mosque;
      default:
        return LucideIcons.volume2;
    }
  }

  String _intensityLabel(int value) {
    switch (value) {
      case 1:
        return 'خفيف';
      case 2:
        return 'متوسط';
      case 3:
        return 'قوي';
      default:
        return '$value';
    }
  }
}
