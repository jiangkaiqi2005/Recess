import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:recess/core/models/course_platform.dart';
import 'package:recess/data/providers/database_providers.dart';

/// 某门课（学期 + 课程名）的课程平台流，详情面板使用。
final coursePlatformsProvider = StreamProvider.autoDispose
    .family<List<CoursePlatform>, ({String semesterId, String courseName})>(
  (ref, key) => ref
      .watch(coursePlatformRepositoryProvider)
      .watchPlatforms(key.semesterId, key.courseName),
);
