import 'package:flutter_test/flutter_test.dart';
import 'support/node_extractor.dart';
import 'package:recess/features/import/data/configured_school_adapter.dart';
import 'package:recess/features/import/data/jufe_adapter.dart';
import 'package:recess/features/import/data/ncu_adapter.dart';
import 'package:recess/features/import/data/school_adapter.dart';

void main() {
  const expectedSchoolNames = {
    '北京大学',
    '清华大学',
    '中国人民大学',
    '北京航空航天大学',
    '北京理工大学',
    '中国农业大学',
    '北京师范大学',
    '中央民族大学',
    '南开大学',
    '天津大学',
    '大连理工大学',
    '东北大学',
    '吉林大学',
    '哈尔滨工业大学',
    '复旦大学',
    '同济大学',
    '上海交通大学',
    '华东师范大学',
    '南京大学',
    '东南大学',
    '浙江大学',
    '中国科学技术大学',
    '厦门大学',
    '山东大学',
    '中国海洋大学',
    '武汉大学',
    '华中科技大学',
    '湖南大学',
    '中南大学',
    '国防科技大学',
    '中山大学',
    '华南理工大学',
    '四川大学',
    '电子科技大学',
    '重庆大学',
    '西安交通大学',
    '西北工业大学',
    '西北农林科技大学',
    '兰州大学',
    '井冈山大学',
    '江西财经大学',
    '南昌大学',
    '沈阳化工大学',
  };

  test('高校目录完整且没有重复学校', () {
    final names = schoolAdapters.map((e) => e.schoolName).toSet();

    expect(schoolAdapters, hasLength(43));
    expect(names, expectedSchoolNames);
    expect(names, hasLength(schoolAdapters.length));
  });

  test('高校目录按校名拼音字母顺序排列', () {
    final actualKeys = schoolAdapters
        .map((adapter) => adapter.pinyin)
        .toList();
    final sortedKeys = [...actualKeys]..sort();

    expect(actualKeys, orderedEquals(sortedKeys));
    expect(
      schoolAdapters.map((adapter) => adapter.schoolName).take(7),
      [
        '北京大学',
        '北京航空航天大学',
        '北京理工大学',
        '北京师范大学',
        '重庆大学',
        '大连理工大学',
        '电子科技大学',
      ],
    );
  });

  test('南昌大学与江西财经大学均注册为专用适配器', () {
    final ncu = schoolAdapters.singleWhere(
      (adapter) => adapter.schoolName == '南昌大学',
    );
    final jufe = schoolAdapters.singleWhere(
      (adapter) => adapter.schoolName == '江西财经大学',
    );

    expect(ncu, isA<NcuAdapter>());
    expect(jufe, isA<JufeAdapter>());
    expect(ncu.supportLevel, AdapterSupportLevel.schoolVerified);
    expect(jufe.supportLevel, AdapterSupportLevel.schoolVerified);
  });

  test('所有学校入口均为有效 HTTP(S) URL 且抽取脚本非空', () {
    for (final adapter in schoolAdapters) {
      final uri = Uri.tryParse(adapter.loginUrl);
      expect(uri, isNotNull, reason: adapter.schoolName);
      expect(uri!.scheme, anyOf('http', 'https'), reason: adapter.schoolName);
      expect(uri.host, isNotEmpty, reason: adapter.schoolName);
      expect(adapter.extractJs.trim(), isNotEmpty, reason: adapter.schoolName);
    }
  });

  test('新版正方学校使用登录态接口并保留 DOM 回退', () {
    final adapter = schoolAdapters.singleWhere(
      (item) => item.schoolName == '浙江大学',
    );

    expect(adapter, isA<ConfiguredSchoolAdapter>());
    expect(adapter.systemName, '正方教务');
    expect(adapter.supportLevel, AdapterSupportLevel.systemCompatible);
    expect(adapter.extractJs, contains('xskbcx_cxXsgrkb.html'));
    expect(adapter.extractJs, contains("document.querySelector('#kbTable')"));
  });

  test('新版正方接口解析课程、单双周和节次', () async {
    final adapter = schoolAdapters.singleWhere(
      (item) => item.schoolName == '浙江大学',
    );
    final script = '''
      global.window = { location: { pathname: '/jwglxt/kbcx/index.html' } };
      global.document = {
        querySelector: function(selector) {
          if (selector.indexOf('xnm') >= 0) return { value: '2025' };
          if (selector.indexOf('xqm') >= 0) return { value: '12' };
          return null;
        }
      };
      global.XMLHttpRequest = function() {
        this.open = function() {};
        this.setRequestHeader = function() {};
        this.send = function() {
          this.status = 200;
          this.responseText = JSON.stringify({ kbList: [{
            kcmc: '高等数学', xqj: '3', jcs: '3-4节',
            zcd: '1-8周(单)', xm: '张老师', cdmc: '东教101'
          }] });
        };
      };
    ''';
    final courses = await runAdapterCourses(
      adapter, script, tag: 'zhengfang',
    );
    expect(courses, hasLength(1));
    expect(courses.single, {
      'name': '高等数学',
      'teacher': '张老师',
      'location': '东教101',
      'dayOfWeek': 3,
      'startSection': 3,
      'endSection': 4,
      'weeks': [1, 3, 5, 7],
    });
  });

  test('正方第一个地址失败时按顺序回退，保留无效记录供预览统计', () async {
    final adapter = schoolAdapters.singleWhere((s) => s.schoolName == '浙江大学');
    final (courses, requests) = await runAdapterExtractorProbe(
      adapter,
      r'''
        const calls = [];
        global.window = { location: { pathname: '/school/jwglxt/kbcx/index.html' } };
        global.document = {
          querySelector: s => ({value: s.includes('xnm') ? '2026' : '12'})
        };
        global.XMLHttpRequest = function() {
          this.open = (method, url) => this.url = url;
          this.setRequestHeader = () => {};
          this.send = body => {
            calls.push([this.url, body]);
            this.status = 200;
            this.responseText = calls.length === 1 ? 'invalid' : JSON.stringify({
              rows: [null, {kcmc: '高数', xqj: 2, jcs: '3-4', zcd: '1-2周'}]
            });
          };
        };
      ''',
      probe: 'calls',
      tag: 'zhengfang_retry',
    );
    expect(requests, [
      ['/school/jwglxt/kbcx/xskbcx_cxXsgrkb.html?gnmkdm=N253508', 'xnm=2026&xqm=12'],
      ['/school/jwglxt/kbcx/xskbcx_cxXsKb.html?gnmkdm=N2151', 'xnm=2026&xqm=12'],
    ]);
    expect(courses, hasLength(2));
    expect(courses.first, isNull);
    expect(courses.last['name'], '高数');
  });

  test('正方已解析部分课程时遇到损坏字段，不混入备用地址的课表', () async {
    final adapter = schoolAdapters.singleWhere((s) => s.schoolName == '浙江大学');
    final (courses, calls) = await runAdapterExtractorProbe(
      adapter,
      r'''
        let calls = 0;
        global.window = {location: {pathname: '/jwglxt/'}};
        global.document = {querySelector: () => null};
        global.XMLHttpRequest = function() {
          this.open = this.setRequestHeader = () => {};
          this.send = () => {
            this.status = 200;
            this.responseText = JSON.stringify({kbList: [
              {kcmc: ++calls === 1 ? '高数' : '物理', xqj: 2, jcs: '3-4', zcd: '1-2周'},
              {kcmc: {toString: 'bad'}}
            ]});
          };
        };
      ''',
      probe: 'calls',
    );
    expect(calls, 1);
    expect(courses.single['name'], '高数');
  });

  test('未知产品学校明确标记为通用抓取', () {
    final adapter = schoolAdapters.singleWhere(
      (item) => item.schoolName == '国防科技大学',
    );

    expect(adapter.systemName, '通用抓取');
    expect(adapter.supportLevel, AdapterSupportLevel.generic);
  });

  test('全量注册表学校名称唯一', () {
    final names = schoolAdapters.map((e) => e.schoolName).toList();
    expect(names.toSet(), hasLength(names.length));
  });
}
