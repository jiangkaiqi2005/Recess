import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:recess/core/constants/app_constants.dart';
import 'package:recess/core/models/course.dart';
import 'package:recess/features/course/domain/course_edit_helpers.dart';
import 'package:recess/features/settings/domain/section_time.dart';

Course _course({
  String id = 'c1',
  String semesterId = 's1',
  String name = '操作系统',
  int day = 2,
  int start = 3,
  int end = 4,
  List<int> weeks = const [1, 2, 3, 4],
}) =>
    Course(
      id: id,
      semesterId: semesterId,
      name: name,
      dayOfWeek: day,
      startSection: start,
      endSection: end,
      weeks: weeks,
    );

double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

void main() {
  group('findConflictingCourses', () {
    test('同星期、节次重叠且周次有交集时检出冲突并排除自身', () {
      final draft = _course(id: 'self', day: 2, start: 3, end: 4, weeks: [1, 2]);
      final selfCopy =
          _course(id: 'self', name: '操作系统', day: 2, start: 3, end: 4, weeks: [1, 2]);
      final overlap =
          _course(id: 'p1', name: '编译原理', day: 2, start: 4, end: 5, weeks: [2, 3]);
      final otherDay =
          _course(id: 'p2', name: '高数', day: 3, start: 3, end: 4, weeks: [1, 2]);
      final adjacentSection =
          _course(id: 'p3', name: '英语', day: 2, start: 5, end: 6, weeks: [1, 2]);
      final otherSemester = _course(
        id: 'p4',
        semesterId: 's2',
        name: '旧学期课',
        day: 2,
        start: 3,
        end: 4,
        weeks: [1, 2],
      );

      final result = findConflictingCourses(
        draft: draft,
        peers: [selfCopy, overlap, otherDay, adjacentSection, otherSemester],
      );
      expect(result.map((c) => c.id), ['p1']);
    });

    test('跨周无交集、整周课与空周次均不冲突', () {
      final draft = _course(id: 'self', day: 1, start: 1, end: 2, weeks: [1, 3, 5]);
      final evenPeer =
          _course(id: 'p1', name: '双周实验', day: 1, start: 1, end: 2, weeks: [2, 4, 6]);
      final oddPeer =
          _course(id: 'p2', name: '单周课', day: 1, start: 1, end: 2, weeks: [1, 3]);

      expect(
        findConflictingCourses(draft: draft, peers: [evenPeer]),
        isEmpty,
      );
      expect(
        findConflictingCourses(draft: draft, peers: [oddPeer], fullWeek: true),
        isEmpty,
      );
      expect(
        findConflictingCourses(
          draft: draft.copyWith(weeks: const []),
          peers: [oddPeer],
        ),
        isEmpty,
      );
    });

    test('多门冲突按开始节次、结束节次、课程名稳定排序', () {
      final draft = _course(id: '', day: 3, start: 2, end: 6, weeks: [1, 2]);
      final cLate = _course(id: 'c3', name: '计算机网络', day: 3, start: 5, end: 6, weeks: [1]);
      final cEarlyB = _course(id: 'c2', name: '线性代数', day: 3, start: 2, end: 3, weeks: [2]);
      final cEarlyA = _course(id: 'c1', name: '大学物理', day: 3, start: 2, end: 3, weeks: [1]);
      final cEarlyLong =
          _course(id: 'c4', name: '高等数学', day: 3, start: 2, end: 4, weeks: [1]);

      final result = findConflictingCourses(
        draft: draft,
        peers: [cLate, cEarlyB, cEarlyLong, cEarlyA],
      );
      expect(result.map((c) => c.id), ['c1', 'c2', 'c4', 'c3']);
    });
  });

  group('formatWeeksSummary', () {
    test('覆盖空、全周、单周、双周与混合区段', () {
      expect(formatWeeksSummary(const [], totalWeeks: 18), '未选周次');
      expect(
        formatWeeksSummary(List.generate(18, (i) => i + 1), totalWeeks: 18),
        '1–18 周（全周）',
      );
      expect(formatWeeksSummary(const [1], totalWeeks: 1), '1 周（全周）');
      expect(
        formatWeeksSummary([1, 3, 5, 7, 9, 11, 13, 15, 17], totalWeeks: 18),
        '1–17 周（单周）',
      );
      expect(
        formatWeeksSummary([2, 4, 6, 8, 10, 12, 14, 16, 18], totalWeeks: 18),
        '2–18 周（双周）',
      );
      expect(formatWeeksSummary([3, 5, 7], totalWeeks: 18), '3–7 周（单周）');
      expect(formatWeeksSummary([2, 4, 6], totalWeeks: 18), '2–6 周（双周）');
      expect(formatWeeksSummary([1, 3], totalWeeks: 4), '1–3 周（单周）');
      expect(formatWeeksSummary([1, 3], totalWeeks: 18), '1、3 周');
      expect(
        formatWeeksSummary([9, 1, 2, 3, 5, 6, 2], totalWeeks: 18),
        '1–3、5–6、9 周',
      );
      expect(formatWeeksSummary([17, 18], totalWeeks: 18), '17–18 周');
      expect(formatWeeksSummary([5], totalWeeks: 18), '5 周');
    });
  });

  group('miniTimetableSectionCount / ticks / stepperMaxSection', () {
    test('综合考虑作息表、同学期课程和当前草稿并钳制上下限', () {
      expect(
        miniTimetableSectionCount(
          lastTimedSection: 6,
          peers: const [],
          draftEndSection: 2,
        ),
        8,
      );
      expect(
        miniTimetableSectionCount(
          lastTimedSection: 12,
          peers: [_course(end: 14)],
          draftEndSection: 4,
        ),
        14,
      );
      expect(
        miniTimetableSectionCount(
          lastTimedSection: 12,
          peers: const [],
          draftEndSection: 20,
        ),
        AppConstants.maxSections,
      );
      expect(miniTimetableAxisTicks(12), [1, 3, 5, 7, 9, 11]);
      expect(miniTimetableAxisTicks(8), [1, 3, 5, 7]);
    });

    test('步进器最大节次下限为 12、上限为 maxSections', () {
      expect(
        stepperMaxSection(
          sectionTimes: const {1: SectionTime('08:00', 45), 6: SectionTime('14:00', 45)},
          draftEndSection: 2,
        ),
        12,
      );
      expect(
        stepperMaxSection(
          sectionTimes: const {14: SectionTime('21:00', 45)},
          draftEndSection: 2,
        ),
        14,
      );
      expect(
        stepperMaxSection(
          sectionTimes: const {12: SectionTime('21:45', 45)},
          draftEndSection: 15,
        ),
        15,
      );
    });
  });

  group('computeMiniGridTapRange', () {
    test('保持当前节次跨度并在底端和越界坐标处正确钳制', () {
      // 12 节高 152 dp，当前 3-4 节（跨度 2）
      expect(
        computeMiniGridTapRange(
          dy: 2,
          gridHeight: 152,
          visibleSections: 12,
          currentStart: 3,
          currentEnd: 4,
        ),
        (startSection: 1, endSection: 2),
      );
      // 点击第 6 节区域
      expect(
        computeMiniGridTapRange(
          dy: 5.5 * (152 / 12),
          gridHeight: 152,
          visibleSections: 12,
          currentStart: 3,
          currentEnd: 4,
        ),
        (startSection: 6, endSection: 7),
      );
      // 点击最末节第 12 节：保持跨度 2 向上钳制为 11-12
      expect(
        computeMiniGridTapRange(
          dy: 151,
          gridHeight: 152,
          visibleSections: 12,
          currentStart: 3,
          currentEnd: 4,
        ),
        (startSection: 11, endSection: 12),
      );
      // 越界负值与超出高度
      expect(
        computeMiniGridTapRange(
          dy: -20,
          gridHeight: 152,
          visibleSections: 12,
          currentStart: 5,
          currentEnd: 7,
        ),
        (startSection: 1, endSection: 3),
      );
      expect(
        computeMiniGridTapRange(
          dy: 300,
          gridHeight: 152,
          visibleSections: 12,
          currentStart: 5,
          currentEnd: 7,
        ),
        (startSection: 10, endSection: 12),
      );
      // 单节课可落到最后一节
      expect(
        computeMiniGridTapRange(
          dy: 150,
          gridHeight: 152,
          visibleSections: 12,
          currentStart: 2,
          currentEnd: 2,
        ),
        (startSection: 12, endSection: 12),
      );
      // 跨度大于等于可见节次时铺满 [1, visibleSections]
      expect(
        computeMiniGridTapRange(
          dy: 60,
          gridHeight: 152,
          visibleSections: 8,
          currentStart: 1,
          currentEnd: 10,
        ),
        (startSection: 1, endSection: 8),
      );
    });
  });

  group('weekRibbonCorners', () {
    test('同行相邻已选周次内侧直角、两端圆角，跨行自动断开', () {
      const selected = {1, 2, 3, 5, 6, 7, 8, 12};
      // 1-2-3 连续段
      expect(
        weekRibbonCorners(week: 1, selectedWeeks: selected),
        const BorderRadius.horizontal(left: Radius.circular(9)),
      );
      expect(
        weekRibbonCorners(week: 2, selectedWeeks: selected),
        BorderRadius.zero,
      );
      expect(
        weekRibbonCorners(week: 3, selectedWeeks: selected),
        const BorderRadius.horizontal(right: Radius.circular(9)),
      );
      // 未选周次
      expect(
        weekRibbonCorners(week: 4, selectedWeeks: selected),
        BorderRadius.zero,
      );
      // 第 6 周（行末）与第 7 周（下一行行首）即使都选中也不跨越折行相连
      expect(
        weekRibbonCorners(week: 5, selectedWeeks: selected),
        const BorderRadius.horizontal(left: Radius.circular(9)),
      );
      expect(
        weekRibbonCorners(week: 6, selectedWeeks: selected),
        const BorderRadius.horizontal(right: Radius.circular(9)),
      );
      expect(
        weekRibbonCorners(week: 7, selectedWeeks: selected),
        const BorderRadius.horizontal(left: Radius.circular(9)),
      );
      expect(
        weekRibbonCorners(week: 8, selectedWeeks: selected),
        const BorderRadius.horizontal(right: Radius.circular(9)),
      );
      // 孤立单周四边全圆角
      expect(
        weekRibbonCorners(week: 12, selectedWeeks: selected),
        BorderRadius.circular(9),
      );
    });
  });

  group('courseColorName / courseTintedInkColor / formatSectionTimeRange', () {
    test('新八色、旧十色映射与自定义颜色的名称解析', () {
      expect(coursePaletteNames.length, AppConstants.coursePalette.length);
      expect(courseColorName(0xFF4399F1), '晴海蓝');
      expect(courseColorName(0xFF4BA89A), '青瓷绿');
      expect(courseColorName(0xFFE3753F), '琥珀橙');
      expect(courseColorName(0xFF7C83E7), '鸢尾紫');
      expect(courseColorName(0xFFE36679), '珊瑚莓');
      expect(courseColorName(0xFF46A4C1), '浅湾青');
      expect(courseColorName(0xFFB28C6D), '暖陶棕');
      expect(courseColorName(0xFF53A88D), '翡翠绿');
      // 旧十色第 8、9 项循环映射到晴海蓝、青瓷绿
      expect(courseColorName(0xFFC08CE8), '晴海蓝');
      expect(courseColorName(0xFFF08C7C), '青瓷绿');
      // 自定义 ARGB
      expect(courseColorName(0x80123456), '自定义');
    });

    test('浅/深色下所有色板与极端自定义色均保持高对比可读性', () {
      const lightBg = Color(0xFFFFFFFF);
      const darkBg = Color(0xFF141B27);
      for (final color in [
        ...AppConstants.coursePalette,
        0xFFC08CE8,
        0x80123456,
        0xFFFFFF00,
        0xFF000000,
      ]) {
        final lightInk = courseTintedInkColor(color, dark: false);
        final darkInk = courseTintedInkColor(color, dark: true);
        expect(_contrast(lightInk, lightBg), greaterThanOrEqualTo(4.5));
        expect(_contrast(darkInk, darkBg), greaterThanOrEqualTo(4.5));
      }
    });

    test('节次时间段格式化与缺失回退', () {
      const times = {
        3: SectionTime('10:00', 45),
        4: SectionTime('10:55', 45),
        13: SectionTime('', 45),
      };
      expect(
        formatSectionTimeRange(
          startSection: 3,
          endSection: 4,
          sectionTimes: times,
        ),
        '10:00–11:40',
      );
      expect(
        formatSectionTimeRange(
          startSection: 13,
          endSection: 14,
          sectionTimes: times,
        ),
        '第 13–14 节',
      );
      expect(
        formatSectionTimeRange(
          startSection: 13,
          endSection: 13,
          sectionTimes: times,
        ),
        '第 13 节',
      );
    });
  });
}
