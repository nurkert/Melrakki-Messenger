// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../address_book/address_book.dart';
import '../chats/session_providers.dart';
import 'mail_folders_dialog.dart';
import 'mail_providers.dart';
import 'mail_texts.dart';

/// Mails in spam that say they are from somebody whom the user knows, without
/// those of which he wants to hear no more.
final knownInSpamProvider = FutureProvider<List<KnownInSpam>>((ref) async {
  ref.watch(mailNowProvider);
  final closed = ref.watch(mailSpamClosedProvider);
  final book = ref.watch(addressBookProvider.select((state) => state?.book));
  try {
    final found = await ref
        .watch(mailDeskProvider)
        ?.knownInSpam(
          people: {
            for (final entry in book?.entries ?? const <BookEntry>[])
              ...entry.addresses,
          },
        );
    return [
      for (final one in found ?? const <KnownInSpam>[])
        if (MailSpamClosed.numberOf(one) > (closed[one.accountId] ?? 0)) one,
    ];
  } on MailException {
    return const [];
  }
});

/// For each account the last mail in spam whose note the user has closed. Later
/// ones have larger numbers, so one number is enough.
final mailSpamClosedProvider =
    NotifierProvider<MailSpamClosed, Map<String, int>>(MailSpamClosed.new);

final class MailSpamClosed extends Notifier<Map<String, int>> {
  static const _name = 'mail_spam_closed';

  static int numberOf(KnownInSpam one) => int.tryParse(one.mail.id) ?? 0;

  @override
  Map<String, int> build() {
    final text = ref.watch(localStoreProvider)[_name];
    if (text == null) return const {};
    try {
      return {
        for (final MapEntry(:key, :value)
            in (jsonDecode(text) as Map<String, Object?>).entries)
          if (value is int) key: value,
      };
    } on FormatException {
      return const {};
    }
  }

  void close(Iterable<KnownInSpam> seen) {
    final here = {
      for (final account in ref.read(mailNowProvider).accounts) account.id,
    };
    final next = {
      for (final MapEntry(:key, :value) in state.entries)
        if (here.contains(key)) key: value,
    };
    for (final one in seen) {
      final number = numberOf(one);
      if (number > (next[one.accountId] ?? 0)) next[one.accountId] = number;
    }
    ref.read(localStoreProvider)[_name] = jsonEncode(next);
    state = next;
  }
}

/// Above the list: a mail may have ended up in spam by mistake. It only says
/// what the mail claims.
class MailSpamNote extends ConsumerWidget {
  const MailSpamNote({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final known = ref.watch(knownInSpamProvider).value ?? const [];
    if (known.isEmpty) return const SizedBox();
    final texts = AppLocalizations.of(context);
    final first = known.first;
    final isOne = known.length == 1;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
      child: AppNoticeLine(
        icon: AppIcon(AppIcons.spam),
        text: isOne
            ? texts.mailSpamKnown(shownAddress(first.mail.from!.address))
            : texts.mailSpamKnownMany(known.length),
        onPressed: null,
        end: [
          AppTextLink(
            label: texts.mailSpamLook,
            onPressed: () => unawaited(
              openMailFolders(
                context,
                folderId: first.folderId,
                mailId: isOne ? first.mail.id : null,
              ),
            ),
          ),
          AppIconButton(
            icon: AppIcon(AppIcons.close, size: AppTextSizes.body),
            label: texts.close,
            touch: isTouchPlatform,
            onPressed: () =>
                ref.read(mailSpamClosedProvider.notifier).close(known),
          ),
        ],
      ),
    );
  }
}
