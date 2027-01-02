// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app/src/home/message_view.dart';
import 'package:app/src/mail/mail_item_view.dart';
import 'package:app/src/mail/mail_tile.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Where everything stands that somebody reads, by what it is and not by what
/// it says: a name or a picture may come later, but never move anything.
Map<String, Rect> placesIn(WidgetTester tester) {
  final counts = <String, int>{};
  final places = <String, Rect>{};
  void visit(Element element, String inside) {
    final kind = switch (element.widget) {
      AppConversationTile() => 'chat',
      AppPinnedTile() => 'chat at the top',
      MailTile() => 'conversation by mail',
      AppAvatar() => 'avatar',
      AppTitlePill() => 'title',
      AppBubble() => 'bubble',
      MessageView() => 'message',
      MailItemView() => 'mail',
      AppComposer() => 'composer',
      _ => null,
    };
    // Who has read a message comes later, and must not renumber the others.
    final name = kind == 'avatar' ? '$kind in $inside' : kind;
    var within = inside;
    if (name != null) {
      final box = element.renderObject;
      if (box is RenderBox && box.attached && box.hasSize) {
        final at = counts.update(name, (n) => n + 1, ifAbsent: () => 0);
        within = '$name $at';
        final place = box.localToGlobal(Offset.zero) & box.size;
        // As wide as its words, with nothing beside it that would move.
        places['$name $at'] = name == 'title'
            ? Rect.fromLTWH(place.left, place.top, 0, place.height)
            : place;
      }
    }
    element.visitChildElements((child) => visit(child, within));
  }

  WidgetsBinding.instance.rootElement!.visitChildElements(
    (child) => visit(child, 'the screen'),
  );
  return places;
}

/// Expects that nothing stands elsewhere than in [first], after every one of
/// the next frames.
Future<void> expectStill(
  WidgetTester tester,
  Map<String, Rect> first, {
  int frames = 40,
}) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 25));
    final now = placesIn(tester);
    for (final MapEntry(key: name, value: place) in first.entries) {
      expect(now[name], place, reason: '$name, frame $i');
    }
  }
}
