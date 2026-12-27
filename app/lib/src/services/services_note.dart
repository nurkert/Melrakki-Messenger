// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../shared/failure_text.dart';
import 'services_dialog.dart';
import 'services_providers.dart';
import 'services_texts.dart';

/// Above the chats: what there is to say about other services, one thing at a
/// time. It never opens by itself.
class ServicesNote extends ConsumerWidget {
  const ServicesNote({super.key});

  /// Fewer are there before anybody has read that they are coming.
  static const _fewArrive = 3;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final services = ref.read(servicesProvider.notifier);
    final arriving = ref.watch(servicesProvider.select((s) => s.arriving));
    final note = switch (ref.watch(servicesNoteProvider)) {
      StoppedNews(:final service) => AppNotice(
        icon: AppIcon(AppIcons.warning),
        tone: AppNoticeTone.warning,
        title: texts.servicesStopTitle(foreignName(service.name)),
        text: texts.servicesStopText,
        actions: [
          AppButton(
            label: texts.servicesStopOpen,
            onPressed: () => unawaited(openStoppedService(context, service)),
          ),
        ],
      ),
      SignedOutNews(:final service) => AppNotice(
        icon: AppIcon(AppIcons.link),
        isNews: true,
        title: texts.servicesOutTitle(foreignName(service.name)),
        text: switch (service.account) {
          null => texts.servicesOutText,
          final account => texts.servicesOutAccount(foreignName(account)),
        },
        actions: [
          AppButton(
            label: texts.servicesOutOpen,
            onPressed: () {
              services.dismiss(service);
              ref.read(openChatProvider.notifier).open(service.chatId);
            },
          ),
          AppButton(
            label: texts.issueSeen,
            onPressed: () => services.dismiss(service),
          ),
        ],
      ),
      QuestionNews(services: final found) => AppNotice(
        icon: AppIcon(AppIcons.link),
        title: found.length == 1
            ? texts.servicesAskOne(foreignName(found.single.name))
            : texts.servicesAskMany,
        text: found.length == 1
            ? texts.servicesAskOneText
            : texts.servicesAskManyText(
                texts.serviceNames(found.map((one) => one.name)),
              ),
        actions: [
          AppButton(
            label: texts.servicesShow,
            onPressed: () => unawaited(openServicesQuestion(context)),
          ),
          AppButton(label: texts.identityLater, onPressed: services.answered),
        ],
      ),
      null => null,
    };
    if (note != null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
        child: note,
      );
    }
    if (arriving <= _fewArrive ||
        ref.watch(accountStateProvider) != AccountState.online) {
      return const SizedBox();
    }
    final theme = AppTheme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
      child: Text(
        texts.servicesArriving(arriving),
        style: theme.text(AppTextSizes.small, color: theme.colors.textMuted),
      ),
    );
  }
}
