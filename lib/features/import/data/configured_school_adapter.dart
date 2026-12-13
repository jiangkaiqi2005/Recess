import 'school_extraction_runtime.dart';
import 'generic_adapter.dart';
import 'school_adapter.dart';

/// 国内高校常见教务产品类型。
enum AcademicSystemType {
  zhengfang,
  qiangzhi,
  urp,
  kingosoft,
  wisedu,
  southSoft,
  generic,
}

/// 由学校入口和教务产品类型驱动的适配器。
///
/// 此类用于同一商业教务产品的多校复用。新版正方系统优先读取其登录态
/// JSON 课表接口，其余系统使用能够处理表格、rowspan/colspan 和常见
/// data 属性的通用 DOM 抽取器。
class ConfiguredSchoolAdapter extends SchoolAdapter {
  @override
  final String schoolName;

  @override
  final String loginUrl;

  final AcademicSystemType system;

  /// 校名无声调拼音；未显式给出时回退到小写校名。
  final String? _pinyin;

  const ConfiguredSchoolAdapter({
    required this.schoolName,
    required this.loginUrl,
    required this.system,
    String? pinyin,
  }) : _pinyin = pinyin;

  @override
  String get pinyin => _pinyin ?? super.pinyin;

  // 配置型适配器不做课表页自动检测，提取由用户在页面上手动触发。
  @override
  bool isSchedulePage(String currentUrl) => false;

  @override
  AdapterSupportLevel get supportLevel => system == AcademicSystemType.generic
      ? AdapterSupportLevel.generic
      : AdapterSupportLevel.systemCompatible;

  @override
  String get systemName => switch (system) {
        AcademicSystemType.zhengfang => '正方教务',
        AcademicSystemType.qiangzhi => '强智教务',
        AcademicSystemType.urp => 'URP 教务',
        AcademicSystemType.kingosoft => '青果/金智教务',
        AcademicSystemType.wisedu => '金智智慧校园',
        AcademicSystemType.southSoft => '南软教务',
        AcademicSystemType.generic => '通用抓取',
      };

  @override
  String get extractJs => system == AcademicSystemType.zhengfang
      ? _zhengfangExtractor
      : GenericAdapter.commonExtractJs;

  /// 新版正方 `jwglxt` 的学生个人课表接口抽取器。
  ///
  /// 接口调用与页面同源并沿用 WebView 登录态；接口不可用时自动回退到
  /// 通用 DOM 抽取器。
  static final _zhengfangExtractor =
      r'''
(function() {
''' + schoolApiRuntimeJs + r'''
  var results = [];
  var seen = {};

  function add(item) {
    var name = String(item.kcmc || item.courseName || '').trim();
    var day = schoolInteger(item.xqj || item.dayOfWeek || item.weekDay);
    var sections = schoolParseSections(item.jcs || item.jc || item.sections || '');
    var weeks = schoolParseWeeks(item.zcd || item.weeks || item.weekDescription || '');

    var key = name + '|' + day + '|' + sections.join(',') + '|' + weeks.join(',');
    schoolPushCourse(results, seen, key, name,
        item.xm || item.jsxm || item.teacherName || null,
        item.cdmc || item.jxcd || item.classroomName || null,
        day, sections, weeks);
  }

  try {
    var yearSelect = document.querySelector('#xnm, select[name="xnm"]');
    var termSelect = document.querySelector('#xqm, select[name="xqm"]');
    var now = new Date();
    var month = now.getMonth() + 1;
    var year = yearSelect && yearSelect.value
      ? yearSelect.value
      : String(month >= 9 ? now.getFullYear() : now.getFullYear() - 1);
    var term = termSelect && termSelect.value
      ? termSelect.value
      : (month >= 2 && month <= 8 ? '12' : '3');
    var pathname = window.location.pathname || '/';
    var marker = pathname.indexOf('/jwglxt/');
    var root = marker >= 0 ? pathname.substring(0, marker) + '/jwglxt' : '/jwglxt';
    var endpoints = [
      root + '/kbcx/xskbcx_cxXsgrkb.html?gnmkdm=N253508',
      root + '/kbcx/xskbcx_cxXsKb.html?gnmkdm=N2151'
    ];
    var body = 'xnm=' + encodeURIComponent(year) + '&xqm=' + encodeURIComponent(term);
    schoolQueryCourses(endpoints, [body], results, function(data) {
      return data.kbList || data.items || data.rows || [];
    }, add, true);
  } catch (_) {}

  if (results.length > 0) return JSON.stringify(results);
  return ''' +
      GenericAdapter.fallbackJs +
      r''';
})()
''';
}
