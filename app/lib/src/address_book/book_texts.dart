// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_bridges/app_bridges.dart' show readableNumber;
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';

import '../../l10n/generated/app_localizations.dart';
import '../mail/mail_texts.dart' show shownAddress;
import '../shared/avatars.dart';
import '../shared/chat_names.dart';
import '../shared/failure_text.dart';

extension BookTexts on AppLocalizations {
  /// A number as [Chat.number] has it, for a person.
  String bookNumber(String number) =>
      foreignName(readableNumber(number.replaceFirst('+', '')) ?? number);

  /// What the service calls somebody whom the address book calls otherwise. Null
  /// where both say the same, or the service nothing.
  String? nameThere(Chat chat) {
    final entry = chat.entry;
    final said = chat.serviceName.isNotEmpty
        ? chat.serviceName
        : chat.shownPeople.firstOrNull;
    return entry == null ||
            said == null ||
            comparableName(said) == comparableName(entry.name)
        ? null
        : contactsNameThere(foreignName(said));
  }

  /// What tells an entry from another of the same name.
  String entryDetails(BookEntry entry) => [
    ...entry.numbers.map(bookNumber),
    ...entry.addresses.map(shownAddress),
  ].take(4).join('\n');
}

/// The picture of an entry, or its letters.
class EntryAvatar extends StatelessWidget {
  const EntryAvatar(this.entry, {super.key, this.size = 32});

  final BookEntry entry;
  final double size;

  @override
  Widget build(BuildContext context) => entry.pictureId == null
      ? AppAvatar(id: entry.id, name: entry.name, size: size)
      : PictureAvatar(
          id: entry.id,
          name: entry.name,
          pictureId: entry.pictureId,
          chatId: null,
          size: size,
        );
}
