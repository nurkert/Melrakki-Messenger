// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:ui' as ui;

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/generated/app_localizations.dart';
import '../chats/used_ways.dart';
import '../media/avatar_store.dart';
import 'chat_names.dart';
import 'chat_texts.dart';
import 'matrix_sign.dart';

/// The picture of a chat in every list and title.
class ChatAvatar extends ConsumerWidget {
  const ChatAvatar({
    super.key,
    required this.chat,
    this.id = '',
    this.size = 40,
    this.isEnd = false,
    this.showsServices = true,
  });

  final Chat? chat;

  /// If the chat is not in the list yet.
  final String id;
  final double size;

  /// See [AppAvatar.isEnd].
  final bool isEnd;

  /// Not where it stands for the person alone, such as beside what they read.
  final bool showsServices;

  /// The name without the marks around each part, which are no initials.
  static String _letters(String name) =>
      name.replaceAll(RegExp('[\u2068\u2069]'), '');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!showsServices) return _picture(context, const []);
    final ways = chat?.joined ?? const [];
    final hasMail = chat?.mails.isNotEmpty ?? false;
    if (ways.length > 1) ref.watch(usedWaysProvider);
    final signs = [
      if (ways.length > 1)
        // The one that is used most lies on top.
        for (final way in ref.read(usedWaysProvider.notifier).sorted(ways))
          _lookOf(way)
      else if (chat case final chat?
          when hasMail ||
              chat.bridge != null ||
              ref.watch(showsMatrixSignProvider))
        _lookOf(chat),
      if (hasMail) ServiceLook.mail,
    ];
    return _picture(context, signs);
  }

  static ServiceLook _lookOf(Chat chat) => switch (chat.bridge) {
    null => ServiceLook.matrix,
    final bridge => ServiceLook.named(bridge.service),
  };

  Widget _picture(BuildContext context, List<ServiceLook> signs) =>
      PictureAvatar(
        // The colour somebody has everywhere else too.
        id:
            // Of somebody with several chats the same, whoever wrote last.
            chat?.joined
                .map((way) => way.personId)
                .nonNulls
                .fold<String?>(
                  null,
                  (a, b) => a == null || b.compareTo(a) < 0 ? b : a,
                ) ??
            chat?.personId ??
            chat?.id ??
            id,
        name: _letters(AppLocalizations.of(context).chatName(chat)),
        service: signs.firstOrNull,
        others: signs.skip(1).toList(),
        pictureId: chat?.pictureId,
        chatId: chat?.id,
        size: size,
        isEnd: isEnd,
        icon: switch (chat) {
          null => null,
          Chat(looksDirect: false) => AppIcons.group,
          final chat when chat.shownName.isNotEmpty => null,
          final chat => _iconOf(chat.shownPeople.firstOrNull ?? ''),
        },
      );
}

/// Whoever has no name, or only a number, has no letters.
AppIconData? _iconOf(String name) =>
    name.isEmpty || isNumberLike(name) ? AppIcons.person : null;

/// The picture of somebody. [chatId] is the chat in which they are shown, null
/// outside of all.
class PersonAvatar extends StatelessWidget {
  const PersonAvatar(
    this.person, {
    super.key,
    required this.chatId,
    this.size = 40,
  });

  final Person person;
  final String? chatId;
  final double size;

  @override
  Widget build(BuildContext context) => person.pictureId == null
      // Nothing can come, so nobody has to wait for it. A long
      // list has many of them.
      ? AppAvatar(
          id: person.id,
          name: person.shownName,
          icon: _iconOf(person.shownName),
          size: size,
        )
      : PictureAvatar(
          id: person.id,
          name: person.shownName,
          icon: _iconOf(person.shownName),
          pictureId: person.pictureId,
          chatId: chatId,
          size: size,
        );
}

/// An [AppAvatar] that gets its picture by itself, as long as it is on the
/// screen. Until then, and without one, it shows letters or an icon.
class PictureAvatar extends ConsumerStatefulWidget {
  const PictureAvatar({
    super.key,
    required this.id,
    required this.name,
    required this.pictureId,
    required this.chatId,
    this.icon,
    this.service,
    this.others = const [],
    this.label,
    this.size = 40,
    this.isEnd = false,
    this.quiet = 0,
  });

  /// Decides the colour.
  final String id;
  final String name;
  final String? pictureId;
  final String? chatId;
  final AppIconData? icon;
  final ServiceLook? service;

  /// See [AppAvatar.others].
  final List<ServiceLook> others;

  /// Where no name stands beside it.
  final String? label;
  final double size;

  /// See [AppAvatar.isEnd].
  final bool isEnd;

  /// See [AppAvatar.quiet].
  final double quiet;

  @override
  ConsumerState<PictureAvatar> createState() => _PictureAvatarState();
}

class _PictureAvatarState extends ConsumerState<PictureAvatar> {
  AvatarStore? _store;
  ui.Image? _picture;
  bool _fadesIn = false;

  /// What is shown or on its way, or null without a picture.
  (String, int)? _name;
  AvatarRequest? _request;
  bool _isWaiting = false;

  /// Of a page that builds all of its rows at once: this one is far below, and
  /// is asked for when somebody comes near.
  ScrollPosition? _watched;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _look();
  }

  @override
  void didUpdateWidget(PictureAvatar old) {
    super.didUpdateWidget(old);
    // Somebody else has taken the place in a list that has no keys.
    if (old.id != widget.id) _forget();
    _look();
  }

  @override
  void dispose() {
    _forget();
    super.dispose();
  }

  void _forget() {
    _watched?.removeListener(_onScroll);
    _watched = null;
    _request?.cancel();
    _request = null;
    _picture?.dispose();
    _picture = null;
    _name = null;
    _fadesIn = false;
  }

  void _look() {
    final store = ref.read(avatarStoreProvider);
    if (!identical(store, _store)) {
      _forget();
      _store = store;
    }
    final id = widget.pictureId;
    if (id == null) return _forget();
    final side = AvatarStore.sideFor(
      widget.size,
      MediaQuery.devicePixelRatioOf(context),
    );
    final name = (id, side);
    if (name == _name) return;
    _request?.cancel();
    _request = null;
    _name = name;
    if (store.find(id, side) case final picture?) {
      _picture?.dispose();
      _picture = picture;
      _fadesIn = false;
      return;
    }
    // The one from before stays until the new one is here.
    _open();
  }

  /// Not while the list flies past: nobody could see it, and each would cost a
  /// part of the frame.
  void _open() {
    if (_isWaiting) return;
    if (Scrollable.recommendDeferredLoadingForContext(context)) {
      _isWaiting = true;
      SchedulerBinding.instance.scheduleFrameCallback((_) {
        scheduleMicrotask(() {
          _isWaiting = false;
          if (mounted && _name != null && _request == null) _open();
        });
      });
      return;
    }
    final name = _name!;
    if (!_store!.isNear(name.$1, name.$2)) {
      _isWaiting = true;
      // Where it stands is known after the frame.
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _isWaiting = false;
        if (!mounted || _name == null || _request != null) return;
        final position = Scrollable.maybeOf(context)?.position;
        if (position == null || _isInReach()) return _ask(_name!);
        _watched?.removeListener(_onScroll);
        _watched = position..addListener(_onScroll);
      });
      return;
    }
    _ask(name);
  }

  void _onScroll() {
    if (!_isInReach()) return;
    _watched?.removeListener(_onScroll);
    _watched = null;
    if (_name != null && _request == null) _open();
  }

  /// Not further away than half a screen.
  bool _isInReach() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return false;
    final height = MediaQuery.sizeOf(context).height;
    final top = box.localToGlobal(Offset.zero).dy;
    return top < height * 1.5 && top + box.size.height > -height / 2;
  }

  void _ask((String, int) name) {
    _request = _store!.open(
      name.$1,
      name.$2,
      chatId: widget.chatId,
      onDone: (picture, {required isNew}) {
        setState(() {
          if (picture == null) return;
          _fadesIn = isNew && _picture == null;
          _picture?.dispose();
          _picture = picture;
        });
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    // The next account has other pictures.
    ref.listen(avatarStoreProvider, (_, _) => setState(_look));
    final name = _name;
    return AppAvatar(
      id: widget.id,
      name: widget.name,
      picture: _picture,
      isComing:
          _picture == null &&
          name != null &&
          (_store?.isNear(name.$1, name.$2) ?? false),
      fadesIn: _fadesIn,
      icon: widget.icon,
      service: widget.service,
      others: widget.others,
      label: widget.label,
      size: widget.size,
      isEnd: widget.isEnd,
      quiet: widget.quiet,
    );
  }
}
