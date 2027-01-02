import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import 'package:recess/core/models/course.dart';
import 'package:recess/core/models/course_platform.dart';
import 'package:recess/core/models/full_week_course.dart';
import 'package:recess/data/providers/database_providers.dart';
import 'package:recess/data/repositories/course_repository.dart';
import 'package:recess/data/repositories/full_week_course_repository.dart';
import 'package:recess/features/course/domain/course_edit_helpers.dart';
import 'package:recess/features/course/domain/unsaved_course_changes.dart';

const _fullWeekPrefix = 'fullweek:';
const _copyPrefix = 'copy:';

/// 课程编辑入口模式。
enum CourseEditMode { create, edit, copy, editFullWeek }

/// 强类型的课程编辑目标，同时作为 `/course/edit` 路由 `extra` 字符串协议的唯一编解码器。
class CourseEditTarget {
  final CourseEditMode mode;
  final String? courseId;

  const CourseEditTarget.create()
    : mode = CourseEditMode.create,
      courseId = null;

  const CourseEditTarget.edit(String id)
    : mode = CourseEditMode.edit,
      courseId = id;

  const CourseEditTarget.copy(String id)
    : mode = CourseEditMode.copy,
      courseId = id;

  const CourseEditTarget.editFullWeek(String id)
    : mode = CourseEditMode.editFullWeek,
      courseId = id;

  /// 解析路由 `extra`（`null` / 裸 `id` / `copy:<id>` / `fullweek:<id>` / [CourseEditTarget]）。
  factory CourseEditTarget.fromRouteExtra(Object? extra) {
    if (extra is CourseEditTarget) return extra;
    if (extra is String && extra.isNotEmpty) {
      if (extra.startsWith(_fullWeekPrefix)) {
        return CourseEditTarget.editFullWeek(
          extra.substring(_fullWeekPrefix.length),
        );
      }
      if (extra.startsWith(_copyPrefix)) {
        return CourseEditTarget.copy(extra.substring(_copyPrefix.length));
      }
      return CourseEditTarget.edit(extra);
    }
    return const CourseEditTarget.create();
  }

  bool get isEdit =>
      mode == CourseEditMode.edit || mode == CourseEditMode.editFullWeek;
  bool get isFullWeek => mode == CourseEditMode.editFullWeek;
  bool get isCopy => mode == CourseEditMode.copy;

  /// 编码回 `/course/edit` 约定的 `String?` 路由参数。
  String? toRouteExtra() => switch (mode) {
    CourseEditMode.create => null,
    CourseEditMode.edit => courseId,
    CourseEditMode.copy => '$_copyPrefix$courseId',
    CourseEditMode.editFullWeek => '$_fullWeekPrefix$courseId',
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CourseEditTarget &&
          mode == other.mode &&
          courseId == other.courseId;

  @override
  int get hashCode => Object.hash(mode, courseId);
}

/// 课程保存校验失败原因。
enum CourseSaveValidationError { missingName, noActiveSemester, missingWeeks }

/// [CourseEditSessionNotifier.save] 的结构化结果。
sealed class CourseSaveResult {
  const CourseSaveResult();
}

/// 保存成功；[slotChanged] 指示编辑已有课程时是否变更了课表网格/全天行落位或周次。
final class CourseSaved extends CourseSaveResult {
  final bool slotChanged;
  const CourseSaved({required this.slotChanged});

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CourseSaved && slotChanged == other.slotChanged;

  @override
  int get hashCode => slotChanged.hashCode;
}

/// 表单校验未通过，不写数据库。
final class CourseSaveInvalid extends CourseSaveResult {
  final CourseSaveValidationError reason;
  const CourseSaveInvalid(this.reason);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CourseSaveInvalid && reason == other.reason;

  @override
  int get hashCode => reason.hashCode;
}

/// 课程编辑会话的不可变聚合状态（课程草稿、初始快照、课程平台、同学期参照课与总周数）。
class CourseEditState {
  final CourseEditTarget target;
  final Course initialCourse;
  final Course draft;
  final List<CoursePlatform> initialPlatforms;
  final List<CoursePlatform> platforms;
  final List<Course> peers;
  final int totalWeeks;

  const CourseEditState({
    required this.target,
    required this.initialCourse,
    required this.draft,
    required this.initialPlatforms,
    required this.platforms,
    required this.peers,
    required this.totalWeeks,
  });

  bool get isEdit => target.isEdit;
  bool get isFullWeek => target.isFullWeek;
  bool get isCopy => target.isCopy;

  bool get hasUnsavedChanges => hasUnsavedCourseChanges(
    draft: draft,
    initial: initialCourse,
    platforms: platforms,
    initialPlatforms: initialPlatforms,
  );

  List<Course> get conflicts =>
      findConflictingCourses(draft: draft, peers: peers, fullWeek: isFullWeek);

  CourseEditState copyWith({Course? draft, List<CoursePlatform>? platforms}) =>
      CourseEditState(
        target: target,
        initialCourse: initialCourse,
        draft: draft ?? this.draft,
        initialPlatforms: initialPlatforms,
        platforms: platforms ?? this.platforms,
        peers: peers,
        totalWeeks: totalWeeks,
      );
}

/// 课程/整周课编辑会话单一状态源：原子水合课程、初始平台与同学期参照课，
/// 统一承接字段编辑、课程名↔平台联动、脏态/冲突派生、校验保存与删除。
final courseEditSessionProvider = AsyncNotifierProvider.autoDispose
    .family<CourseEditSessionNotifier, CourseEditState, CourseEditTarget>(
      CourseEditSessionNotifier.new,
    );

class CourseEditSessionNotifier
    extends AutoDisposeFamilyAsyncNotifier<CourseEditState, CourseEditTarget> {
  bool _disposed = false;
  String _semesterId = '';
  String? _originalName;
  String? _currentPlatformName;
  final CoursePlatformGroups _platformDrafts = {};

  @override
  Future<CourseEditState> build(CourseEditTarget arg) async {
    _disposed = false;
    _platformDrafts.clear();
    ref.onDispose(() => _disposed = true);

    final courseRepo = ref.watch(courseRepositoryProvider);
    final fullWeekRepo = ref.watch(fullWeekCourseRepositoryProvider);
    final semesterRepo = ref.watch(semesterRepositoryProvider);

    final activeSemester = await semesterRepo.getActiveSemester();
    final totalWeeks = activeSemester?.totalWeeks ?? 18;
    final initialCourse = await _loadInitialCourse(
      arg,
      courseRepo: courseRepo,
      fullWeekRepo: fullWeekRepo,
      activeSemesterId: activeSemester?.id ?? '',
      totalWeeks: totalWeeks,
    );

    _semesterId = initialCourse.semesterId;
    _originalName = initialCourse.id.isEmpty ? null : initialCourse.name.trim();
    _currentPlatformName = initialCourse.name.trim();

    // 整周课没有课程平台入口；普通课在发射数据前同步水合初始平台，消除基线竞态。
    final initialPlatforms =
        arg.isFullWeek
            ? const <CoursePlatform>[]
            : List<CoursePlatform>.unmodifiable(
              await _resolvePlatforms(_currentPlatformName!),
            );

    // 整周课与普通课分表存储，整周课模式不按 id 过滤普通课以避免跨表 ID 碰撞。
    final allPeers =
        initialCourse.semesterId.isEmpty
            ? const <Course>[]
            : await courseRepo.getCourses(initialCourse.semesterId);
    final peers = List<Course>.unmodifiable(
      (arg.isFullWeek || initialCourse.id.isEmpty)
          ? allPeers
          : [
            for (final p in allPeers)
              if (p.id != initialCourse.id) p,
          ],
    );

    return CourseEditState(
      target: arg,
      initialCourse: initialCourse,
      draft: initialCourse,
      initialPlatforms: initialPlatforms,
      platforms: initialPlatforms,
      peers: peers,
      totalWeeks: totalWeeks,
    );
  }

  Future<Course> _loadInitialCourse(
    CourseEditTarget target, {
    required CourseRepository courseRepo,
    required FullWeekCourseRepository fullWeekRepo,
    required String activeSemesterId,
    required int totalWeeks,
  }) async {
    switch (target.mode) {
      case CourseEditMode.editFullWeek:
        final id = target.courseId!;
        final fullWeek = await fullWeekRepo.get(id);
        if (fullWeek == null) throw StateError('整周课不存在：$id');
        // 整周课复用 Course 草稿表示，星期和节次填占位值 1，保存时写回 FullWeekCourse。
        return Course(
          id: fullWeek.id,
          semesterId: fullWeek.semesterId,
          name: fullWeek.name,
          teacher: fullWeek.teacher,
          location: fullWeek.location,
          dayOfWeek: 1,
          startSection: 1,
          endSection: 1,
          weeks: fullWeek.weeks,
          colorValue: fullWeek.colorValue,
          notes: fullWeek.notes,
        );
      case CourseEditMode.edit:
      case CourseEditMode.copy:
        final id = target.courseId!;
        final course = await courseRepo.getCourse(id);
        if (course == null) throw StateError('课程不存在：$id');
        return target.isCopy
            ? course.copyWith(id: '', name: '${course.name}（副本）')
            : course;
      case CourseEditMode.create:
        return Course(
          id: '',
          semesterId: activeSemesterId,
          name: '',
          dayOfWeek: 1,
          startSection: 1,
          endSection: 2,
          weeks: List.generate(totalWeeks, (i) => i + 1),
        );
    }
  }

  void _updateDraft(Course Function(Course draft) transform) {
    final current = state.valueOrNull;
    if (current == null) return;
    state = AsyncData(current.copyWith(draft: transform(current.draft)));
  }

  /// 更新课程名，并同步切换「当前课程名」对应的课程平台草稿。
  Future<void> setName(String v) async {
    final current = state.valueOrNull;
    if (current == null) return;
    final updatedDraft = current.draft.copyWith(name: v);
    if (current.isFullWeek) {
      state = AsyncData(current.copyWith(draft: updatedDraft));
      return;
    }
    final trimmed = v.trim();
    if (trimmed == _currentPlatformName) {
      state = AsyncData(current.copyWith(draft: updatedDraft));
      return;
    }
    _currentPlatformName = trimmed;
    final cachedDraft = _platformDrafts[trimmed];
    if (cachedDraft != null) {
      state = AsyncData(
        current.copyWith(draft: updatedDraft, platforms: cachedDraft),
      );
      return;
    }
    state = AsyncData(current.copyWith(draft: updatedDraft));
    final resolved = await _resolvePlatforms(trimmed);
    // 只采用最新名字的结果；解析期间用户已对该名字做了改动则不覆盖。
    if (_disposed || _currentPlatformName != trimmed) return;
    final latest = state.valueOrNull;
    if (latest == null) return;
    state = AsyncData(
      latest.copyWith(
        platforms: List<CoursePlatform>.unmodifiable(
          _platformDrafts[trimmed] ?? resolved,
        ),
      ),
    );
  }

  void setTeacher(String v) =>
      _updateDraft((d) => d.copyWith(teacher: v, clearEmptyText: true));

  void setLocation(String v) =>
      _updateDraft((d) => d.copyWith(location: v, clearEmptyText: true));

  void setNotes(String v) =>
      _updateDraft((d) => d.copyWith(notes: v, clearEmptyText: true));

  void setDayOfWeek(int d) => _updateDraft((c) => c.copyWith(dayOfWeek: d));

  /// 原子更新星期与起止节次（供迷你课表网格直点落位使用，避免中间态多次重建）。
  void setSlot({
    required int dayOfWeek,
    required int startSection,
    required int endSection,
  }) {
    final safeStart = startSection < 1 ? 1 : startSection;
    final safeEnd = endSection < safeStart ? safeStart : endSection;
    _updateDraft(
      (c) => c.copyWith(
        dayOfWeek: dayOfWeek.clamp(1, 7),
        startSection: safeStart,
        endSection: safeEnd,
      ),
    );
  }

  void setStartSection(int s) => _updateDraft((c) {
    final end = c.endSection < s ? s : c.endSection;
    return c.copyWith(startSection: s, endSection: end);
  });

  void setEndSection(int e) => _updateDraft((c) {
    final start = c.startSection > e ? e : c.startSection;
    return c.copyWith(startSection: start, endSection: e);
  });

  void toggleWeek(int w, {int maxWeek = 40}) {
    if (w < 1 || w > maxWeek) return;
    _updateDraft((c) {
      final set = {...c.weeks};
      if (!set.add(w)) set.remove(w);
      return c.copyWith(weeks: set.toList()..sort());
    });
  }

  void setAllWeeks(List<int> all) =>
      _updateDraft((c) => c.copyWith(weeks: [...all]..sort()));

  void clearWeeks() => _updateDraft((c) => c.copyWith(weeks: const []));

  void setOddWeeks(int maxWeek) => _setAlternateWeeks(1, maxWeek);

  void setEvenWeeks(int maxWeek) => _setAlternateWeeks(2, maxWeek);

  void _setAlternateWeeks(int first, int last) => _updateDraft(
    (c) => c.copyWith(weeks: [for (var w = first; w <= last; w += 2) w]),
  );

  void invertWeeks(int maxWeek) => _updateDraft((c) {
    final current = {...c.weeks};
    final inverted = [
      for (var i = 1; i <= maxWeek; i++)
        if (!current.contains(i)) i,
    ];
    return c.copyWith(weeks: inverted);
  });

  void setColor(int v) => _updateDraft((c) => c.copyWith(colorValue: v));

  void addPlatform(CoursePlatform platform) =>
      _setPlatforms((list) => [...list, platform]);

  void replacePlatformAt(int index, CoursePlatform platform) =>
      _setPlatforms((list) => [...list]..[index] = platform);

  void removePlatformAt(int index) =>
      _setPlatforms((list) => [...list]..removeAt(index));

  void _setPlatforms(
    List<CoursePlatform> Function(List<CoursePlatform> current) transform,
  ) {
    final current = state.valueOrNull;
    if (current == null || current.isFullWeek) return;
    final next = List<CoursePlatform>.unmodifiable(
      transform(current.platforms),
    );
    final name = _currentPlatformName;
    if (name != null) _platformDrafts[name] = next;
    state = AsyncData(current.copyWith(platforms: next));
  }

  /// 校验并事务保存课程（普通课含课程平台迁移/写入、同名变色同步），返回结构化结果。
  Future<CourseSaveResult> save() async {
    final current = state.valueOrNull;
    if (current == null) {
      return const CourseSaveInvalid(CourseSaveValidationError.missingName);
    }
    final draft = current.draft;
    if (draft.name.trim().isEmpty) {
      return const CourseSaveInvalid(CourseSaveValidationError.missingName);
    }
    if (draft.semesterId.isEmpty) {
      return const CourseSaveInvalid(
        CourseSaveValidationError.noActiveSemester,
      );
    }
    if (draft.weeks.isEmpty) {
      return const CourseSaveInvalid(CourseSaveValidationError.missingWeeks);
    }

    final syncColor = draft.colorValue != current.initialCourse.colorValue;
    if (current.isFullWeek) {
      await ref
          .read(fullWeekCourseRepositoryProvider)
          .save(
            FullWeekCourse(
              id: draft.id,
              semesterId: draft.semesterId,
              name: draft.name,
              teacher: draft.teacher,
              location: draft.location,
              weeks: draft.weeks,
              colorValue: draft.colorValue,
              notes: draft.notes,
            ),
            syncColor: syncColor,
          );
    } else {
      final toSave = draft.copyWith(
        id: draft.id.isEmpty ? const Uuid().v4() : draft.id,
      );
      await ref
          .read(courseRepositoryProvider)
          .saveWithPlatforms(
            toSave,
            renamedFrom:
                current.initialCourse.id.isEmpty
                    ? null
                    : current.initialCourse.name,
            platforms: _platformDrafts[_currentPlatformName],
            syncColor: syncColor,
          );
    }

    final slotChanged =
        current.isEdit &&
        didCourseSlotChange(
          initial: current.initialCourse,
          saved: draft,
          fullWeek: current.isFullWeek,
        );
    return CourseSaved(slotChanged: slotChanged);
  }

  /// 删除当前正在编辑的课程或整周课；新建/复制态直接返回 `false`。
  Future<bool> delete() async {
    final current = state.valueOrNull;
    if (current == null || !current.isEdit || current.initialCourse.id.isEmpty) {
      return false;
    }
    final id = current.initialCourse.id;
    if (current.isFullWeek) {
      await ref.read(fullWeekCourseRepositoryProvider).delete(id);
    } else {
      await ref.read(courseRepositoryProvider).delete(id);
    }
    return true;
  }

  Future<List<CoursePlatform>> _resolvePlatforms(String name) async {
    final draft = _platformDrafts[name];
    if (draft != null) return draft;
    if (_semesterId.isEmpty || name.isEmpty) return const [];
    final platformRepo = ref.read(coursePlatformRepositoryProvider);
    final own = await platformRepo.getPlatforms(_semesterId, name);
    if (own.isNotEmpty) return own;
    final original = _originalName;
    if (original == null || original.isEmpty || original == name) {
      return const [];
    }
    // 改名到空名下：保存时原名下的平台会迁移过来。原名有草稿时草稿随名字
    // 一起带过来，并记为新名的草稿，保证保存时写入的正是用户看到的列表。
    final originalDraft = _platformDrafts[original];
    if (originalDraft != null) {
      _platformDrafts[name] = originalDraft;
      return originalDraft;
    }
    return platformRepo.getPlatforms(_semesterId, original);
  }
}
