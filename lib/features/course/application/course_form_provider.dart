import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import 'package:recess/core/models/course.dart';
import 'package:recess/core/models/course_platform.dart';
import 'package:recess/core/models/full_week_course.dart';
import 'package:recess/data/providers/database_providers.dart';
import 'package:recess/data/repositories/course_repository.dart';
import 'package:recess/data/repositories/full_week_course_repository.dart';
import 'package:recess/features/course/application/course_platforms_provider.dart';
import 'package:recess/features/course/domain/unsaved_course_changes.dart';

const _fullWeekPrefix = 'fullweek:';

/// 编辑整周课时传给 `/course/edit` 的 extra。
String fullWeekCourseEditExtra(String id) => '$_fullWeekPrefix$id';

/// 编辑页参数是否指向整周课。
bool isFullWeekCourseEdit(String? courseId) =>
    courseId?.startsWith(_fullWeekPrefix) ?? false;

/// 解析课程编辑页的初始数据：
/// - 给定 [courseId] 且存在 → 返回该课程（编辑）
/// - `fullweek:<id>` → 整周课的表单草稿：表单状态仍是 [Course]，星期和节次
///   填占位值 1，页面隐藏这两项，保存时写回 [FullWeekCourse]
/// - 否则 → 返回属于当前激活学期的空白课程，周次默认填满整学期
final courseInitialProvider =
    FutureProvider.autoDispose.family<Course, String?>((ref, courseId) async {
  final courseRepo = ref.watch(courseRepositoryProvider);
  final semesterRepo = ref.watch(semesterRepositoryProvider);

  if (isFullWeekCourseEdit(courseId)) {
    final id = courseId!.substring(_fullWeekPrefix.length);
    final c = await ref.watch(fullWeekCourseRepositoryProvider).get(id);
    if (c == null) throw StateError('整周课不存在：$id');
    return Course(
      id: c.id,
      semesterId: c.semesterId,
      name: c.name,
      teacher: c.teacher,
      location: c.location,
      dayOfWeek: 1,
      startSection: 1,
      endSection: 1,
      weeks: c.weeks,
      colorValue: c.colorValue,
      notes: c.notes,
    );
  }

  if (courseId != null && courseId.isNotEmpty) {
    final copy = courseId.startsWith('copy:');
    final id = copy ? courseId.substring(5) : courseId;
    final course = await courseRepo.getCourse(id);
    if (course == null) throw StateError('课程不存在：$id');
    return copy ? course.copyWith(id: '', name: '${course.name}（副本）') : course;
  }

  final semester = await semesterRepo.getActiveSemester();
  final totalWeeks = semester?.totalWeeks ?? 18;
  return Course(
    id: '',
    semesterId: semester?.id ?? '',
    name: '',
    dayOfWeek: 1,
    startSection: 1,
    endSection: 2,
    weeks: List.generate(totalWeeks, (i) => i + 1),
  );
});

/// 当前编辑课程所属学期的普通课快照（供迷你课表淡显同学期课程与实时撞课检测）。
///
/// 采用单次查询而非长连接 Drift 流：编辑页期间不会有其他页面并发改动本学期课表，
/// 同时避免退出编辑页或测试 teardown 释放 `ProviderScope` 时触发 Drift
/// `StreamQueryStore.markAsClosed` 的零延迟计时器。
final courseEditPeersProvider = FutureProvider.autoDispose
    .family<List<Course>, String>((ref, semesterId) async {
  if (semesterId.isEmpty) return const [];
  return ref.watch(courseRepositoryProvider).getCourses(semesterId);
});

/// 课程编辑页未保存脏态派生 Provider：仅在布尔脏态翻转时通知订阅者。
///
/// 供顶栏保存圆钮与路由级退出守卫共用，避免表单已脏后继续输入文字时重复触发重建。
final courseHasUnsavedChangesProvider = Provider.autoDispose.family<
    bool, ({Course initialCourse, List<CoursePlatform> initialPlatforms})>(
  (ref, baseline) => hasUnsavedCourseChanges(
    draft: ref.watch(courseFormProvider),
    initial: baseline.initialCourse,
    platforms: ref.watch(coursePlatformsFormProvider),
    initialPlatforms: baseline.initialPlatforms,
  ),
);

/// 读取当前课程编辑页是否存在未保存改动；初始快照尚未就绪时返回 `false`。
bool watchCourseUnsavedChanges(
  WidgetRef ref, {
  required Course? initialCourse,
  required List<CoursePlatform>? initialPlatforms,
}) {
  if (initialCourse == null || initialPlatforms == null) return false;
  return ref.watch(
    courseHasUnsavedChangesProvider((
      initialCourse: initialCourse,
      initialPlatforms: initialPlatforms,
    )),
  );
}

/// 课程表单状态机。所有字段修改都通过 copyWith 生成新状态，UI 直接 watch。
final courseFormProvider =
    StateNotifierProvider.autoDispose<CourseFormNotifier, Course>(
  (ref) => CourseFormNotifier(
    ref.watch(courseRepositoryProvider),
    fullWeekRepo: ref.watch(fullWeekCourseRepositoryProvider),
  ),
);

class CourseFormNotifier extends StateNotifier<Course> {
  final CourseRepository _repo;

  /// 编辑整周课时必须提供。
  final FullWeekCourseRepository? _fullWeekRepo;

  CourseFormNotifier(this._repo, {FullWeekCourseRepository? fullWeekRepo})
      : _fullWeekRepo = fullWeekRepo,
        super(const Course(
          id: '',
          semesterId: '',
          name: '',
          dayOfWeek: 1,
          startSection: 1,
          endSection: 2,
        ));

  bool _initialized = false;

  /// 编辑已有课程时的原课程名，保存时据此判断是否改名；新建/复制时为 null。
  String? _originalName;

  /// 打开表单时的颜色；保存时颜色变了才同步到同名课程。
  int? _originalColor;

  /// 草稿是否是整周课（保存时写回整周课表）。
  bool _fullWeek = false;

  /// 用解析出的初始课程填充表单（仅一次，避免覆盖用户已输入内容）。
  void init(Course initial, {bool fullWeek = false}) {
    if (_initialized) return;
    _initialized = true;
    _fullWeek = fullWeek;
    state = initial;
    _originalName = initial.id.isEmpty ? null : initial.name;
    _originalColor = initial.colorValue;
  }

  void setName(String v) => state = state.copyWith(name: v);

  void setTeacher(String v) =>
      state = state.copyWith(teacher: v, clearEmptyText: true);

  void setLocation(String v) =>
      state = state.copyWith(location: v, clearEmptyText: true);

  void setNotes(String v) =>
      state = state.copyWith(notes: v, clearEmptyText: true);

  void setDayOfWeek(int d) => state = state.copyWith(dayOfWeek: d);

  /// 原子更新星期与起止节次（供迷你课表网格直点落位使用，避免中间态多次重建）。
  void setSlot({
    required int dayOfWeek,
    required int startSection,
    required int endSection,
  }) {
    final safeStart = startSection < 1 ? 1 : startSection;
    final safeEnd = endSection < safeStart ? safeStart : endSection;
    state = state.copyWith(
      dayOfWeek: dayOfWeek.clamp(1, 7),
      startSection: safeStart,
      endSection: safeEnd,
    );
  }

  void setStartSection(int s) {
    final end = state.endSection < s ? s : state.endSection;
    state = state.copyWith(startSection: s, endSection: end);
  }

  void setEndSection(int e) {
    final start = state.startSection > e ? e : state.startSection;
    state = state.copyWith(startSection: start, endSection: e);
  }

  void toggleWeek(int w, {int maxWeek = 40}) {
    if (w < 1 || w > maxWeek) return;
    final set = {...state.weeks};
    if (!set.add(w)) set.remove(w);
    state = state.copyWith(weeks: set.toList()..sort());
  }

  void setAllWeeks(List<int> all) =>
      state = state.copyWith(weeks: [...all]..sort());

  void clearWeeks() => state = state.copyWith(weeks: const []);

  void setOddWeeks(int maxWeek) => _setAlternateWeeks(1, maxWeek);

  void setEvenWeeks(int maxWeek) => _setAlternateWeeks(2, maxWeek);

  void _setAlternateWeeks(int first, int last) {
    state = state.copyWith(weeks: [for (var w = first; w <= last; w += 2) w]);
  }

  /// 反选周次。
  void invertWeeks(int maxWeek) {
    final current = {...state.weeks};
    final inverted = <int>[];
    for (var i = 1; i <= maxWeek; i++) {
      if (!current.contains(i)) inverted.add(i);
    }
    state = state.copyWith(weeks: inverted);
  }

  void setColor(int v) => state = state.copyWith(colorValue: v);

  /// 保存：新增时生成 id，编辑时沿用。
  /// 无学期时返回 false；无周次时返回 null（课程不会显示）；
  /// DB 错误时抛出异常由 UI 捕获。
  ///
  /// 课程名变了时先把旧名下的平台迁移到新名下；[platforms] 非 null 表示
  /// 用户在编辑页改过平台，整体写到当前课程名下。颜色改了时同步到本学期
  /// 同名的全部课程和整周课。课程、平台与颜色在同一事务内写入。
  Future<bool?> save({List<CoursePlatform>? platforms}) async {
    if (state.semesterId.isEmpty) return false;
    if (state.weeks.isEmpty) return null;
    if (_fullWeek) {
      // 整周课没有课程平台入口，只写课程字段，颜色同步规则与普通课相同。
      await _fullWeekRepo!.save(
        FullWeekCourse(
          id: state.id,
          semesterId: state.semesterId,
          name: state.name,
          teacher: state.teacher,
          location: state.location,
          weeks: state.weeks,
          colorValue: state.colorValue,
          notes: state.notes,
        ),
        syncColor: state.colorValue != _originalColor,
      );
      return true;
    }
    final toSave =
        state.copyWith(id: state.id.isEmpty ? const Uuid().v4() : state.id);
    await _repo.saveWithPlatforms(
      toSave,
      renamedFrom: _originalName,
      platforms: platforms,
      syncColor: toSave.colorValue != _originalColor,
    );
    return true;
  }
}
