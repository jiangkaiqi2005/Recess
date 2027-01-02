import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import 'package:recess/core/models/semester.dart';
import 'package:recess/core/utils/week_calculator.dart';
import 'package:recess/data/providers/database_providers.dart';
import 'package:recess/data/repositories/semester_repository.dart';

/// 学期编辑表单状态机。新增时 id 为空，保存时生成。
final semesterFormProvider =
    StateNotifierProvider.autoDispose<SemesterFormNotifier, Semester>(
  (ref) => SemesterFormNotifier(ref.watch(semesterRepositoryProvider)),
);

class SemesterFormNotifier extends StateNotifier<Semester> {
  final SemesterRepository _repo;
  SemesterFormNotifier(this._repo)
      : super(Semester(
          id: '',
          name: '',
          startDate: DateTime.now(),
          totalWeeks: 18,
        ));

  bool _initialized = false;

  void init(Semester initial) {
    if (_initialized) return;
    _initialized = true;
    state = normalizeSemesterWeeks(initial);
  }

  void setName(String v) => state = state.copyWith(name: v);

  void setStartDate(DateTime d) => state = state.copyWith(startDate: d);

  void setTotalWeeks(int w) =>
      state = normalizeSemesterWeeks(state.copyWith(totalWeeks: w));

  void setCurrentWeekOverride(int? w) =>
      state = normalizeSemesterWeeks(state.copyWith(currentWeekOverride: w));

  /// 返回保存后的 id。新增时生成 id；[activate] 为 true 则设为唯一当前学期。
  Future<String> save({bool activate = false}) async {
    var s = normalizeSemesterWeeks(state.copyWith(name: state.name.trim()));
    if (s.id.isEmpty) s = s.copyWith(id: const Uuid().v4());
    await _repo.upsert(s, activate: activate);
    state = s;
    return s.id;
  }

  Future<void> delete() async {
    if (state.id.isEmpty) return;
    await _repo.delete(state.id);
  }
}
