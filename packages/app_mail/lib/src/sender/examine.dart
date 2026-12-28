// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:app_mail_native/app_mail_native.dart';

import '../content/content_limits.dart';
import '../content/file_names.dart' show hidesSomething;
import '../content/head_reader.dart';
import '../content/mail_head.dart';
import '../store/mail_values.dart';
import 'provider_word.dart';
import 'sender_limits.dart';

/// What the bytes of a mail say about who sent it.
sealed class Finding {
  const Finding();
}

final class Found extends Finding {
  const Found(
    this.result,
    this.reasons, {
    this.basis,
    this.domain,
    this.covered = const {},
    this.isForNow = false,
  });

  final VerdictResult result;

  /// The most important one first.
  final List<VerdictReason> reasons;
  final VerdictBasis? basis;
  final String? domain;
  final Set<String> covered;

  /// Something was missing that can come: it is worth another look.
  final bool isForNow;
}

/// The name server has to be asked for these. Nobody else could say more.
final class NeedsKeys extends Finding {
  const NeedsKeys(this.names);

  final Set<String> names;
}

/// Only the headers are here, and the signature covers the text as well.
final class NeedsWhole extends Finding {
  const NeedsWhole();
}

/// Works out who sent a mail. Asks nobody: [keys] are the answers of name servers
/// by the names of the keys.
///
/// [raw] is the whole mail, or with [isWhole] false at least its headers.
/// Runs until it is done, so it belongs on an isolate of its own.
///
/// The rules, in this order:
///
/// 1. One clear sender at a domain that belongs to somebody, in a mail that every
///    program reads the same. Otherwise nothing can confirm it.
/// 2. The topmost `Authentication-Results`, if its server is trusted and it
///    stands where that server writes it. What it says counts for more than a
///    check of our own, because a name server can lie to this device.
/// 3. Without it, a DKIM signature of the domain in `From` or of one above it.
///
/// A signature counts only if it covers what the reader takes for the words of
/// the sender: `From`, the subject, the date, and how the text is to be read.
Finding examine(
  Uint8List raw, {
  required bool isWhole,
  List<TrustedServer> trusted = const [],
  Map<String, TxtAnswer> keys = const {},
}) {
  final mail = NativeMail(raw);
  try {
    return _Examination(mail, raw, isWhole, trusted, keys).run();
  } on NativeRefusal catch (refusal) {
    return _unverified([
      refusal.kind == RefusalKind.tooMuch
          ? VerdictReason.tooMuch
          : VerdictReason.oddStructure,
    ]);
  } finally {
    mail.free();
  }
}

Found _unverified(
  List<VerdictReason> reasons, {
  VerdictBasis? basis,
  String? domain,
  bool isForNow = false,
}) => Found(
  VerdictResult.unverified,
  reasons.isEmpty ? const [VerdictReason.noProof] : reasons,
  basis: basis,
  domain: domain,
  isForNow: isForNow,
);

/// Headers with a type, which may be there once as well.
const _types = {
  'content-type', 'content-transfer-encoding', 'content-disposition', //
};

/// How the names of headers are written. Some programs cut other characters off,
/// others take a line with one for the beginning of the text.
final _plainName = RegExp(r'^[!-9;-~]+$');

/// Left by mailing lists and by servers that pass a mail on.
final _passedOn = RegExp(
  r'^(list-(id|post|help|unsubscribe|archive|subscribe|owner)|mailing-list'
  r'|resent-.*|arc-.*|x-forwarded-.*|x-original-to|x-loop|x-mailman-.*)$',
);

final class _Examination {
  _Examination(this._mail, this._raw, this._isWhole, this._trusted, this._keys);

  final NativeMail _mail;
  final Uint8List _raw;
  final bool _isWhole;
  final List<TrustedServer> _trusted;
  final Map<String, TxtAnswer> _keys;

  late final MailHead _head;

  /// Of the sender, as networks write it, and the part that belongs to somebody.
  late final String _domain;
  late final String _owner;
  late final NativeSignatures _signatures = _mail.signatures(
    size: SenderLimits.mail,
    headers: ContentLimits.headers,
    keys: {
      for (final MapEntry(key: name, value: answer) in _keys.entries)
        if (answer.state == TxtState.found) name: answer.records,
    },
  );

  Finding run() {
    final structure = _structure(headOnly: true);
    _head = readHead(_raw, structure, '');
    // Whatever else is odd, somebody could have hung it on.
    final warnings = _head.warnings;
    final reasons = <VerdictReason>[
      if (_hidesInFrom) VerdictReason.hiddenCharacters,
      if (warnings.contains(MailWarning.addressInName))
        VerdictReason.addressInName,
    ];
    final sender = _head.sender;
    if (sender == null) {
      return _unverified([VerdictReason.noClearSender, ...reasons]);
    }
    final MailDomain(:ascii, :registrable, :unicode) = sender.domain;
    if (Looks.of(unicode ?? ascii!).isDisguised) {
      reasons.add(VerdictReason.disguisedDomain);
    }
    if (structure.hasNul ||
        structure.hasMixedLineEnds ||
        warnings.contains(MailWarning.repeatedHeader) ||
        warnings.contains(MailWarning.moreInHead) ||
        !_isWhole && !_hasWholeHead ||
        _types.any((name) => _named(name).length > 1) ||
        !_head.headers.every(_isNamedPlainly)) {
      return _unverified([VerdictReason.oddStructure, ...reasons]);
    }
    if (registrable == null) {
      return _unverified([VerdictReason.sharedDomain, ...reasons]);
    }
    _domain = ascii!;
    _owner = registrable;

    final found = _byProvider() ?? _bySignature();
    if (reasons.isEmpty) return found;
    // The domain can be right, and the mail made to be taken for another one. So
    // there is nothing to ask for: no answer could confirm it.
    if (found is! Found) return _unverified(reasons);
    return Found(
      found.result == VerdictResult.verified
          ? VerdictResult.unverified
          : found.result,
      [...reasons, ...found.reasons],
      basis: found.basis,
      domain: found.domain,
      covered: found.covered,
    );
  }

  /// Whether [_raw] goes on to the empty line behind the headers. Of very long
  /// ones only the beginning is stored, and nobody knows what follows.
  bool get _hasWholeHead {
    final end = latin1.decode(
      Uint8List.sublistView(_raw, max(0, _raw.length - 4)),
    );
    return end == '\r\n\r\n' || end.endsWith('\n\n');
  }

  NativeStructure _structure({required bool headOnly}) => _mail.structure(
    size: ContentLimits.mail,
    depth: ContentLimits.depth,
    parts: ContentLimits.parts,
    headers: ContentLimits.headers,
    headOnly: headOnly,
  );

  List<MailHeader> _named(String name) => [
    for (final header in _head.headers)
      if (header.name.trim().toLowerCase() == name) header,
  ];

  /// Whether every program reads the same name. The length counts as well, because
  /// decoding drops a mark at the front in silence.
  bool _isNamedPlainly(MailHeader header) =>
      _plainName.hasMatch(header.name) &&
      header.bytesIn(_raw).length - header.valueIn(_raw).length ==
          header.name.length + 1;

  /// Only what the sender has written and signed says something about him. In a
  /// subject such characters come from honest programs, as soft hyphens or signs
  /// for the direction of a line.
  bool get _hidesInFrom => _named('from').any((header) {
    final value = header.valueIn(_raw);
    const most = ContentLimits.peopleField;
    return hidesSomething(
      MailField(
        value.length > most ? Uint8List.sublistView(value, 0, most) : value,
      ).text(),
    );
  });

  /// The place of the trusted word among the headers.
  int? _wordAt;

  /// Whether somebody on the way has left a trace. What stands above the word of
  /// the provider, or above the first `Received`, is from the provider itself:
  /// many seal each mail when they take it, or note for whom it came. Where that
  /// place is not known, one seal alone says nothing.
  late final bool _wasPassedOn = _tracesOfOthers();

  bool _tracesOfOthers() {
    final names = [
      for (final header in _head.headers) header.name.trim().toLowerCase(),
    ];
    final word = _wordAt;
    for (
      var i = (word ?? names.indexOf('received')) + 1;
      i < names.length;
      i++
    ) {
      if (!_passedOn.hasMatch(names[i])) continue;
      if (word != null || !names[i].startsWith('arc-')) return true;
      final value = latin1.decode(_head.headers[i].valueIn(_raw));
      if (!_firstSeal.hasMatch(value)) return true;
    }
    return false;
  }

  static final _firstSeal = RegExp(r'^\s*i\s*=\s*1\s*(;|$)');

  // What the provider says

  /// The word of the trusted server, or null.
  ProviderWord? _word() {
    if (_trusted.isEmpty) return null;
    var above = 0;
    ProviderWord? word;
    for (final (i, header) in _head.headers.indexed) {
      switch (header.name.trim().toLowerCase()) {
        case 'received':
          if (word == null) above++;
        case 'authentication-results':
          final read = ProviderWord.read(header.valueIn(_raw));
          if (word == null) {
            final isTrusted =
                read != null &&
                _trusted.any(
                  (server) =>
                      server.name.toLowerCase() == read.server &&
                      above <= server.receivedAbove,
                );
            if (!isTrusted) return null;
            word = read;
            _wordAt = i;
          } else if (read != null && read.server == word.server) {
            // The server lets others use its name, or has asked itself twice.
            return null;
          }
      }
    }
    return word;
  }

  /// Null if it says nothing that would do.
  Finding? _byProvider() {
    final word = _word();
    if (word == null) return null;
    final dmarc = [...word.of('dmarc')];
    final dkim = [...word.of('dkim')];
    // Twice is not what a server means, but what somebody has slipped in.
    if (dmarc.length > 1) return null;

    if (dmarc.firstOrNull case final said? when said.result == 'fail') {
      return _denied(said);
    }
    if (dmarc.firstOrNull case final said?
        when said.result == 'pass' &&
            _domainIn(said.properties['header.from']) == _domain) {
      final server = _handedInBy(word);
      final isByServer = _ownerOf(server) == _owner;
      final hasSaid = word.of('spf').isNotEmpty;
      // Whether one of the signatures was good for certain.
      final isSigned =
          hasSaid && !isByServer ||
          dkim.any(
            (one) => one.result == 'pass' && _ownerOf(_signerIn(one)) == _owner,
          );
      // Then nobody was in between who could have changed what no signature
      // covers.
      if (server != null && _standsForSender(server)) {
        return Found(
          VerdictResult.verified,
          const [],
          basis: VerdictBasis.providerHeader,
          domain: _domain,
          covered: isSigned ? _coveredAnyway() : const {},
        );
      }
      return _confirmed(
        _ofOwner,
        // DMARC takes any server of the same owner.
        isEnough: isByServer || !hasSaid,
        isSigned: isSigned,
      );
    }
    final passed = {
      for (final one in dkim)
        if (one.result == 'pass') _signerIn(one),
    };
    if (passed.any((domain) => domain != null && _standsForSender(domain))) {
      return _confirmed(
        [
          for (final one in _signatures.signatures)
            if (_standsForSender(one.domain)) one,
        ],
        isEnough: false,
        isSigned: true,
      );
    }
    // It has looked, and a second look could only be fooled more easily.
    final hasLooked = dkim.any((one) => one.result != 'temperror');
    if (!hasLooked) return null;
    return _unverified(
      [
        if (passed.isNotEmpty)
          VerdictReason.otherDomain
        else if (dkim.any((one) => one.result == 'fail')) ...[
          if (_wasPassedOn) VerdictReason.passedOn,
          VerdictReason.changed,
        ],
      ],
      basis: VerdictBasis.providerHeader,
      domain: passed.nonNulls.firstOrNull,
    );
  }

  static String? _signerIn(MethodResult dkim) =>
      _domainIn(dkim.properties['header.d'] ?? dkim.properties['header.i']);

  /// "Failed" is an accusation, and whoever passes on a mail breaks what proves
  /// it. So it needs three things: the provider says no, the domain in `From`
  /// asks to refuse such mails, and nothing in the mail shows how an honest one
  /// could have come to this.
  Found _denied(MethodResult dmarc) {
    final said = _domainIn(dmarc.properties['header.from']);
    final isExcused =
        _wasPassedOn ||
        _named('dkim-signature').isNotEmpty &&
            (_signatures.unreadable > 0 || _ofOwner.isNotEmpty);
    return Found(
      said == _domain && _asksToRefuse(dmarc) && !isExcused
          ? VerdictResult.failed
          : VerdictResult.unverified,
      [VerdictReason.providerDenies, if (_wasPassedOn) VerdictReason.passedOn],
      basis: VerdictBasis.providerHeader,
    );
  }

  /// Servers write the wish of the domain in different ways, most in a comment.
  static bool _asksToRefuse(MethodResult dmarc) {
    const refuse = {'reject', 'quarantine'};
    final written = RegExp(
      r'\b(?:p|policy)=(reject|quarantine)\b',
      caseSensitive: false,
    );
    return refuse.contains(
          dmarc.properties['policy.published-domain-policy']?.toLowerCase(),
        ) ||
        dmarc.comments.any(written.hasMatch);
  }

  /// The domain whose own server has handed the mail in, by SPF. Null if nobody
  /// can say.
  String? _handedInBy(ProviderWord word) {
    final checks = [
      for (final one in word.of('spf'))
        if (one.properties['smtp.mailfrom'] case final from?) (one, from),
    ];
    return switch (checks) {
      [(final spf, final from)] when spf.result == 'pass' => _domainIn(from),
      _ => null,
    };
  }

  /// The provider has confirmed the domain by a signature, but does not say what
  /// that covers. Somebody else can have sent the mail once more with another
  /// subject. As nobody knows which of [signatures] was good, all have to do.
  /// Without any the provider can only have gone by the server that handed it in,
  /// and that [isEnough] if it does not say something else about it.
  Finding _confirmed(
    List<NativeSignature> signatures, {
    required bool isEnough,
    required bool isSigned,
  }) {
    const basis = VerdictBasis.providerHeader;
    if (_named('dkim-signature').isEmpty ||
        signatures.isEmpty && _signatures.unreadable == 0) {
      return isEnough
          ? Found(
              VerdictResult.verified,
              const [],
              basis: basis,
              domain: _domain,
            )
          : _unverified([VerdictReason.noProof], basis: basis);
    }
    if (!_isWhole) return const NeedsWhole();
    final reasons = {
      if (!_signatures.isReadAlike || _signatures.isOdd)
        VerdictReason.oddStructure,
      if (_signatures.unreadable > 0) VerdictReason.badSignature,
      for (final one in signatures) ...{
        if (one.state == SignatureState.changed) VerdictReason.changed,
        if (one.state == SignatureState.unreadable) VerdictReason.badSignature,
        // Too short to prove anything, whatever the provider makes of it.
        if (one.state == SignatureState.badKey) VerdictReason.badKey,
        ?_gapOf(one),
      },
    };
    if (reasons.isNotEmpty) {
      return _unverified([...reasons], basis: basis, domain: _domain);
    }
    return Found(
      VerdictResult.verified,
      const [],
      basis: basis,
      domain: _domain,
      covered: isSigned ? _coveredByAll(signatures) : const {},
    );
  }

  /// The signatures of the sender's organisation. DMARC takes any of them.
  late final List<NativeSignature> _ofOwner = [
    for (final one in _signatures.signatures)
      if (_ownerOf(one.domain) == _owner) one,
  ];

  static Set<String> _coveredByAll(List<NativeSignature> signatures) =>
      signatures
          .map((one) => one.covered.toSet())
          .reduce((a, b) => a.intersection(b));

  /// The same for a mail that is confirmed without it: nothing if it cannot be
  /// told.
  Set<String> _coveredAnyway() {
    if (!_isWhole || _named('dkim-signature').isEmpty) return const {};
    try {
      return _ofOwner.isEmpty ||
              _signatures.unreadable > 0 ||
              !_signatures.isReadAlike ||
              _ofOwner.any((one) => one.state == SignatureState.changed)
          ? const {}
          : _coveredByAll(_ofOwner);
    } on NativeRefusal {
      return const {};
    }
  }

  // What the signatures say

  Finding _bySignature() {
    if (_named('dkim-signature').isEmpty) {
      return _unverified([VerdictReason.noProof]);
    }
    final own = [
      for (final one in _signatures.signatures)
        if (_standsForSender(one.domain)) one,
    ];
    if (own.isEmpty) {
      return _unverified([
        if (_signatures.signatures.isNotEmpty)
          VerdictReason.otherDomain
        else
          VerdictReason.badSignature,
      ], domain: nameOf(_signatures.signatures.firstOrNull?.domain));
    }
    // Everything up to here can be seen by the headers alone.
    if (!_isWhole) return const NeedsWhole();
    if (!_signatures.isReadAlike || _signatures.isOdd) {
      return _unverified([VerdictReason.oddStructure]);
    }
    final reasons = <VerdictReason>{};
    final asked = <String>{};
    for (final one in own) {
      final gap = _gapOf(one);
      if (one.state == SignatureState.good && gap == null) {
        return Found(
          VerdictResult.verified,
          const [],
          basis: VerdictBasis.ownCheck,
          domain: one.domain,
          covered: one.covered.toSet(),
        );
      }
      if (one.state == SignatureState.needsKey && gap == null) {
        switch (_keys[one.keyName]?.state) {
          case null when !isTxtName(one.keyName):
            reasons.add(VerdictReason.badSignature);
          case null:
            asked.add(one.keyName);
          case TxtState.none:
            reasons.add(VerdictReason.noKey);
          case TxtState.noAnswer:
            reasons.add(VerdictReason.noAnswer);
          // It was handed in, and the library did not find it.
          case TxtState.found:
            reasons.add(VerdictReason.badKey);
        }
        continue;
      }
      reasons.addAll([
        ...switch (one.state) {
          SignatureState.changed => [
            if (_wasPassedOn) VerdictReason.passedOn,
            VerdictReason.changed,
          ],
          SignatureState.expired => [VerdictReason.expired],
          SignatureState.badKey => [VerdictReason.badKey],
          SignatureState.unreadable => [VerdictReason.badSignature],
          SignatureState.good || SignatureState.needsKey => const [],
        },
        ?gap,
      ]);
    }
    final room = SenderLimits.keys - _keys.length;
    if (asked.isNotEmpty && room > 0) return NeedsKeys({...asked.take(room)});
    if (asked.isNotEmpty) reasons.add(VerdictReason.tooMuch);
    // After these two the answer can still change. Some networks say "none" for
    // whatever they do not know.
    final isSilent = reasons.remove(VerdictReason.noAnswer);
    return _unverified([
      if (isSilent) VerdictReason.noAnswer,
      ...reasons,
    ], isForNow: isSilent || reasons.contains(VerdictReason.noKey));
  }

  /// Whether [signer] can speak for the sender: it is the same domain, or one
  /// above it that belongs to the same owner.
  ///
  /// DMARC also takes one below or beside it, unless the domain forbids that. We
  /// would have to ask for that wish, so we do not take it: `pages.example.org`
  /// can be in other hands than `example.org`.
  bool _standsForSender(String signer) =>
      signer == _domain ||
      _domain.endsWith('.$signer') &&
          (signer == _owner || signer.endsWith('.$_owner'));

  /// What of the words of the sender is open in a signature, or null.
  VerdictReason? _gapOf(NativeSignature one) {
    if (one.open.any(const {'from', 'subject', 'date'}.contains)) {
      return VerdictReason.openHeaders;
    }
    return one.open.any(_types.contains) && !_isBuiltPlainly
        ? VerdictReason.openContent
        : null;
  }

  /// Some large providers do not sign `Content-Type`. Whoever sends such a mail
  /// once more can make another border of it, so that only words are shown that
  /// the sender has quoted. The text itself is signed. So it is enough if it can
  /// be read in one way only:
  ///
  /// - as plain text, of which nothing is left out, or
  /// - as plain text and HTML that say the same, where the text begins and ends
  ///   with the border, so that it cannot be another one, and nothing is a file.
  late final bool _isBuiltPlainly = _looksPlain();

  bool _looksPlain() {
    if (_named('content-disposition').isNotEmpty) return false;
    final parts = _structure(headOnly: false).parts;
    final top = parts.first;
    if (top.type.repeated.isNotEmpty || top.typeCount > 1) return false;
    final type = '${top.type.type}/${top.type.subtype}';
    if (parts.length == 1) {
      const charsets = {
        '', 'us-ascii', 'utf-8', 'iso-8859-1', 'iso-8859-15', 'windows-1252', //
      };
      return top.kind == NativePartKind.text &&
          {'/', 'text/plain'}.contains(type) &&
          top.hasKnownEncoding &&
          (top.encoding != 2 || _isAllBase64(top.start)) &&
          charsets.contains(
            top.type.parameters['charset']?.toLowerCase() ?? '',
          );
    }
    final border = top.type.parameters['boundary'] ?? '';
    if (type != 'multipart/alternative' || border.isEmpty) return false;
    if (parts.length != 3) return false;
    for (final (part, subtype) in [(parts[1], 'plain'), (parts[2], 'html')]) {
      if (part.parent != top.id ||
          part.type.type != 'text' ||
          part.type.subtype != subtype ||
          part.type.repeated.isNotEmpty ||
          part.type.parameters.containsKey('name') ||
          part.typeCount != 1 ||
          part.dispositionCount != 0 ||
          part.encodingCount > 1 ||
          !part.hasKnownEncoding ||
          part.faults.bits != 0) {
        return false;
      }
    }
    if (top.faults.bits != 0 || !top.hasKnownEncoding || top.encoding != 0) {
      return false;
    }
    final lines = latin1
        .decode(Uint8List.sublistView(_raw, top.start))
        .trimRight()
        .split('\n');
    return lines.first.trimRight() == '--$border' &&
        lines.last == '--$border--';
  }

  /// Whether the text from [start] on is base64 and nothing else. Decoders pass
  /// over what is none, so another text could be made to say something.
  bool _isAllBase64(int start) {
    final lines = latin1
        .decode(Uint8List.sublistView(_raw, start))
        .trimRight()
        .split('\n');
    final last = lines.removeLast();
    return _lastBase64.hasMatch(last) &&
        lines.every((line) => _base64.hasMatch(line.trimRight()));
  }

  static final _base64 = RegExp(r'^[A-Za-z0-9+/]{1,76}$');
  static final _lastBase64 = RegExp(r'^[A-Za-z0-9+/]{1,76}={0,2}$');

  // Names

  /// The domain of [value], which is one or an address, as networks write it.
  static String? _domainIn(String? value) {
    if (value == null) return null;
    final name = value.substring(value.lastIndexOf('@') + 1);
    return MailDomain.of(name).ascii;
  }

  static String? _ownerOf(String? domain) =>
      domain == null ? null : MailDomain.of(domain).registrable;
}

/// A domain that a sender has written, or null if it cannot be shown.
String? nameOf(String? domain) => domain == null || hidesSomething(domain)
    ? null
    : MailDomain.of(domain).ascii;
