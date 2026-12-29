// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/chat_settings_controller.dart';
import '../services/service_start.dart';
import '../shared/avatars.dart';
import '../shared/chat_texts.dart';
import 'people_finder.dart';

/// Chooses several people. Nothing happens to them before the page is
/// confirmed; until then each can be taken out again.
class PeopleChooser extends StatelessWidget {
  const PeopleChooser({
    super.key,
    required this.people,
    required this.onChanged,
    this.search = '',
    this.onSearch,
    this.noteOf,
    this.canChoose,
    this.onService,
    this.isAsked,
  });

  /// Who is chosen, by their ID, in the order they were chosen.
  final Map<String, Person> people;
  final ValueChanged<Map<String, Person>> onChanged;
  final String search;
  final ValueChanged<String>? onSearch;
  final String? Function(String userId)? noteOf;
  final bool Function(String userId)? canChoose;
  final ValueChanged<WishTask>? onService;
  final bool Function(StartPlace place)? isAsked;

  @override
  Widget build(BuildContext context) {
    final texts = AppLocalizations.of(context);
    final namesakes = namesakesAmong(people.values);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (people.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final person in people.values)
                  AppPersonChip(
                    key: ValueKey(person.id),
                    avatar: PersonAvatar(person, chatId: null, size: 26),
                    name:
                        namesakes.contains(person.id) ||
                            person.shownName.isEmpty
                        ? texts.person(person)
                        : person.shownName,
                    removeLabel: texts.groupRemovePerson(texts.person(person)),
                    onRemove: () => onChanged({...people}..remove(person.id)),
                  ),
              ],
            ),
          ),
        PeopleFinder(
          label: texts.groupPeople,
          hint: texts.finderHintPeople,
          initial: search,
          onChanged: onSearch ?? (_) {},
          noteOf: noteOf,
          isChosen: people.containsKey,
          canPress: canChoose,
          onService: onService,
          isAsked: isAsked,
          onPerson: (person) => onChanged(
            people.containsKey(person.id)
                ? ({...people}..remove(person.id))
                : {...people, person.id: person},
          ),
        ),
      ],
    );
  }
}
