// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/session_providers.dart';
import '../shared/failure_text.dart';
import 'service_dialog.dart';
import 'service_providers.dart';
import 'services_dialog.dart';
import 'services_providers.dart';
import 'services_texts.dart';
import 'signed_out_chats.dart';

/// Above the chats: what there is to say about other services, one thing at a
/// time. It never opens by itself.
class ServicesNote extends ConsumerWidget {
  const ServicesNote({super.key});

  /// Fewer are there before anybody has read that they are coming.
  static const _fewArrive = 3;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final texts = AppLocalizations.of(context);
    final arriving = ref.watch(servicesProvider.select((s) => s.arriving));
    final news = ref.watch(servicesNoteProvider);
    if (news != null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
        child: hasLittleRoom(context) || ref.watch(servicesNoteIsSecondProvider)
            ? _line(context, ref, texts, news)
            : _card(context, ref, texts, news),
      );
    }
    if (arriving <= _fewArrive ||
        ref.watch(accountStateProvider) != AccountState.online) {
      return const SizedBox();
    }
    final theme = AppTheme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
      child: Text(
        texts.servicesArriving(arriving),
        style: theme.text(AppTextSizes.small, color: theme.colors.textMuted),
      ),
    );
  }

  static String _title(AppLocalizations texts, ServicesNews news) =>
      switch (news) {
        StoppedNews(:final service) => texts.servicesStopTitle(
          foreignName(service.name),
        ),
        SignedOutNews(:final service) => texts.servicesOutTitle(
          foreignName(service.name),
        ),
        UnreadableNews(:final service) => texts.servicesUnreadableTitle(
          foreignName(service.name),
        ),
        DeadChatsNews(:final service) => texts.serviceDeadTitle(
          foreignName(service.name),
        ),
        QuestionNews(services: [final only]) => texts.servicesAskOne(
          foreignName(only.name),
        ),
        QuestionNews() => texts.servicesAskMany,
      };

  /// Where one can sign in to the service, or else the chat with its bot.
  static void _open(
    BuildContext context,
    WidgetRef ref,
    String id,
    String chatId, {
    String? login,
  }) {
    final service = serviceToSignIn(ref.read(servicesProvider), id);
    if (service == null) {
      ref.read(openChatProvider.notifier).open(chatId);
    } else {
      unawaited(openService(context, service, login: login));
    }
  }

  static void _lead(BuildContext context, WidgetRef ref, ServicesNews news) {
    switch (news) {
      case StoppedNews(:final service):
        unawaited(openStoppedService(context, service));
      case SignedOutNews(:final service):
        ref.read(servicesProvider.notifier).dismiss(service);
        _open(context, ref, service.id, service.chatId, login: service.login);
      case UnreadableNews(:final service):
        ref.read(servicesProvider.notifier).dismissUnreadable(service);
        // The list of accounts there says what the message cannot.
        _open(context, ref, service.id, service.chatId);
      case DeadChatsNews(:final service):
        ref.read(signedOutChatsProvider.notifier).hide(service.id);
      case QuestionNews():
        unawaited(openServicesQuestion(context));
    }
  }

  Widget _line(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations texts,
    ServicesNews news,
  ) => AppNoticeLine(
    icon: AppIcon(news is StoppedNews ? AppIcons.warning : AppIcons.link),
    tone: news is StoppedNews ? AppNoticeTone.warning : AppNoticeTone.info,
    text: _title(texts, news),
    // One line does not say what would happen, the page does.
    onPressed: () => switch (news) {
      DeadChatsNews(:final service) => unawaited(openService(context, service)),
      _ => _lead(context, ref, news),
    },
  );

  Widget _card(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations texts,
    ServicesNews news,
  ) {
    final services = ref.read(servicesProvider.notifier);
    final signedOut = ref.read(signedOutChatsProvider.notifier);
    return AppNotice(
      icon: AppIcon(news is StoppedNews ? AppIcons.warning : AppIcons.link),
      tone: news is StoppedNews ? AppNoticeTone.warning : AppNoticeTone.info,
      isNews: news is SignedOutNews || news is UnreadableNews,
      title: _title(texts, news),
      text: switch (news) {
        StoppedNews() => texts.servicesStopText,
        SignedOutNews(service: SignedOutService(:final account?)) =>
          texts.servicesOutAccount(foreignName(account)),
        SignedOutNews() => texts.servicesOutText,
        UnreadableNews() => texts.servicesUnreadableText,
        DeadChatsNews(:final count) => texts.serviceDeadText(count),
        QuestionNews(services: [_]) => texts.servicesAskOneText,
        QuestionNews(services: final found) => texts.servicesAskManyText(
          texts.serviceNames(found.map((one) => one.name)),
        ),
      },
      actions: [
        AppButton(
          label: switch (news) {
            StoppedNews() => texts.servicesStopOpen,
            SignedOutNews(:final service)
                when serviceToSignIn(ref.watch(servicesProvider), service.id) !=
                    null =>
              texts.serviceSignInAgain,
            SignedOutNews() || UnreadableNews() => texts.servicesOutOpen,
            DeadChatsNews() => texts.serviceDeadHideShort,
            QuestionNews() => texts.servicesShow,
          },
          onPressed: () => _lead(context, ref, news),
        ),
        if (news case SignedOutNews(:final service))
          AppButton(
            label: texts.issueSeen,
            onPressed: () => services.dismiss(service),
          ),
        if (news case DeadChatsNews(:final service))
          AppButton(
            label: texts.identityLater,
            onPressed: () => signedOut.answered(service.id),
          ),
        if (news case UnreadableNews(:final service))
          AppButton(
            label: texts.issueSeen,
            onPressed: () => services.dismissUnreadable(service),
          ),
        if (news case QuestionNews(services: final found))
          AppButton(
            label: texts.identityLater,
            onPressed: () => services.answered(found),
          ),
      ],
    );
  }
}
