import 'dart:async';

import 'package:drift/drift.dart';
import 'package:recess/core/models/semester.dart';
import 'package:recess/core/utils/lists_equal.dart';
import 'package:recess/core/utils/week_calculator.dart';
import 'package:recess/data/app_database.dart' as db;
import 'package:recess/data/mappers.dart';

/// 学期数据访问，含「当前学期」概念与首次启动播种。
class SemesterRepository {
  final db.AppDatabase _db;

  SemesterRepository(this._db);

  Future<List<Semester>> getSemesters() async {
    final rows = await _db.select(_db.semesters).get();
    return rows.map((r) => r.toDomain()).toList();
  }

  Future<List<Semester>> _getSortedSemesters() async {
    final rows = await _db.select(_db.semesters).get();
    final sorted = List<db.Semester>.of(rows)
      ..sort((a, b) {
        if (a.isActive != b.isActive) return a.isActive ? -1 : 1;
        return b.startDate.compareTo(a.startDate);
      });
    return sorted.map((r) => r.toDomain()).toList();
  }

  /// 监听全部学期，当前学期置顶，其余按开学日期倒序。
  Stream<List<Semester>> watchSemesters() =>
      _watchSemestersTable(_getSortedSemesters, equals: listsEqual);

  Future<db.Semester?> _findActiveSemester() => (_db.select(_db.semesters)
        ..where((s) => s.isActive.equals(true))
        ..limit(1))
      .getSingleOrNull();

  /// 监听当前学期。首次订阅时若尚无当前学期会自动播种或回退启用首个学期；
  /// 仅在当前学期字段实际变化时向下游推送。
  Stream<Semester?> watchActiveSemester() =>
      _watchSemestersTable(getActiveSemester);

  /// 订阅 `_db.semesters` 表变更总线并串行重读去重。
  /// 直接基于 Drift 的 `tableUpdates` 而非 `QueryStream`，避免取消订阅时
  /// `StreamQueryStore.markAsClosed` 创建 `Timer.run` 造成测试 `FakeAsync` 残留计时器
  /// 或 `database.close()` 挂起。
  Stream<T> _watchSemestersTable<T>(
    Future<T> Function() read, {
    bool Function(T previous, T next)? equals,
  }) {
    late StreamController<T> controller;
    StreamSubscription<Set<TableUpdate>>? updatesSub;
    var cancelled = false;
    var hasEmitted = false;
    late T lastValue;
    var inFlight = false;
    var needsRefresh = false;

    Future<void> emitLatest() async {
      if (cancelled) return;
      if (inFlight) {
        needsRefresh = true;
        return;
      }
      inFlight = true;
      try {
        while (!cancelled && !controller.isClosed) {
          needsRefresh = false;
          final T next;
          try {
            next = await read();
          } catch (error, stackTrace) {
            // 错误已推向下游时清掉去重基线，防止后续恢复出与错误前相同的值被误抑制。
            hasEmitted = false;
            if (!cancelled && !controller.isClosed) {
              controller.addError(error, stackTrace);
            }
            if (!needsRefresh) return;
            continue;
          }
          if (cancelled || controller.isClosed) return;
          final isSame = hasEmitted &&
              (equals != null ? equals(lastValue, next) : lastValue == next);
          if (!isSame) {
            hasEmitted = true;
            lastValue = next;
            controller.add(next);
          }
          if (!needsRefresh) return;
        }
      } finally {
        inFlight = false;
      }
    }

    controller = StreamController<T>(
      onListen: () {
        // 先订阅表变更再启动首读，确保并发写入不会漏发通知。
        updatesSub = _db
            .tableUpdates(TableUpdateQuery.onTable(_db.semesters))
            .listen(
              (_) => unawaited(emitLatest()),
              onError: (Object error, StackTrace stackTrace) {
                hasEmitted = false;
                if (!cancelled && !controller.isClosed) {
                  controller.addError(error, stackTrace);
                }
              },
              onDone: () {
                cancelled = true;
                if (!controller.isClosed) {
                  unawaited(controller.close());
                }
              },
            );
        unawaited(emitLatest());
      },
      onCancel: () {
        cancelled = true;
        final sub = updatesSub;
        updatesSub = null;
        return sub?.cancel();
      },
    );

    return controller.stream;
  }

  /// 返回当前激活学期；若无任何学期，先播种默认学期再返回。
  /// 若已有学期但都未激活，将第一个设为激活并返回。
  Future<Semester?> getActiveSemester() async {
    // 快路径：绝大多数读取已有激活学期，走单条只读查询，免去事务与重复播种检查。
    final active = await _findActiveSemester();
    if (active != null) return active.toDomain();

    return _db.transaction(() async {
      await _db.seedDefaultSemester();

      final seededActive = await _findActiveSemester();
      if (seededActive != null) return seededActive.toDomain();

      // 有学期但都未激活：将第一个设为激活。
      final fallback =
          await (_db.select(_db.semesters)..limit(1)).getSingleOrNull();
      if (fallback == null) return null;
      await (_db.update(_db.semesters)..where((s) => s.id.equals(fallback.id)))
          .write(const db.SemestersCompanion(isActive: Value(true)));
      return fallback.toDomain();
    });
  }

  /// 设为唯一激活学期（其余置为非激活）。
  /// 若 id 不存在，抛出 StateError 以避免零激活状态。
  Future<void> setActive(String id) async {
    final exists = await (_db.select(_db.semesters)
          ..where((s) => s.id.equals(id)))
        .getSingleOrNull();
    if (exists == null) {
      throw StateError('Semester not found: $id');
    }
    await _db.batch((batch) {
      batch.update(
        _db.semesters,
        const db.SemestersCompanion(isActive: Value(false)),
      );
      batch.update(
        _db.semesters,
        const db.SemestersCompanion(isActive: Value(true)),
        where: (s) => s.id.equals(id),
      );
    });
  }

  /// 插入或更新；[activate] 为 true 时在同一事务内设为唯一激活学期。
  Future<void> upsert(Semester semester, {bool activate = false}) async {
    await _db.transaction(() async {
      await _db
          .into(_db.semesters)
          .insertOnConflictUpdate(
            normalizeSemesterWeeks(semester).toCompanion(),
          );
      if (activate) await setActive(semester.id);
    });
  }

  Future<void> delete(String id) async {
    await _db.transaction(() async {
      await (_db.delete(_db.courses)
            ..where((c) => c.semesterId.equals(id)))
          .go();
      await (_db.delete(_db.coursePlatforms)
            ..where((p) => p.semesterId.equals(id)))
          .go();
      await (_db.delete(_db.fullWeekCourses)
            ..where((c) => c.semesterId.equals(id)))
          .go();
      await (_db.delete(_db.semesters)..where((s) => s.id.equals(id))).go();
      await getActiveSemester();
    });
  }
}
