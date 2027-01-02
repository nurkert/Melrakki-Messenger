// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_matrix/testing.dart' show formattedIn;

/// The content of a message that came with both texts, as other apps send it.
TextContent formatted(String text, String html) => TextContent(
  text,
  formatted: formattedIn({
    'format': 'org.matrix.custom.html',
    'formatted_body': html,
  }),
);

/// An answer as an assistant writes it, with everything that Markdown has.
TextContent assistantAnswer({required bool isGerman}) {
  String t(String en, String de) => isGerman ? de : en;
  final title = t('Backup of the garden photos', 'Sicherung der Gartenfotos');
  return formatted(
    '## $title\n\n**${t('Done', 'Fertig')}** …',
    '<h2>$title</h2>'
        '<p><strong>${t('Done.', 'Fertig.')}</strong> '
        '${t('The copy has', 'Die Kopie hat')} <em>1,284</em> '
        '${t('pictures. Three things to know:', 'Bilder. Drei Dinge dazu:')}</p>'
        '<ol>'
        '<li>${t('It lies in', 'Sie liegt in')} <code>backup/2026</code></li>'
        '<li>${t('Two were there twice', 'Zwei gab es doppelt')}:'
        '<ul><li>tulips.jpg</li><li><del>pond.jpg</del></li></ul></li>'
        '<li><a href="https://example.org/plan">'
        '${t('The plan for next time', 'Der Plan fürs nächste Mal')}</a></li>'
        '</ol>'
        '<blockquote><p>${t('Keep one copy elsewhere.', 'Eine Kopie gehört woandershin.')}</p></blockquote>'
        '<pre><code class="language-sh">rsync --archive --delete ~/photos/garden/ backup:/photos/garden/\n'
        'echo done\n</code></pre>'
        '<table><thead><tr><th>${t('Month', 'Monat')}</th>'
        '<th>${t('Pictures', 'Bilder')}</th><th>MB</th></tr></thead><tbody>'
        '<tr><td>${t('May', 'Mai')}</td><td>412</td><td>1,930</td></tr>'
        '<tr><td>${t('June', 'Juni')}</td><td>872</td><td>4,105</td></tr>'
        '</tbody></table>'
        '<hr><p>${t('Shall I do this every Sunday?', 'Soll ich das jeden Sonntag machen?')}</p>',
  );
}
