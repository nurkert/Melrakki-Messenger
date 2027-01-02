// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:app_ui/app_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../l10n/generated/app_localizations.dart';
import '../brand.g.dart';
import '../home/link_dialog.dart';
import '../start/last_end.dart' show CopyDetails;
import 'newer_dialog.dart';
import 'newer_version.dart';
import 'parts.dart';
import 'terms_list.dart';
import 'this_build.dart';

/// Opens the [AppAboutDialog].
Future<void> openAbout(BuildContext context) => showAppDialog<void>(
  context,
  closeLabel: AppLocalizations.of(context).close,
  builder: (_) => const AppAboutDialog(),
);

/// The last line in the dialog of the account.
class AboutRow extends StatelessWidget {
  const AboutRow({super.key});

  @override
  Widget build(BuildContext context) => AppRow(
    icon: AppIcons.info,
    title: AppLocalizations.of(context).actionOpenAbout,
    value: Brand.version,
    onPressed: () => unawaited(openAbout(context)),
  );
}

/// What `tool/generate_brand.py` has written for the app to say.
Future<String> _read(BuildContext context, String name) =>
    DefaultAssetBundle.of(context).loadString('assets/about/$name');

/// The notes of this version, in lines such as `(kind: 'item', text: '…')`.
typedef _Notes = List<({String kind, String text})>;

/// In the language of the app, or in English where nobody has written them in
/// it. Empty for a version without notes.
Future<_Notes> _readNotes(BuildContext context) async {
  final language = Localizations.localeOf(context).languageCode;
  final all =
      jsonDecode(await _read(context, 'notes.json')) as Map<String, Object?>;
  return [
    for (final line in (all[language] ?? all['en'] ?? const []) as List)
      if (line case [final String kind, final String text])
        (kind: kind, text: text),
  ];
}

/// What the app says about itself: which version it is, its licence and where
/// its source is, everything that is in it, and what it does with what it knows.
/// Nothing is fetched for it.
class AppAboutDialog extends StatefulWidget {
  const AppAboutDialog({super.key});

  @override
  State<AppAboutDialog> createState() => _AppAboutDialogState();
}

enum _Page { notes, licence, whole, exception, parts, part }

class _AppAboutDialogState extends State<AppAboutDialog> {
  /// What lies above the first page.
  final _open = <_Page>[];
  _Notes _notes = const [];
  List<LicenseParagraph>? _terms;
  List<AppPart>? _parts;
  AppPart? _part;
  final _search = TextEditingController();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    unawaited(_findNotes());
  }

  Future<void> _findNotes() async {
    final notes = await _readNotes(context);
    if (mounted) setState(() => _notes = notes);
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _go(_Page page) => setState(() => _open.add(page));

  Future<void> _showTerms(_Page page) async {
    final text = await _read(
      context,
      page == _Page.whole ? 'licence.txt' : 'exception.txt',
    );
    if (!mounted) return;
    _terms = page == _Page.whole
        ? LicenseEntryWithLineBreaks(const [], text).paragraphs.toList()
        // Each of its lines is a paragraph.
        : [
            for (final line in text.split('\n'))
              if (line.isNotEmpty) LicenseParagraph(line, 0),
          ];
    _go(page);
  }

  Future<void> _showParts() async {
    _go(_Page.parts);
    if (_parts != null) return;
    final parts = await collectParts();
    if (mounted) setState(() => _parts = parts);
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return AppDialog.pages(
      closeLabel: texts.close,
      backLabel: texts.back,
      onBack: () => setState(_open.removeLast),
      pages: [
        _first(texts),
        for (final page in _open)
          switch (page) {
            _Page.notes => _notesPage(texts),
            _Page.licence => _licencePage(texts),
            _Page.whole || _Page.exception => AppDialogPage(
              key: ValueKey(page),
              title: page == _Page.whole
                  ? texts.aboutLicence
                  : texts.aboutException,
              isList: true,
              child: TermsList([_terms!]),
            ),
            _Page.parts => AppDialogPage(
              key: ValueKey(page),
              title: texts.aboutParts,
              isList: true,
              head: Padding(
                padding: const EdgeInsets.fromLTRB(26, 8, 26, 4),
                child: AppSearchField(
                  controller: _search,
                  label: texts.aboutPartsSearch,
                  clearLabel: texts.searchClear,
                  touch: isTouchPlatform,
                  autofocus: !isTouchPlatform,
                  onChanged: (_) => setState(() {}),
                ),
              ),
              child: PartsList(
                parts: _parts,
                typed: _search.text,
                onPressed: (part) {
                  _part = part;
                  _go(_Page.part);
                },
              ),
            ),
            _Page.part => AppDialogPage(
              key: ValueKey(page),
              title: _part!.name,
              isList: true,
              child: TermsList([
                for (final terms in _part!.terms) terms.paragraphs,
              ]),
            ),
          },
      ],
    );
  }

  AppDialogPage _first(AppLocalizations texts) {
    final theme = AppTheme.of(context);
    final quiet = theme.text(AppTextSizes.small, color: theme.colors.textMuted);
    final report = ThisBuild.describe().join('\n');
    return AppDialogPage(
      key: const ValueKey('about'),
      title: texts.actionOpenAbout,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MergeSemantics(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 14),
              child: Row(
                children: [
                  const AppCurledFox(size: 64),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          Brand.name,
                          style: theme.text(
                            AppTextSizes.heading,
                            weight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          texts.aboutVersion(Brand.version, Brand.build),
                          style: quiet,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_notes.isNotEmpty)
            AppRow(
              icon: AppIcons.newspaper,
              title: texts.aboutNotes,
              onPressed: () => _go(_Page.notes),
            ),
          if (NewerVersion.isOffered)
            AppRow(
              icon: AppIcons.retry,
              title: texts.newerLook,
              onPressed: () => unawaited(
                showAppDialog<void>(
                  context,
                  closeLabel: texts.close,
                  builder: (_) => const NewerDialog(),
                ),
              ),
            ),
          AppRow(
            icon: AppIcons.rules,
            title: texts.aboutLicence,
            text: texts.aboutLicenceShort,
            onPressed: () => _go(_Page.licence),
          ),
          AppRow(
            icon: AppIcons.open,
            title: texts.aboutSource,
            text: texts.aboutSourceShort,
            onPressed: () => unawaited(
              showAppDialog<void>(
                context,
                closeLabel: texts.close,
                builder: (_) => LinkDialog(
                  address: ThisBuild.source(),
                  title: texts.aboutSource,
                  text: texts.aboutSourceText,
                ),
              ),
            ),
          ),
          AppRow(
            icon: AppIcons.box,
            title: texts.aboutParts,
            onPressed: () => unawaited(_showParts()),
          ),
          AppSectionLabel(texts.aboutPrivacy),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              texts.aboutPrivacyText(Brand.shortName),
              style: theme.text(AppTextSizes.body),
            ),
          ),
          AppSectionLabel(texts.aboutReport),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
            child: Text(texts.aboutReportText, style: quiet),
          ),
          AppDetails(text: report, label: texts.details),
          const SizedBox(height: 10),
          CopyDetails(report, kind: AppButtonKind.secondary, isWide: true),
        ],
      ),
    );
  }

  AppDialogPage _notesPage(AppLocalizations texts) {
    final body = AppTheme.of(context).text(AppTextSizes.body);
    return AppDialogPage(
      key: const ValueKey(_Page.notes),
      title: texts.aboutNotes,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (:kind, :text) in _notes)
            switch (kind) {
              'title' => AppSectionLabel(text, inset: 4),
              'item' => Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ExcludeSemantics(child: Text('•', style: body)),
                    const SizedBox(width: 10),
                    Expanded(child: Text(text, style: body)),
                  ],
                ),
              ),
              _ => Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
                child: Text(text, style: body),
              ),
            },
        ],
      ),
    );
  }

  AppDialogPage _licencePage(AppLocalizations texts) {
    final body = AppTheme.of(context).text(AppTextSizes.body);
    return AppDialogPage(
      key: const ValueKey(_Page.licence),
      title: texts.aboutLicence,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final text in [
            texts.aboutLicenceText(Brand.shortName),
            texts.aboutExceptionText,
          ])
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
              child: Text(text, style: body),
            ),
          for (final (page, title) in [
            (_Page.whole, texts.aboutLicenceWhole),
            (_Page.exception, texts.aboutException),
          ])
            AppRow(
              icon: AppIcons.file,
              title: title,
              onPressed: () => unawaited(_showTerms(page)),
            ),
        ],
      ),
    );
  }
}
