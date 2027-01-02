#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Checks the rules in AGENTS.md that a script can check. Standard library only."""
import html
import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PRODUCT_NAMES = re.compile(r"melrakki|omniko", re.I)
RAW_COLOR = re.compile(r"#[0-9a-fA-F]{3,8}\b|\b(?:rgba?|hsla?|oklch|oklab)\([^)]*\)")
# Files that tool/generate_brand.py writes; it checks them itself.
BRANDED = {
    "app/lib/src/brand.g.dart", "app/ios/Flutter/Brand.xcconfig", "app/macos/Runner/Configs/Brand.xcconfig",
    "app/linux/brand.cmake", "app/windows/runner/brand.h", "app/android/brand.properties",
    "app/assets/about/exception.txt", "app/assets/about/licence.txt", "app/assets/about/notes.json"}
# What an imprint looks like. The maintainer's address must never get into the repository, so the common
# German forms of a postal address or legal notice are refused. This is a net, not a guarantee: a street
# without a usual ending, such as "Am Hang 5", passes. Only plainly invented addresses are allowed.
ADDRESS = re.compile(
    r"\b(?:[A-ZÄÖÜ][\wäöüß-]*(?:stra(?:ß|ss)e|str\.|weg|allee|gasse|platz|ring|damm|ufer|chaussee)"
    r"|Stra(?:ß|ss)e|Str\.|Weg|Allee|Gasse|Platz|Ring|Damm|Ufer|Chaussee)\s+\d{1,4}\s?[a-z]?(?![\w.])"
    r"|\b(?:D-)?\d{5}[ \u00a0]+(?:[A-ZÄÖÜ][a-zäöüß]{2,}|[A-ZÄÖÜ]{3,}|St\.\s*[A-ZÄÖÜ])")
TAG = re.compile(r"</?[a-zA-Z][^<>]*>")
# Disguises that must be caught; checked on every run.
DISGUISED = ("Hauptstraße 5", "Hauptstra&szlig;e 5", "Hauptstraße&#32;5", "Hauptstraße <b>5</b>", "99999<br>Neustadt",
             "<span>99999</span> <span>Neustadt</span>", "99999&nbsp;Neustadt", "99999 St. Neustadt", "99999 NEUSTADT",
             '<p title="Hauptstraße 5">')
NOTICE = re.compile(r"Angaben\s+gemäß\s+§|Verantwortlich\s+(?:für\s+den\s+Inhalt|i\.\s?S\.\s?d\.)|§\s*\d+\s+(?:Abs\.\s*\d+\s+)?(?:TMG|DDG|MStV|RStV)", re.I)
# A parameter for the answered message, or for the thread of something that is sent. In "add" only a thread
# that can be missing: the other one is what the function is about.
OWN_TARGET = re.compile(r"\b([A-Z]\w*)(\??)\s+(replyTo|threadId)\b")
SENDS = re.compile(r"\w*[sS]end|_?(?:post|schedule)")
DART_TEXT = re.compile(r"//[^\n]*|/\*.*?\*/|\'\'\'.*?\'\'\'|\"\"\".*?\"\"\"|'(?:\\.|[^'\\\n])*'|\"(?:\\.|[^\"\\\n])*\"", re.S)
# What the rule must catch and must leave alone; checked on every run.
OWN_TARGETS = ("Future<void> send(String text, {String? replyTo});", "void add(String? replyTo, int at) {",
               "Function(String? replyTo) prepare;", "send(List<A> a, {\n  String? replyTo,\n})",
               "sendNew(A a, {int Function(int)? b, String? threadId})", "f({String replyTo = ''}) {",
               "add(A a, {String? threadId});", "post(String? threadId)", "schedule<T>(T a, [String? threadId])",
               "send(A a, {B b = const B(c(d())), String? threadId})", "sendPoll(A a, {EventId? replyTo})",
               "send(A a, {\n  // One of 1) and 2).\n  String? threadId})", "typedef A = ({String? replyTo, int at});",
               "f({required final String? replyTo})")
NO_OWN_TARGETS = ("final String? replyTo;", "SendTarget(replyTo: id)", "const Draft(this.text, {this.replyTo});",
                  "send(String a, {SendTarget target = SendTarget.main});\nfinal String? threadId;",
                  "Message message({MessageReference? replyTo, String? threadId})", "final String? replyTo = m.id;",
                  "f() {\n  final String? replyTo = g(a, b);", "send(() {\n  String? threadId = x(y);",
                  "if (row case {'r': final String? replyTo}) {}", "case A(:final String replyTo) =>",
                  "if (a case final String replyTo) {}", "for (final String replyTo in all) {}",
                  "openThread(String threadId)", "add(String threadId, int at)")
# Where the ID of somebody may be written out, or their name may be read as it came: the places that decide how
# people are called, and those that only pass it on to them. Everywhere else one of the seven services would show
# "whatsapp_lid-…" for a name. The whole ID stands as the "value:" of a technical line, which needs no exception.
WHOLE_ID = re.compile(r"(?<!value: )(?<!String )\b(?:foreignId|shortId)\(")
MAY_WRITE_IDS = {
    "app/lib/src/shared/failure_text.dart",  # where both are made
    "app/lib/src/shared/chat_texts.dart",  # personName, personAddress and the others
    "app/lib/src/shared/people_texts.dart", "app/lib/src/people/room_page.dart",  # addresses of chats
    "app/lib/src/people/requests.dart",  # _addressOf
    "app/lib/src/people/people_finder.dart",  # an ID that the user has typed
    "app/lib/src/people/chat_dialog.dart", "app/lib/src/home/new_chat_dialog.dart",  # addresses, "Technical"
    "app/lib/src/services/services_dialog.dart",  # the bot of a service, whose ID counts
    "app/lib/src/mail/mail_texts.dart",  # mail addresses
    "app/lib/src/identity/identity_texts.dart",  # devices
    "app/lib/src/home/account_dialog.dart", "app/lib/src/sign_in/sign_in_screen.dart"}  # the user
RAW_NAME = re.compile(r"\bdisplay_?name\b|\.localpart\b|\.senderName\b|\bcalcDisplayname\b|\bsenderFromMemoryOrFallback\b")
MAY_READ_NAMES = {
    "packages/app_matrix/lib/src/" + name + ".dart" for name in (
        "whose_name", "matrix_directory", "matrix_settings", "matrix_pictures", "chat_names", "room_people",
        "message_search", "matrix_bridges", "bridge_marks", "links", "matrix_account")
} | {"app/lib/src/chats/timeline_controller.dart"}  # compares names, and shows none
# Names of bridge programs and of services stand in the bridges package and its profiles, so that a new one needs no code.
BRIDGE_NAMES = re.compile(
    r"mautrix|beeper|fi\.mau|half-shot|whatsapp|telegram|instagram|linkedin|discord|signal(?=bot|go\b)", re.I)
MAY_NAME_BRIDGES = {
    "packages/app_ui/lib/src/people/service.dart",  # the looks, by the ID of the service
    "packages/app_matrix/lib/src/link_preview_event.dart"}  # an older form of previews in messages
INVENTED_IMPRINT = "site/tests/"
INVENTED = re.compile(r"Musterstraße \d+|12345 Musterstadt|Platz 42")  # the last one is a seat on a train
errors = []


def fail(path, line, message):
    errors.append(f"{path}:{line}: {message}" if line else f"{path}: {message}")


def line_of(text, pos):
    return text.count("\n", 0, pos) + 1


def tracked():
    out = subprocess.run(
        ["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard"],
        cwd=ROOT, check=True, capture_output=True, text=True).stdout
    return [f for f in out.split("\0") if f and (ROOT / f).is_file()]


def read(path):
    try:
        return (ROOT / path).read_text(encoding="utf-8")
    except UnicodeDecodeError:
        return None


# The devices on the website: small pictures such as a lake and a sledge on their screens, and how their bodies were rendered.
PICTURES = ("site/src/drawing/devices.mjs", "site/src/drawing/devices-style.mjs", "site/src/pictures/devices/encode.mjs")
# The sky, the snow and the lights of the website may be soft and glow, see "The fox" in DESIGN.md. Only these places, and
# two edges at which the screens of the devices scroll. Whatever else has a gradient is refused, also in the same files.
SCENE = "site/src/styles/home/"
SOFT = {"country.css": (".dusk",), "devices.css": (".mdv .mdv-fade",), "land.css": (".vlay > .vpool", ".dusk1", ".vwarm"),
        "light.css": (".lanelit",), "phone.css": (".fade",), "sky.css": (".dusk1",), "stage.css": (".disc1::before",)}
# In the draft only the northern lights around a message that somebody went to, see "Going to a message" in DESIGN.md.
LIT = {"docs/design/actions.css": (".lit::after",)}


def is_soft(path, text, pos):
    """Whether the rule around this place belongs to the scene of the website, or to the light around a message."""
    soft = LIT.get(path) or path.startswith(SCENE) and SOFT.get(path.removeprefix(SCENE)) or ()
    selector = re.split(r"[{};]", re.sub(r"/\*.*?\*/", "", text[:text.rfind("{", 0, pos)], flags=re.S))[-1]
    return " ".join(selector.split()) in soft


def check_css(path, text):
    """Colours, type sizes, radii and durations must come from the tokens."""
    for m in re.finditer(r"([\w-]+)\s*:\s*([^;{}]+)", text):
        prop, value, line = m[1], m[2], line_of(text, m.start())
        mask = "mask" in prop  # black in a mask means opacity, not colour
        if not mask and (raw := RAW_COLOR.search(value)):
            fail(path, line, f"raw colour {raw[0]} in {prop}; use a token")
        if not mask and "gradient(" in value and not is_soft(path, text, m.start()) and not re.search(
                r"linear-gradient\(var\(--base\),\s*transparent\)", value):
            fail(path, line, f"gradient in {prop}; surfaces are solid")
        if prop in ("font-size", "font") and re.search(r"\d(px|rem|em|pt)\b", value):
            fail(path, line, f"raw type size {value.strip()}; use --t-*")
        if prop.startswith("border-") and prop.endswith("radius") and re.search(r"[1-9]\d*(px|rem|em)\b", value):
            fail(path, line, f"raw radius {value.strip()}; use --r-*")
        if prop.startswith(("transition", "animation")) and re.search(r"(?<![\w.-])\d*\.?\d+m?s\b", value):
            fail(path, line, f"raw duration {value.strip()}; use a duration token")


def own_targets(text):
    """Where a parameter or a field of a record says what is answered, or a sending function takes a thread."""
    # Texts and comments may hold brackets. They become spaces, so that the places stay the same.
    text = DART_TEXT.sub(lambda m: re.sub(r"[^\n]", " ", m[0]), text)
    found = []
    for m in OWN_TARGET.finditer(text):
        before = text[:m.start()]
        if re.search(r"(?::|\bcase)\s*(?:(?:final|var)\s+)?$", before):
            continue  # a pattern that takes a value apart
        start = opening(before)
        if start >= 0 and before[start] in "{[" and before[:start].rstrip().endswith(("(", ",")):
            start = opening(before[:start])  # named or optional parameters
        if start < 0 or before[start] != "(":
            continue  # a field or a variable
        name = re.search(r"(\w*)\s*(?:<[^()]*>)?\s*$", before[:start])[1]
        if name in ("for", "if", "switch", "while"):
            continue
        sends = SENDS.match(name) or name == "add" and m[2]
        if sends or (m[1], m[3]) == ("String", "replyTo"):
            found.append(m.start(3))
    return found


def opening(text):
    """The place of the last bracket that is still open, or -1."""
    depth = 0
    for pos in range(len(text) - 1, -1, -1):
        if text[pos] in ")]}":
            depth += 1
        elif text[pos] in "([{":
            if depth == 0:
                return pos
            depth -= 1
    return -1


def check_dart(path, text):
    """Cryptography only in the vault, the Matrix SDK only in app_matrix, design values only in app_ui.

    Prototypes are never shipped."""
    if "/app_vault/" not in f"/{path}" and not path.startswith("prototypes/"):
        for m in re.finditer(r"package:(pointycastle|encrypt|cryptography\w*|sodium\w*|libsodium\w*)/", text):
            fail(path, line_of(text, m.start()), f"{m[1]} outside app_vault; see Security in AGENTS.md")
    if not path.startswith(("packages/app_matrix/", "prototypes/")):
        # Every room is created in MatrixClient.createRoom, which sets the encryption.
        for m in re.finditer(
                r"package:matrix/|\b(?:createRoom|createGroupChat|createSpace|startDirectChat|upgradeRoom)\(", text):
            fail(path, line_of(text, m.start()), f"{m[0].rstrip('(')} outside app_matrix; use ChatAccount")
    if path.startswith(("app/", "packages/")):
        for pos in own_targets(text):
            fail(path, line_of(text, pos), "answer or thread as a parameter of its own; use SendTarget")
    if re.match(r"(app|packages/\w+)/lib/", path):
        # Flutter 3.50.2 for desktops gives up on the tree for screen readers, or crashes, when a control
        # leaves it before its overlay (flutter/flutter#197102), and when the tree was kept before a
        # screen reader asked for it.
        for m in re.finditer(r"\b(?:OverlayPortal|RawTooltip|RawMenuAnchor|RawAutocomplete|ensureSemantics)\b(?=[.(<])", text):
            fail(path, line_of(text, m.start()), f"{m[0]} breaks screen readers on desktops; see AppTooltip")
        # The one field sets what every field needs, such as the look of the keyboard.
        if path != "packages/app_ui/lib/src/input/app_text_input.dart":
            for m in re.finditer(r"\b(?:EditableText|(?:Cupertino)?(?:Search)?TextField|TextFormField)\(", text):
                fail(path, line_of(text, m.start()), f"{m[0].rstrip('(')} by itself; use AppTextInput or AppTextField")
        # Dart 3.14.2 crashes when an isolate is ended while it makes a finalizer. The reader of mails makes
        # none, see NativeRoom.
        if path != "packages/app_mail/lib/src/content/run_apart.dart":
            for m in re.finditer(r"\bIsolate\.immediate\b", text):
                fail(path, line_of(text, m.start()), "can crash the app; use Isolate.beforeNextEvent")
        if path.startswith(("packages/app_mail/", "packages/app_mail_native/")):
            for m in re.finditer(r"\b(?:Native)?Finalizer(?:<[^;()]*>)?\(|\bfinalizer:", text):
                fail(path, line_of(text, m.start()), "a finalizer on an isolate that may be ended; see NativeRoom")
    if "/app_ui/" in f"/{path}" or path.startswith("prototypes/"):
        return
    for pattern, what in (
            (r"\bColor\(0x|\bColor\.from|\bColors\.", "colour"),
            (r"\bfontSize:\s*\d", "type size"),
            (r"\bRadius\.circular\(\s*\d|\bBorderRadius\.circular\(\s*\d", "radius")):
        for m in re.finditer(pattern, text):
            fail(path, line_of(text, m.start()), f"raw {what}; use app_ui")
    if path.startswith("app/lib/src/") and path not in MAY_WRITE_IDS:
        for m in WHOLE_ID.finditer(text):
            fail(path, line_of(text, m.start()), "an ID where a person looks; use personName or personAddress")
    if path.startswith(("app/lib/src/", "packages/app_matrix/lib/src/")) and path not in MAY_READ_NAMES:
        for m in RAW_NAME.finditer(DART_TEXT.sub(lambda t: t[0] if t[0][:1] in "'\"" else "", text)):
            fail(path, 0, f"{m[0]} read past the place that says how people are called; use personIn")
    if path.startswith("app/lib/") and "package:flutter/widgets.dart" in text:
        # The pictures in docs/screenshots stand still at one moment.
        for m in re.finditer(r"\bDateTime\.now\(\)", text):
            fail(path, line_of(text, m.start()), "a screen asks the system for the time; use clockTime()")
    if path.startswith("app/lib/") and "package:app_ui/" in text:
        for m in re.finditer(r"\bDuration\((?!\))", text):
            fail(path, line_of(text, m.start()), "raw duration; use AppDurations")


def luminance(hex_color):
    h = hex_color.lstrip("#")
    h = "".join(c * 2 for c in h) if len(h) == 3 else h
    c = [int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)]
    c = [x / 12.92 if x <= .03928 else ((x + .055) / 1.055) ** 2.4 for x in c]
    return .2126 * c[0] + .7152 * c[1] + .0722 * c[2]


def check_tokens():
    path = "docs/design/tokens.json"
    tokens = json.loads(read(path))
    light, dark = tokens["light"], tokens["dark"]
    for key in dark.keys() - light.keys():
        fail(path, 0, f"dark token {key} has no light value")
    site = tokens["site"]
    for key in site["dark"].keys() - site["light"].keys():
        fail(path, 0, f"dark token {key} has no light value")
    if both := light.keys() & site["light"].keys() | tokens["type"]["sizes"].keys() & site["type"].keys():
        fail(path, 0, f"defined twice: {', '.join(sorted(both))}")
    light = {**light, **site["light"]}
    dark = {**dark, **site["dark"]}
    for mode, values in (("light", light), ("dark", {**light, **dark})):
        grounds = ("bg", "base", "card", "pane", "them", "ground", "paper", "sky", "slope")
        for text, grounds in (("ink", grounds), ("mut", grounds), ("warn", grounds), ("markt", ("mark",))):
            for ground in grounds:
                a, b = values[text], values[ground]
                if not (a.startswith("#") and b.startswith("#")):
                    continue
                hi, lo = sorted((luminance(a), luminance(b)), reverse=True)
                ratio = (hi + .05) / (lo + .05)
                if ratio < 4.5:
                    fail(path, 0, f"{mode}: {text} on {ground} has contrast {ratio:.2f}, needs 4.5")
    # The scales printed in DESIGN.md must match the tokens.
    design = read("DESIGN.md")
    rows = {m[1]: m[2] for m in re.finditer(r"^\| (Type|Radii|Durations) \| (.+?) \|$", design, re.M)}
    expected = {
        "Type": ", ".join(f"{k} {v}" for k, v in tokens["type"]["sizes"].items()),
        "Radii": ", ".join(k if k == "full" else f"{k} {v}" for k, v in tokens["radii"].items()),
        "Durations": ", ".join(f"{k.removesuffix('-t')} {round(v * 1000)} ms" for k, v in tokens["durations"].items()),
    }
    for name, value in expected.items():
        if rows.get(name) != value:
            fail("DESIGN.md", 0, f"{name} should read: {value}")
    used = set(re.findall(r"var\(--([\w-]+)", "".join(
        read(f) for f in tracked() if f.startswith("docs/design/") and f.endswith((".css", ".js", ".html", ".py")))))
    prefixed = {f"t-{k}" for k in tokens["type"]["sizes"]} | {f"r-{k}" for k in tokens["radii"]}
    for name in used:
        if re.match(r"[tr]-", name) and name not in prefixed:
            fail("docs/design", 0, f"--{name} is not a token")


def check_scenes():
    """Scenes are flat, take every colour from the tokens and fall back to the light value."""
    scene = json.loads(read("docs/design/tokens.json"))["scene"]
    used = set()
    for path in tracked():
        if not (path.startswith("brand/scenes/") and path.endswith(".svg")):
            continue
        text, name = read(path), Path(path).stem
        for m in re.finditer(r"\b(?:fill|stroke)=\"([^\"]*)\"", text):
            line = line_of(text, m.start())
            if m[1] == "none":
                continue
            if not (var := re.fullmatch(r"var\(--scene-([\w-]+),(#[0-9a-f]{6})\)", m[1])):
                fail(path, line, f"raw colour {m[1]}; use a scene token")
                continue
            used.add(var[1])
            if scene["light"].get(var[1]) != var[2]:
                fail(path, line, f"--scene-{var[1]} is not a token, or its fallback is not the light value")
        for m in re.finditer(r"<(linearGradient|radialGradient|filter|pattern|image|text|script|style|animate\w*)\b", text):
            fail(path, line_of(text, m.start()), f"{m[1]} in a scene; scenes are flat and still")
        for m in re.finditer(r"\bid=\"([^\"]+)\"", text):
            if not m[1].startswith(name + "-"):
                fail(path, line_of(text, m.start()), f"id {m[1]} must start with {name}-, so ids stay unique in a page")
        if 'aria-hidden="true"' not in text or f'<view id="{name}-close"' not in text:
            fail(path, 1, f"needs aria-hidden and a view {name}-close")
    for name in scene["light"].keys() - used:
        fail("docs/design/tokens.json", 0, f"scene token {name} is not used")


def check_name(path, text):
    if PRODUCT_NAMES.search(path):
        fail(path, 0, "product name in a file or folder name")
    free = path.endswith((".md", ".arb")) or path.startswith(("docs/", "brand/")) or path in (
        "brand.yaml", "LICENSE", "tool/check_rules.py") or path in BRANDED
    if not free:
        for m in PRODUCT_NAMES.finditer(text):
            fail(path, line_of(text, m.start()), "product name in code; use brand.yaml")


def bridge_names(text):
    """The lines of Dart code, without comments, that name a bridge program or a service."""
    return [number for number, line in enumerate(text.split("\n"), 1)
            if BRIDGE_NAMES.search(line) and not line.lstrip().startswith("//")]


def check_bridge_names(path, text):
    is_code = re.match(r"(?:app|packages/(?!app_bridges/)\w+)/lib/", path) and path.endswith(".dart")
    if is_code and not path.endswith(".g.dart") and path not in MAY_NAME_BRIDGES:
        for number in bridge_names(text):
            fail(path, number, "name of a bridge program or a service; it belongs into app_bridges and its profiles")


def check_license(path, text):
    if path.endswith((".dart", ".py", ".sh", ".js", ".mjs", ".ts", ".astro", ".css", ".rs", ".go")) \
            and "SPDX-License-Identifier: AGPL-3.0-or-later" not in "\n".join(text.split("\n")[:3]):
        fail(path, 1, "license header missing")


def check_private(path, text):
    if path == "tool/check_rules.py":
        return
    for pattern, what in (
            (r"/Users/\w+|/home/(?!runner\b)\w+/", "personal path"),
            (r"-----BEGIN [A-Z ]*PRIVATE KEY", "private key"),
            (r"DEVELOPMENT_TEAM\s*=\s*\"?[A-Z0-9]{10}\b", "Apple team ID"),
            (r"\bgh[pousr]_\w{20,}|\bgithub_pat_\w{20,}|\bAKIA[A-Z0-9]{16}\b|\bsyt_\w{10,}", "access token")):
        for m in re.finditer(pattern, text):
            fail(path, line_of(text, m.start()), f"{what} in a public repository")


def check_imprint(path, text):
    """No postal address, no legal notice and no built page, whatever the file is called."""
    if path.startswith(("site/dist/", "site/test-results/", "site/.astro/", "site/node_modules/")):
        fail(path, 0, "built files of the website stay out of the repository; they may contain the imprint")
    if path == "tool/check_rules.py" or path.endswith(("package-lock.json", "pubspec.lock")):
        return
    addresses, notices = imprint_lines(text)
    for line in addresses:
        fail(path, line, "looks like a postal address; the imprint is only fetched while building")
    if not path.startswith(INVENTED_IMPRINT):
        for line in notices:
            fail(path, line, "looks like an imprint; its text is only fetched while building")


def imprint_lines(text):
    """Lines with an address and lines with a legal notice, also behind tags and entities."""
    # Line by line, so that an entity for a line break does not shift the numbers.
    plain = "\n".join(html.unescape(line).replace("\n", " ") for line in text.split("\n"))
    bare = TAG.sub(lambda tag: " " + "\n" * tag[0].count("\n"), text)
    bare = "\n".join(html.unescape(line).replace("\n", " ") for line in bare.split("\n"))
    addresses, notices = set(), set()
    for version in (plain, bare):
        addresses |= {line_of(version, m.start()) for m in ADDRESS.finditer(version) if not INVENTED.fullmatch(" ".join(m[0].split()))}
        notices |= {line_of(version, m.start()) for m in NOTICE.finditer(version)}
    return sorted(addresses), sorted(notices)


def check_xcode(path, text):
    """Two branches can take the same ID for a new file. Git merges that in silence, and Xcode leaves one file out."""
    seen = set()
    for m in re.finditer(r"^\t\t([0-9A-F]{24}) .*= \{", text, re.M):
        if m[1] in seen:
            fail(path, line_of(text, m.start()), f"ID {m[1]} is taken already")
        seen.add(m[1])


def check_site(path, text):
    """The website takes its colours from the tokens, also in drawings and scripts."""
    for m in RAW_COLOR.finditer(text):
        fail(path, line_of(text, m.start()), f"raw colour {m[0]}; use a token")


def check_links(path, text):
    for m in re.finditer(r"\]\(([^)#\s]+)[^)]*\)|(?:src|srcset)=\"([^\"]+)\"", text):
        target = m[1] or m[2]
        if not re.match(r"[a-z]+:", target) and not (ROOT / path).parent.joinpath(target).exists():
            fail(path, line_of(text, m.start()), f"broken link {target}")


# Every copy of the repository carries the pictures. Which of them to leave out is decided in app/test/gallery_test.dart.
MOST_SCREENSHOTS = 8_000_000


def check_screenshots(paths):
    size = sum((ROOT / path).stat().st_size for path in paths if path.startswith("docs/screenshots/"))
    if size > MOST_SCREENSHOTS:
        fail("docs/screenshots", 0, f"{size / 1e6:.1f} MB, more than {MOST_SCREENSHOTS / 1e6:.0f} MB; take out what "
             "shows a newcomer least, see places in app/test/gallery_test.dart")


def main():
    for sample in DISGUISED:
        if not imprint_lines(sample)[0]:
            fail("tool/check_rules.py", 0, f"does not catch the invented address {sample!r}")
    for sample in OWN_TARGETS + NO_OWN_TARGETS:
        if bool(own_targets(sample)) != (sample in OWN_TARGETS):
            fail("tool/check_rules.py", 0, f"judges {sample!r} wrong")
    if bridge_names("// WhatsApp\nfinal a = 'com.beeper.x';\nfinal b = 'mautrix';\nfinal c = signal;") != [2, 3]:
        fail("tool/check_rules.py", 0, "does not find the names of bridges")
    paths = tracked()
    check_screenshots(paths)
    for path in paths:
        if path.startswith("third_party/matrix/"):
            continue  # published code, compared with its source by tool/vendor.py
        text = read(path)
        check_name(path, text or "")
        if text is None:
            continue
        check_private(path, text)
        check_license(path, text)
        check_imprint(path, text)
        if path.startswith("site/src/") and path not in PICTURES and not path.endswith(".css"):
            check_site(path, text)
        if path.endswith(".css"):
            check_css(path, text)
        elif path.endswith(".dart"):
            check_dart(path, text)
            check_bridge_names(path, text)
        elif path.endswith(".md"):
            check_links(path, text)
        elif path.endswith(".pbxproj"):
            check_xcode(path, text)
    check_tokens()
    check_scenes()
    print("\n".join(errors) if errors else "All rules hold.")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
