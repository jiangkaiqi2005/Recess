# 课程配色外观选择（经典原色 / 蓝染和色）Spec

日期：2026-12-30
状态：已与用户确认，作为 `implement-and-codereview` 单一工作单元输入。

## 1. 背景与用户原话约束（最高优先级）

用户确认原型交互时给出的约束：

- 「是选」而不是「换」：在 **设置 → 外观与交互** 中新增可选的「课程配色」，不要把代码默认色板直接换掉。
- 「可以，你就只改这个交互，你别改其他的」：实现范围严格限定为这套配色选择交互及其显示解析，不改无关界面、样式、路由、导入逻辑或文档。
- 「算了我只要“蓝染和色”，其他都不要」：除了现有「经典原色」外，只新增「蓝染和色」这一个可选方案，不要其他候选方案，也不要浓度档位或方案切换器外部开关。
- 「你不要搞特殊啊，我不要细描边」，以及此前明确否决左竖线、课程中间横杠：**课程卡片外观结构零改动**，保持原有实色圆角色块 + 原有文字颜色与状态样式，不加边框、不加左色条、不加装饰线，页面背景色不改。
- 「我不要那两行字」（用可视化编辑器点选原型预览色条正下方那一行的左右两段文字：`<span>经典原色 · 线上当前色板</span>` / `蓝染和色 · 浅实色白字` 与 `<span>字号/圆角不变</span>`）：设置卡片里只保留色块预览条本身，**预览色条下方不要任何说明文字行**，也不得出现上述字样。

## 2. 交互与持久化要求

1. 设置入口：`lib/features/settings/presentation/settings_screen.dart` 的「外观与交互」分组内，紧接现有 `_AppearanceCard`（显示模式）之后、`SwitchListTile`（触感反馈）之前，新增一张「课程配色」卡片 `_CoursePaletteCard`。
2. 卡片样式复刻 `_AppearanceCard` 的结构与尺寸：
   - `Card(margin: EdgeInsets.symmetric(horizontal: 12, vertical: 6))` + `Padding(fromLTRB(16, 14, 16, 16))`。
   - 顶部 `Row`：36×36 圆角 11 的 `primaryContainer` 图标盒（图标用 `Icons.palette_outlined`，20px，`onPrimaryContainer`），间距 12，右侧标题 `课程配色`（`titleMedium`）与副标题（`bodySmall`，蓝染和色时为 `蓝染和色 · 传统染织低饱和色，白字更清晰`，经典原色时为 `经典原色 · 保留当前默认配色`）。
   - 间距 14 后放全宽 `SegmentedButton<CoursePaletteStyle>`，只有两个分段：
     - `CoursePaletteStyle.classic` → 文案 `经典原色`
     - `CoursePaletteStyle.nippon` → 文案 `蓝染和色`
     - `showSelectedIcon: false`，`selected: {当前方案}`，点选回调 `onChanged`。
   - 分段按钮下方间距 12 放色块预览容器：内边距 10、圆角 10、背景为课表原页面背景色（浅色 `AppColors.backgroundLight`、深色 `AppColors.backgroundDark`），内部一行 8 个等宽色块（高 26、圆角 6、色块间距 4 左右、无 border、无 boxShadow），每个色块内居中白字 `Aa`（11px，w600）。**色块下方不放任何文字行**。
3. 选择行为与持久化：
   - 新建 `lib/features/settings/application/course_palette_provider.dart`（仿照同目录 `theme_mode_provider.dart` 的 `StateNotifierProvider` 写法）。
   - 定义 `enum CoursePaletteStyle { classic, nippon }`（建议放 `lib/core/constants/app_constants.dart`）。
   - `SharedPreferences` key 为 `'course_palette'`（字符串 `'classic'` / `'nippon'`）；初始默认 `CoursePaletteStyle.classic`（升级或老用户不主动点选时，显示与现在完全一致）；`_load()` 读取已持久化值，仅当值为 `'nippon'` 时切为 nippon（未知值保持 classic）；`setStyle` 先更新内存 state 再写入 `SharedPreferences`。
   - 设置页点选时调用 `AppHaptics.tick()` 与 `ref.read(coursePaletteStyleProvider.notifier).setStyle(next)`，不写 SnackBar，不弹对话框，不跳路由。

## 3. 色板冻结值与解析规则（必须精确一致，不自行调色）

经典原色（classic）逻辑保持现状一字不动：
- `AppConstants.coursePalette`、`_courseDarkPalette`、`defaultCourseColor`（`0xFF4399F1`）、`_legacyCoursePalette`、`courseAutoColor` 全部不改默认值与行为。
- `coursePaletteIndex(value)` 与 `courseDisplayColor(value, {dark})` 在不传方案参数（默认 classic）时行为与当前 HEAD 100% 一致（旧十色 `i % 8` 映射保留给 classic 使用）。现有依赖默认参数的经典测试应当**无需改动**即可通过。

蓝染和色（nippon）浅色八色（顺序即槽位 0..7）：
- 0 琉璃蓝 `0xFF40709D`
- 1 柿渋陶 `0xFF9B5C4F`
- 2 青碧染 `0xFF38776F`
- 3 二蓝紫 `0xFF70659C`
- 4 黄橡金 `0xFF836935`
- 5 蘇芳红 `0xFF995875`
- 6 松叶绿 `0xFF59744D`
- 7 胡桃茶 `0xFF7E685A`

蓝染和色深色八色（对应槽位 0..7，仅显示用）：
- 0 `0xFF446E96`
- 1 `0xFF955C50`
- 2 `0xFF3E746D`
- 3 `0xFF6D6595`
- 4 `0xFF7F683A`
- 5 `0xFF945972`
- 6 `0xFF59724E`
- 7 `0xFF7B675B`

蓝染和色下已知持久化颜色的显式语义映射（18 项 → 槽位 0..7）：
- 最初十色：`0xFF5B8DEF→0`、`0xFF3FBFA8→2`、`0xFFF2A25C→1`、`0xFF9B8AFB→3`、`0xFFEF6E8D→5`、`0xFF4FA3E3→0`、`0xFFE8BE50→4`、`0xFF63C98D→6`、`0xFFC08CE8→3`、`0xFFF08C7C→1`
- 现行经典八色：`0xFF4399F1→0`、`0xFF4BA89A→2`、`0xFFE3753F→1`、`0xFF7C83E7→3`、`0xFFE36679→5`、`0xFF46A4C1→0`、`0xFFB28C6D→7`、`0xFF53A88D→6`

解析规则（纯函数、在 `AppConstants` 中通过可选命名参数 `CoursePaletteStyle style = CoursePaletteStyle.classic` 扩展，保持现有默认调用方签名兼容）：
- `coursePaletteIndex(value, {style = classic})`：
  - `nippon`：若 `value` 在蓝染浅色八色内返回其索引（identity），否则查 18 项显式映射表，查不到返回 `null`。
  - `classic`：保持原逻辑。
- `courseDisplayColor(value, {dark = false, style = classic})`：
  - `coursePaletteIndex(value, style: style)` 为 `null`（自定义颜色）时原样返回 `value`。
  - 否则返回对应方案与明度下的冻结色值。
- 提供 `courseSwatchPalette(CoursePaletteStyle style)` 返回该方案编辑页使用的浅色色板（nippon → 蓝染浅色八色，classic → 原 `coursePalette`）。
- **数据库、备份、导入自动配色存储值一律不改写**（导入 `courseAutoColor` 分配的经典浅色标识存入数据库后，在 nippon 模式下通过 18 项映射表自然显示为蓝染和色）。

## 4. 显示解析覆盖范围（与现有色板消费面对齐，卡片视觉零特殊处理）

课程卡片仍使用 `Colors.white` 课名与原有教室文字颜色、原有圆角/间距/字号/内边距；不修改 `CourseCard` / `CourseCardWideContent` / `CourseCardNarrowContent` / `_WideCardStatusBadge` / `ongoingOverlay` 的任何装饰（卡片本来就有的进行中白描边、已完成去色等现有状态样式原样保留，不新增任何边框或线条）。页面背景保持 `AppColors` 原值。

让当前所选 `coursePaletteStyleProvider` 在以下现有色板消费处生效（经典模式下行为必须完全不变）：
1. `week_view.dart`：
   - 课程卡与卡片相关锚点颜色（`courseCardColor` 增加可选参数 `paletteStyle` 默认 classic；内部调色板判断改为 `AppConstants.coursePaletteIndex(value, style: paletteStyle)` 与 `courseDisplayColor(..., style: paletteStyle)`，自定义颜色缓存逻辑不变）。
   - `CourseCardStyle` 可携带 `paletteStyle` 字段（`CourseCardStyle.of` 增加可选命名参数默认 classic），在 `WeekView`（本身是 `ConsumerStatefulWidget`）`build` 里 `ref.watch(coursePaletteStyleProvider)` 传入，确保切换配色后 `WeekView` 重建并传导到窄卡、宽卡、变形锚点与长按菜单。`CourseCardStyle` 的字体样式本身不变。
   - 整周课色条（`_AllDayCourseBar`）与 `_openCourseQuickMenu`、变形锚点等已读 `courseCardColor` 处同步传入对应 `paletteStyle`（内部组件需要 `ref` 时可改为 `ConsumerStatefulWidget`，不改布局）。
2. `course_detail_sheet.dart`：详情页色带与跳转编辑页变形预览的 `courseDisplayColor`（`_CourseDetailOverlay` 可改为 `ConsumerStatefulWidget` 读取 provider；纯文字预览若未用颜色字段不必强改）。
3. `course_search_delegate.dart`：搜索结果左侧色标 `_ResultTile` 改为 `ConsumerWidget` 并传入当前 `paletteStyle`。
4. `course_edit_screen.dart` 的 `_ColorSelector`：色样列表使用 `AppConstants.courseSwatchPalette(paletteStyle)`，显示色与选中判断 `courseDisplayColor` 均传入 `paletteStyle`；`onTap` 仍调用 `setColor(c)` 存浅色标识，不改保存/同步逻辑。
5. 桌面小组件 `widget_service.dart` 与 `main.dart`：
   - `widget_service.dart` 中 `_PreparedCourse` 的 `color` / `colorDark` 使用当前 `paletteStyle` 调用 `courseDisplayColor`，并把 `paletteStyle` 纳入 `_lastSync` 去重快照（内部 record 类型同步更新）。
   - `main.dart` `_AppEffects` 中新增 `ref.listen(coursePaletteStyleProvider, ...)` 触发小组件 `_service?.scheduleUpdate()`（只刷小组件，不触发课前提醒重排）。

## 5. 硬约束（仓库约定与代码卫生）

- 分支基点 `unitBase`：`develop` 的 HEAD `5509b7a45232ae356a125db9e19a15511693f2b2`。
- 本单元采用**工作区模式**：严禁 `git commit`、严禁 `git push`、严禁 `git checkout --` 覆盖或删除任何现有工作区/未跟踪文件。评审以 `unitBase` 上的工作区 tracked 差异 + 本单元新增文件现状为准。
- 严禁修改 `docs/specs/2026-12-30-course-palette-selection.md` 本身（它是只读评审依据）。
- 不碰 `design/prototype-full-week-courses.html`（用户原有未跟踪文件）与 `design/course-color-palettes.html`（原型产物，不属于本代码单元改动）。
- **最小 diff、禁止全文件重排老文件**：**不要对既有 `.dart` 文件执行 `dart format`**（本机 Dart 3.14 formatter 会把老文件整文件重排，产生上千行无关格式噪音）。修改老文件时用 Edit 精确替换必要行并保持原有缩进/换行风格；只对本单元**新建**的 `.dart` 文件运行 `dart format`。
- Material 组件一律 `package:material_ui/material_ui.dart`（禁止 `package:flutter/material.dart`）；Riverpod 状态用现有模式；不新增 go_router 路由，不新增 dependencies，不改 drift 表结构（无需 `build_runner`）。
- 代码注释与 UI 文案用中文（与仓库现状一致），doc 注释简洁准确，不声称未实测的数据。

## 6. 验收标准与验证入口

新增测试文件 `test/course_palette_selection_test.dart`（只对本新文件运行 `dart format`），至少覆盖：
1. Provider 默认 `classic`；调用 `setStyle(nippon)` 后 state 变为 `nippon` 且 `SharedPreferences` 中 `'course_palette'` 为 `'nippon'`；新实例能从持久化值恢复为 `nippon`。
2. 18 项旧色在 nippon 下浅/深映射到规格指定的精确 hex；8 个 nippon 浅色标识在 nippon 下 identity；自定义 ARGB（如 `0xFF123456`、`0x80123456`）返回原值且 `coursePaletteIndex` 为 `null`；默认（classic）解析结果与现有色板一致。
3. 蓝染和色 16 个显示色（浅 8 + 深 8）的纯白课名对比度与 **sRGB alpha 0.9 真实白字**对比度均 ≥ 4.5（用 `Color.computeLuminance()` / `Color.alphaBlend()` 实测）。
4. `CourseCard` 在 `paletteStyle: nippon` 下底色等于映射后的蓝染实色、文字纯白、圆角 6、无 `course-card-color-rail`，不加新装饰。
5. `SettingsScreen` 组件测试（参考 `test/backup_flow_test.dart` 的内存数据库、`PackageInfo.setMockInitialValues` 和 `appDatabaseProvider` 覆盖搭法）：
   - 初始经典原色选中；点击 `蓝染和色` 后 provider 为 `nippon`、SharedPreferences 已写入 `'nippon'`，再点 `经典原色` 恢复 classic 并写入 `'classic'`。
   - 页面上找不到 `线上当前色板`、`浅实色白字`、`字号/圆角不变` 文本；切换过程 `tester.takeException()` 为 null。
6. 真实 `WeekView`（`selectedWeek: 1` 并注入课程 stream overrides）在设置选色 / provider 切换后，卡片 `DecoratedBox` 背景随 nippon/classic 切换更新（确保不是只改了设置页状态而课表不变色）。

实施代理必须实际执行并记录真实输出（可附摘要）：
1. 新测试单文件先跑通：`flutter test test/course_palette_selection_test.dart`
2. 严格静态检查：`flutter analyze --fatal-infos --fatal-warnings`
3. 完整测试套件：`flutter test`（必须全部通过；若遇到与本改动无关的既有失败，必须给出基线证据而不是隐瞒）。
4. 检查 `git diff --stat` 与 `git status --short`，确认无老文件整文件格式化噪音、无越界文件改动。
