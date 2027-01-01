// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:ui' as ui;

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/avatars.dart';
import 'mail_providers.dart';
import 'mail_texts.dart';
import 'sender_logos.dart';

/// The logo or the letters of whoever a conversation by mail is with, and the
/// sign for mail.
class MailAvatar extends ConsumerStatefulWidget {
  const MailAvatar(
    this.talk, {
    super.key,
    this.size = 40,
    this.isEnd = false,
    this.isInList = false,
  });

  final MailTalk talk;
  final double size;
  final bool isEnd;

  /// Whoever is seen in the list gets a logo. Nowhere else one is asked for, so
  /// that no website learns when a mail is opened.
  final bool isInList;

  @override
  ConsumerState<MailAvatar> createState() => _MailAvatarState();
}

class _MailAvatarState extends ConsumerState<MailAvatar> {
  ui.Image? _picture;

  /// What [_picture] is, or what is on its way.
  SenderLogo? _logo;
  bool _isComing = false;
  bool _fadesIn = false;

  /// Until the row has been there for a moment: nobody has seen those that fly
  /// past.
  Timer? _seen;
  String? _wanted;

  @override
  void initState() {
    super.initState();
    _look();
  }

  @override
  void didUpdateWidget(MailAvatar old) {
    super.didUpdateWidget(old);
    if (old.talk.id != widget.talk.id) _forget();
    _look();
  }

  @override
  void dispose() {
    _forget();
    super.dispose();
  }

  void _forget() {
    _seen?.cancel();
    _seen = null;
    _picture?.dispose();
    _picture = null;
    _logo = _wanted = null;
    _isComing = _fadesIn = false;
  }

  void _look() {
    final logo = widget.talk.logo;
    final store = ref.read(logoStoreProvider);
    if (logo == null || store == null || !ref.read(senderLogosProvider)) {
      return _forget();
    }
    _want(logo);
    if (logo == _logo) return;
    final hadLetters = _logo != null && _picture == null && !_isComing;
    _logo = logo;
    if (logo.loaded == null) {
      _picture?.dispose();
      _picture = null;
      _isComing = false;
      return;
    }
    if (store.isKnown(logo)) return _show(store, fadesIn: false);
    // The one from before stays until the new one is here.
    _isComing = !hadLetters && _picture == null;
    final fadesIn = hadLetters;
    unawaited(
      store.open(widget.talk).then((_) {
        if (!mounted || _logo != logo) return;
        setState(() => _show(store, fadesIn: fadesIn));
      }),
    );
  }

  void _show(LogoStore store, {required bool fadesIn}) {
    _picture?.dispose();
    _picture = store.find(_logo!);
    _isComing = false;
    _fadesIn = fadesIn;
  }

  void _want(SenderLogo logo) {
    if (!widget.isInList || _wanted == logo.domain) return;
    _wanted = logo.domain;
    _seen?.cancel();
    _seen = Timer(AppDurations.joined, () {
      ref.read(mailDeskProvider)?.wantLogo(widget.talk);
    });
  }

  @override
  Widget build(BuildContext context) {
    ref
      ..listen(senderLogosProvider, (_, _) => setState(_look))
      ..listen(logoStoreProvider, (_, _) {
        _forget();
        setState(_look);
      });
    final MailAvatar(:talk, :size, :isEnd) = widget;
    if (talk.entry?.pictureId case final picture?) {
      return PictureAvatar(
        id: talk.address.toLowerCase(),
        name: talk.entry!.name,
        service: ServiceLook.mail,
        pictureId: picture,
        chatId: null,
        size: size,
        isEnd: isEnd,
      );
    }
    return AppAvatar(
      id: talk.address.isEmpty ? talk.kind.name : talk.address.toLowerCase(),
      name: (talk.shownName ?? '').trim().isEmpty
          ? readableAddress(talk.address)
          : talk.shownName!,
      service: ServiceLook.mail,
      picture: _picture,
      isLogo: _picture != null,
      isComing: _isComing,
      fadesIn: _fadesIn,
      size: size,
      isEnd: isEnd,
      isSeveral: talk.addresses.length > 1 && !isEnd,
      icon: switch (talk.kind) {
        ConversationKind.person => null,
        ConversationKind.list => AppIcons.group,
        ConversationKind.self => AppIcons.edit,
        ConversationKind.unclear => AppIcons.warning,
      },
    );
  }
}
