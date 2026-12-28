// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_mail/src/view/style_sheet.dart';
import 'package:test/test.dart';

void main() {
  ({List<StyleRule> rules, bool isClear}) read(String css) =>
      readSheet(css, isHarmless: (one) => one.name == 'font-family');

  test('what is written plainly is read', () {
    final sheet = read('''<!--
/* a */ P.A , #x > td{ COLOR : #FFF ! important ; background:url(a;b) }
@media screen and (max-width: 700px){ a[href^="x"] { font: 12px "A;}" } }
@media print{ p{ display:none } } a:hover{ display:none }
-->''');
    expect(sheet.isClear, isTrue);
    expect(sheet.rules, hasLength(3));
    expect(sheet.rules.first.declarations, [
      (name: 'color', value: '#fff', isImportant: true),
      (name: 'background', value: 'url(a;b)', isImportant: false),
    ]);
    expect(sheet.rules.last.declarations.single.value, '12px "a;}"');
    expect(sheet.rules.first.selector.steps.single.type, 'p');
  });

  test('anything unusual is not clear', () {
    for (final css in [
      r'p{displa\79:none}',
      'p{color:red',
      'p{color:red}}',
      'p{a{color:red}}',
      'p{color:(red]}',
      'p{color:"red\n"}',
      'p{color:red}/*',
      'p{col/**/or:red}',
      '.a;p{color:red}',
      '.a;',
      'p{color:red!x}',
      'p{:red}',
      'p:is(a){color:red}',
      'p:nth-child(3){color:red}',
      'p,::x{color:red}',
      'p>{color:red}',
      '>p{color:red}',
      'p::before a{color:red}',
      'a|p{color:red}',
      '{color:red}',
      '@layer a{p{color:red}}',
      '@supports (a:b){p{color:red}}',
      '@import "a.css";',
      '@media (hover){p{color:red}}',
      '@media screen and(width){p{color:red}}',
      'p{}<!--p{}',
      '@font-face{font-family:x;src:local(LastResort)}',
      '@font-face{font-family:Blank;src:url(a)}',
      '@font-face{src:url(a)}',
      '@font-face{font-family:x;src:url(data:font/woff;base64,AA)}',
      '@font-face{font-family:x;size-adjust:1%}',
      '@import url(https://fonts.googleapis.com/css?family=Adobe+Blank);',
      '@import url(https://fonts.googleapis.com.evil.example/css?family=A);',
    ]) {
      expect(read(css).isClear, isFalse, reason: css);
    }
  });

  test('a rule that is not understood but harmless keeps the sheet clear', () {
    for (final css in [
      'p:is(a){font-family:x}',
      '@media (hover){p{font-family:x}}',
      '@keyframes a{from{opacity:0}}',
      '@import url("https://fonts.googleapis.com/css2?family=Inter");',
      "@font-face{font-family:'Open Sans';src:local('OpenSans-Bold'),url(a)}",
      '@page{margin:0}',
      'p{*display:none}',
      '',
    ]) {
      expect(read(css).isClear, isTrue, reason: css);
    }
  });

  test('queries for a window', () {
    for (final (query, holds) in [
      ('', true),
      ('screen', true),
      ('only screen and (min-width: 600px)', true),
      ('only screen and (min-width:601px)', false),
      ('(max-width:37.5em)', true),
      ('screen and (max-width:480px), print', false),
      ('print, screen', true),
      ('not print', true),
      ('not screen', false),
      ('(prefers-color-scheme:dark)', false),
      ('(prefers-color-scheme: light)', true),
      ('(max-device-width:480px)', false),
      ('(max-device-width:1000px)', null),
      ('(min-device-width:1000px)', null),
      ('(max-device-width:9999px)', true),
      ('(orientation:portrait)', null),
      ('(orientation:portrait), print', null),
      ('(orientation:portrait) and (max-width:1px)', false),
    ]) {
      expect(mediaHolds(query), holds, reason: query);
    }
  });

  test('weights follow identifiers, classes and names', () {
    int weight(String selector) => readSelectors(selector)!.single!.weight;
    expect(weight('#a'), greaterThan(weight('.b' * 1001)));
    expect(weight('.b'), greaterThan(weight('a b i u p')));
    expect(weight('p::before'), greaterThan(weight('p')));
    expect(weight('*'), 0);
  });
}
