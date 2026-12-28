// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/bridge_bots.dart';
import '../chats/session_providers.dart';
import '../shared/failure_text.dart';
import 'service_dialog.dart';
import 'services_providers.dart';
import 'services_texts.dart';

Future<void> openServicesQuestion(BuildContext context) =>
    _open(context, const ServicesQuestionDialog());

Future<void> openStoppedService(BuildContext context, ShownService service) =>
    _open(context, StoppedServiceDialog(service: service));

Future<void> _open(BuildContext context, Widget dialog) => showAppDialog<void>(
  context,
  closeLabel: AppLocalizations.of(context).close,
  builder: (_) => dialog,
);

/// Whether very large text on a small phone leaves room for hardly more than
/// what matters most. A card above the chats is one line then.
bool hasLittleRoom(BuildContext context) =>
    MediaQuery.sizeOf(context).height /
        MediaQuery.textScalerOf(context).scale(1) <
    480;

Widget _words(
  BuildContext context,
  String text, {
  bool isQuiet = false,

  /// As far in as the rows of a list. Beside facts it is less.
  double inset = 8,
}) {
  final theme = AppTheme.of(context);
  return Padding(
    padding: EdgeInsets.symmetric(horizontal: inset),
    child: Text(
      text,
      style: isQuiet
          ? theme.text(AppTextSizes.small, color: theme.colors.textMuted)
          : theme.text(AppTextSizes.body),
    ),
  );
}

Widget _problem(String text) => AppNotice(
  icon: AppIcon(AppIcons.warning),
  tone: AppNoticeTone.warning,
  text: text,
);

/// One question for all connections: a line with a tick for each. What is not
/// certain stands apart, has no tick, and is answered on a page of its own.
class ServicesQuestionDialog extends ConsumerStatefulWidget {
  const ServicesQuestionDialog({super.key});

  @override
  ConsumerState<ServicesQuestionDialog> createState() =>
      _ServicesQuestionDialogState();
}

class _ServicesQuestionDialogState
    extends ConsumerState<ServicesQuestionDialog> {
  /// Chosen in advance is what is certain when this opens. What comes while it
  /// is open appears without a tick: nobody may say yes to what they have not
  /// seen.
  late final _chosen = {
    for (final one
        in ref.read(servicesProvider).found ?? const <FoundService>[])
      if (one.isSure) one.id,
  };
  String? _about;
  bool _isBusy = false;
  String? _failure;

  Future<void> _show(
    List<FoundService> chosen,
    List<FoundService> asked,
  ) async {
    setState(() {
      _isBusy = true;
      _failure = null;
    });
    final services = ref.read(servicesProvider.notifier);
    final failed = <String>[];
    ServiceProblem? problem;
    for (final service in chosen) {
      final one = await services.show(service);
      if (one == null) continue;
      problem = one;
      failed.add(service.name);
    }
    // Also if somebody has closed this meanwhile.
    if (problem == null) services.answered(asked);
    if (!mounted) return;
    if (problem == null) return Navigator.pop(context);
    final texts = AppLocalizations.of(context);
    setState(() {
      _isBusy = false;
      _failure = failed.length == chosen.length
          ? texts.serviceProblem(problem!)
          : texts.servicesSome(texts.serviceNames(failed));
    });
    await services.look();
  }

  void _later(List<FoundService> asked) {
    ref.read(servicesProvider.notifier).answered(asked);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final now = ref.watch(servicesProvider);
    final found = now.found ?? const <FoundService>[];
    final sure = [
      for (final one in found)
        if (one.isSure) one,
    ];
    final unsure = [
      for (final one in found)
        if (!one.isSure) one,
    ];
    final chosen = [
      for (final one in sure)
        if (_chosen.contains(one.id)) one,
    ];
    final about = found.where((one) => one.id == _about).firstOrNull;
    return AppDialog.pages(
      closeLabel: texts.close,
      backLabel: texts.back,
      onBack: _isBusy ? null : () => setState(() => _about = null),
      pages: [
        AppDialogPage(
          key: const ValueKey('services'),
          title: texts.bridgeChatsTitle,
          foot: _words(context, texts.servicesReads),
          actions: [
            AppButton(
              label: texts.identityLater,
              onPressed: _isBusy ? null : () => _later(sure),
            ),
            AppButton(
              label: texts.servicesShow,
              kind: AppButtonKind.primary,
              busy: _isBusy,
              onPressed: chosen.isEmpty
                  ? null
                  : () => unawaited(_show(chosen, sure)),
            ),
          ],
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // The services themselves have to be in sight.
              if (!hasLittleRoom(context)) ...[
                _words(context, texts.servicesPick, isQuiet: true),
                const SizedBox(height: 10),
              ],
              for (final one in sure)
                _ServiceRow(
                  service: one,
                  isChosen: _chosen.contains(one.id),
                  onPressed: _isBusy
                      ? null
                      : () => setState(
                          () => _chosen.remove(one.id) || _chosen.add(one.id),
                        ),
                  onAbout: _isBusy
                      ? null
                      : () => setState(() => _about = one.id),
                ),
              if (sure.isEmpty && unsure.isEmpty)
                _words(context, texts.servicesNothing),
              if (unsure.isNotEmpty) ...[
                AppSectionLabel(texts.servicesUnsure),
                _words(context, texts.servicesUnsureText, isQuiet: true),
                const SizedBox(height: 6),
                for (final one in unsure)
                  _UnsureRow(
                    service: one,
                    onPressed: _isBusy
                        ? null
                        : () => setState(() => _about = one.id),
                  ),
              ],
              if (_failure case final failure?) ...[
                const SizedBox(height: 10),
                _problem(failure),
              ],
            ],
          ),
        ),
        if (about != null)
          aboutService(
            context,
            about,
            onDone: () => setState(() => _about = null),
          ),
      ],
    );
  }
}

class _ServiceRow extends StatelessWidget {
  const _ServiceRow({
    required this.service,
    required this.isChosen,
    required this.onPressed,
    required this.onAbout,
  });

  final FoundService service;
  final bool isChosen;
  final VoidCallback? onPressed;
  final VoidCallback? onAbout;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return Row(
      children: [
        Expanded(
          child: AppPersonRow(
            avatar: _Sign(service.service),
            title: foreignName(service.name),
            text: texts.serviceDetails(service),
            isChosen: isChosen,
            onPressed: onPressed,
          ),
        ),
        AppIconButton(
          icon: AppIcon(AppIcons.info),
          label: texts.servicesAbout(foreignName(service.name)),
          touch: isTouchPlatform,
          onPressed: onAbout,
        ),
      ],
    );
  }
}

class _UnsureRow extends StatelessWidget {
  const _UnsureRow({super.key, required this.service, required this.onPressed});

  final FoundService service;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => AppRow(
    icon: AppIcons.warning,
    title: foreignName(service.name),
    // Two of the same name are told apart by it.
    text: foreignId(service.bot),
    onPressed: onPressed,
  );
}

class _Sign extends StatelessWidget {
  const _Sign(this.service);

  final String service;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: AppServiceBadge(
      service: ServiceLook.named(service),
      ground: AppTheme.of(context).colors.dialog,
      size: 34,
    ),
  );
}

/// Everything about one connection: who speaks for it, why it is trusted or
/// what speaks against it. Where something does, this is the place to say yes.
AppDialogPage aboutService(
  BuildContext context,
  FoundService service, {
  required VoidCallback onDone,
}) {
  final texts = AppLocalizations.of(context);
  final facts = [
    if (service.accounts.isNotEmpty) ...[
      AppFact(
        label: texts.servicesAccounts,
        value: service.accounts.map(foreignName).join(', '),
      ),
      const SizedBox(height: 14),
    ],
    AppFact(label: texts.servicesAddress, value: foreignId(service.bot)),
    const SizedBox(height: 14),
  ];
  return AppDialogPage(
    key: ValueKey('about ${service.id}'),
    title: cleanName(service.name),
    foot: service.isSure
        ? null
        : _words(context, texts.servicesReads, inset: 4),
    actions: [
      if (!service.isSure) _ShowAnyway(service: service, onDone: onDone),
    ],
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (service.isSure) ...[
          ...facts,
          AppFact(
            label: texts.servicesWhy,
            value: service.isReserved
                ? texts.servicesWhyReserved
                : texts.servicesWhyUsual,
          ),
          const SizedBox(height: 14),
          AppFact(label: texts.servicesReads, value: texts.servicesReadsMore),
        ] else ...[
          // First: it is why this page is there.
          AppNotice(
            icon: AppIcon(AppIcons.warning),
            tone: AppNoticeTone.warning,
            title: texts.servicesWhyNot,
            text: [
              for (final doubt in ServiceDoubt.values)
                if (service.doubts.contains(doubt))
                  texts.serviceDoubt(service, doubt),
            ].join('\n'),
          ),
          const SizedBox(height: 14),
          ...facts,
        ],
      ],
    ),
  );
}

class _ShowAnyway extends ConsumerStatefulWidget {
  const _ShowAnyway({required this.service, required this.onDone});

  final FoundService service;
  final VoidCallback onDone;

  @override
  ConsumerState<_ShowAnyway> createState() => _ShowAnywayState();
}

class _ShowAnywayState extends ConsumerState<_ShowAnyway> {
  bool _isBusy = false;
  ServiceProblem? _failure;

  Future<void> _show() async {
    setState(() {
      _isBusy = true;
      _failure = null;
    });
    final services = ref.read(servicesProvider.notifier);
    final problem = await services.show(widget.service);
    if (!mounted) return;
    if (problem == null) return widget.onDone();
    setState(() {
      _isBusy = false;
      _failure = problem;
    });
    await services.look();
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (_failure case final failure?) ...[
          _problem(texts.serviceProblem(failure)),
          const SizedBox(height: 10),
        ],
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          runSpacing: 4,
          children: [
            AppButton(
              label: texts.cancel,
              autofocus: true,
              onPressed: _isBusy ? null : widget.onDone,
            ),
            AppButton(
              label: texts.servicesShowThis,
              busy: _isBusy,
              onPressed: () => unawaited(_show()),
            ),
          ],
        ),
      ],
    );
  }
}

/// The connection for which [bot] speaks, if its identity is the question.
ShownService? stoppedServiceOf(WidgetRef ref, String bot) => ref
    .read(servicesProvider)
    .stopped
    .where((one) => one.bot == bot && one.stop!.hasOtherIdentity)
    .firstOrNull;

/// What has changed about a connection that the user has said yes to, and the
/// yes to it as it is now. It counts for all of its chats.
class StoppedServiceDialog extends ConsumerStatefulWidget {
  const StoppedServiceDialog({super.key, required this.service});

  final ShownService service;

  @override
  ConsumerState<StoppedServiceDialog> createState() =>
      _StoppedServiceDialogState();
}

class _StoppedServiceDialogState extends ConsumerState<StoppedServiceDialog> {
  bool _isBusy = false;
  ServiceProblem? _failure;

  Future<void> _show(ShownService service) async {
    setState(() {
      _isBusy = true;
      _failure = null;
    });
    final problem = await ref
        .read(servicesProvider.notifier)
        .showAgain(service);
    if (!mounted) return;
    if (problem == null) return Navigator.pop(context);
    setState(() {
      _isBusy = false;
      _failure = problem;
    });
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    // What is agreed to is what stands here, also if more comes meanwhile.
    final service = ref.watch(
      servicesProvider.select(
        (now) =>
            now.stopped.where((s) => s.id == widget.service.id).firstOrNull,
      ),
    );
    final stop = service?.stop;
    return AppDialog(
      title: texts.servicesStopTitle(cleanName(widget.service.name)),
      closeLabel: texts.close,
      isHeld: _isBusy,
      actions: [
        AppButton(
          label: texts.cancel,
          autofocus: true,
          onPressed: _isBusy ? null : () => Navigator.pop(context),
        ),
        if (service != null)
          AppButton(
            label: texts.servicesStopYes,
            kind: AppButtonKind.primary,
            busy: _isBusy,
            onPressed: () => unawaited(_show(service)),
          ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final line
              in stop == null ? const <String>[] : texts.serviceStop(stop)) ...[
            _words(context, line, inset: 4),
            const SizedBox(height: 12),
          ],
          _words(
            context,
            texts.servicesStopOnce(foreignName(widget.service.name)),
            isQuiet: true,
            inset: 4,
          ),
          const SizedBox(height: 14),
          AppFact(
            label: texts.servicesAddress,
            value: foreignId(widget.service.bot),
          ),
          if (_failure case final failure?) ...[
            const SizedBox(height: 14),
            _problem(texts.serviceProblem(failure)),
          ],
        ],
      ),
    );
  }
}

/// Whether there is anything about other services to be looked at or changed.
final hasServicesProvider = Provider<bool>((ref) {
  final now = ref.watch(servicesProvider);
  return now.unanswered.isNotEmpty ||
      now.shown.isNotEmpty ||
      ref.watch(
        chatsProvider.select((all) => all.any((c) => c.bridge != null)),
      ) ||
      ref.watch(chatsWithBotsProvider.select((all) => all.isNotEmpty)) ||
      // Whoever has switched it off must find the way back.
      !ref.watch(hidesBotsProvider);
});

/// The line in the settings, for whoever has chats of other services. It keeps
/// what the note above the chats has asked, also after "Later".
class ServicesRow extends ConsumerWidget {
  const ServicesRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(hasServicesProvider)) return const SizedBox();
    final now = ref.watch(servicesProvider);
    return AppRow(
      icon: AppIcons.group,
      title: AppLocalizations.of(context).bridgeChatsTitle,
      warns: now.stopped.isNotEmpty,
      onPressed: () => unawaited(_open(context, const ServicesDialog())),
    );
  }
}

/// Which services are shown like all other chats, each with a switch, and one
/// for all of them.
class ServicesDialog extends ConsumerStatefulWidget {
  const ServicesDialog({super.key});

  @override
  ConsumerState<ServicesDialog> createState() => _ServicesDialogState();
}

/// One line there. The ID is the same before and after the yes.
typedef _Line = ({
  String id,
  String name,
  String service,
  ShownService? shown,
  FoundService? found,
});

class _ServicesDialogState extends ConsumerState<ServicesDialog> {
  /// What is being switched stays in its place meanwhile.
  final _busy = <String, _Line>{};
  String? _about;
  ServiceProblem? _failure;

  @override
  void initState() {
    super.initState();
    final now = ref.read(servicesProvider);
    final isOpen =
        now.found?.any((s) => s.doubts.contains(ServiceDoubt.notChecked)) ??
        // Also without a question: what is missing is known only then.
        true;
    // Not while this is built.
    if (isOpen) {
      scheduleMicrotask(() {
        if (mounted) unawaited(ref.read(servicesProvider.notifier).look());
      });
    }
  }

  Future<void> _switch(_Line line, {required bool isOn}) async {
    setState(() {
      _busy[line.id] = line;
      _failure = null;
    });
    // Whoever decides here needs no question above the chats.
    final services = ref.read(servicesProvider.notifier)
      ..decides(line.shown?.bot);
    final problem = isOn
        ? await services.show(line.found!)
        : await services.stopShowing(line.shown!.id);
    if (!mounted) return;
    setState(() {
      _busy.remove(line.id);
      _failure = problem;
    });
  }

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final now = ref.watch(servicesProvider);
    final hides = ref.watch(hidesBotsProvider);
    final withChats = {
      for (final chat in ref.watch(chatsProvider)) ?chat.bridge?.id,
    };
    final lines = <String, _Line>{
      for (final one in now.shown)
        '${one.bot} ${one.service}': (
          id: '${one.bot} ${one.service}',
          name: one.name,
          service: one.service,
          shown: one,
          found: null,
        ),
      for (final one in now.found ?? const <FoundService>[])
        one.id: (
          id: one.id,
          name: one.name,
          service: one.service,
          shown: null,
          found: one,
        ),
    };
    for (final line in _busy.values) {
      lines.putIfAbsent(line.id, () => line);
    }
    final all = [...lines.values]
      ..sort((a, b) {
        final order = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        return order != 0 ? order : a.id.compareTo(b.id);
      });
    final about = lines[_about]?.found;
    return AppDialog.pages(
      closeLabel: texts.close,
      backLabel: texts.back,
      onBack: () => setState(() => _about = null),
      pages: [
        AppDialogPage(
          key: const ValueKey('services'),
          title: texts.bridgeChatsTitle,
          foot: all.isEmpty ? null : _words(context, texts.servicesReads),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppSwitchRow(
                label: texts.bridgeChatsNative,
                hint: texts.bridgeChatsNativeText,
                value: hides,
                onChanged: (hides) =>
                    ref.read(hidesBotsProvider.notifier).set(hides: hides),
              ),
              for (final one in now.shown)
                if (one.stop == null && (one.canSignIn || one.hasAccounts))
                  AppRow(
                    key: ValueKey('accounts ${one.id}'),
                    icon: AppIcons.person,
                    title: foreignName(one.name),
                    // Another account there can still work.
                    text: now.out[one.id]?.isAll ?? false
                        ? texts.serviceNotConnectedRow
                        : !one.canSignIn
                        ? texts.serviceAccountsRow
                        : withChats.contains(one.id)
                        ? texts.serviceOpenRow
                        : texts.serviceNoChatsRow,
                    onPressed: () => unawaited(openService(context, one)),
                  ),
              if (all.isNotEmpty) AppSectionLabel(texts.servicesEach),
              for (final line in all) ...[
                _line(texts, line, hides: hides),
                const SizedBox(height: 6),
              ],
              if (now.missing.isNotEmpty)
                _words(
                  context,
                  texts.servicesMissing(now.missing.join(', ')),
                  isQuiet: true,
                ),
              if (now.isLooking && all.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(18),
                  child: Center(
                    child: Semantics(
                      label: texts.servicesLooking,
                      child: const AppLateSpinner(),
                    ),
                  ),
                ),
              if (_failure case final failure?)
                _problem(texts.serviceProblem(failure)),
            ],
          ),
        ),
        if (about != null)
          aboutService(
            context,
            about,
            onDone: () => setState(() => _about = null),
          ),
      ],
    );
  }

  Widget _line(AppLocalizations texts, _Line line, {required bool hides}) {
    final (id: _, :name, service: _, :shown, :found) = line;
    if (shown != null && shown.stop != null) {
      return AppRow(
        key: ValueKey(line.id),
        icon: AppIcons.warning,
        title: texts.servicesStopTitle(foreignName(name)),
        warns: true,
        onPressed: () => unawaited(openStoppedService(context, shown)),
      );
    }
    if (found != null && !found.isSure) {
      return _UnsureRow(
        key: ValueKey(line.id),
        service: found,
        onPressed: () => setState(() => _about = found.id),
      );
    }
    return AppSwitchRow(
      key: ValueKey(line.id),
      label: foreignName(name),
      hint: found == null ? null : texts.serviceDetails(found),
      value: shown != null && hides,
      // With all of them off, one alone cannot be on.
      onChanged: _busy.containsKey(line.id) || !hides
          ? null
          : (isOn) => unawaited(_switch(line, isOn: isOn)),
    );
  }
}
