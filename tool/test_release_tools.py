#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Tests what a release rests on: the channels, the tags, the window of the disk image and the notes.
Standard library only; seconds. Run it from anywhere: python3 tool/test_release_tools.py"""
import gzip
import os
import plistlib
import re
import struct
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ElementTree
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path[:0] = [str(ROOT / "tool"), str(ROOT / "packaging/macos"), str(ROOT / "packaging/linux"), str(ROOT / "packaging/android")]
import build_deb  # noqa: E402
import build_dmg  # noqa: E402
import check_channel  # noqa: E402
import check_l10n  # noqa: E402
import check_manifest  # noqa: E402
import draw_window  # noqa: E402
import generate_brand  # noqa: E402
import prepare_release  # noqa: E402
import release_files  # noqa: E402
import share_of_tests  # noqa: E402
import write_sbom  # noqa: E402


def refused(function, *arguments):
    try:
        function(*arguments)
    except SystemExit as end:
        return bool(end.code)
    return False


class Channels(unittest.TestCase):
    def test_nothing_is_shared(self):
        stable, preview = (generate_brand.settings(channel) for channel in ("stable", "preview"))
        self.assertEqual(generate_brand.shared(stable[1], preview[1]), [])
        self.assertEqual(generate_brand.shared(preview[1], stable[1]), [])
        for key in ("name", "short_name", "package"):
            self.assertNotEqual(stable[0][key], preview[0][key])

    def test_a_shared_id_is_noticed(self):
        _, ids = generate_brand.settings("stable")
        _, preview = generate_brand.settings("preview")
        for key in preview:
            if key != "status":
                self.assertTrue(generate_brand.shared({**preview, key: ids[key]}, ids), key)
                self.assertTrue(generate_brand.shared({**preview, key: f"{ids[key]}.preview"}, ids), key)

    def test_a_preview_is_never_final(self):
        brand, ids = generate_brand.settings("preview")
        for status in ("final", "provisional"):
            self.assertTrue(refused(generate_brand.validate, brand, {**ids, "status": status}, "preview"))
        brand, ids = generate_brand.settings("stable")
        self.assertTrue(refused(generate_brand.validate, brand, {**ids, "status": "preview"}, "stable"))
        self.assertIn("isFinal = false", generate_brand.outputs(*generate_brand.settings("preview"))["packages/app_core/lib/src/ids.g.dart"])

    def test_a_preview_promises_no_bridges_and_no_mail(self):
        brand, _ = generate_brand.settings("preview")
        self.assertNotRegex(f"{brand['description']} {build_deb.ABOUT['preview']}".lower(), r"mail|bridge|service")

    def test_the_entry_for_software_centres_says_whose_it_is(self):
        for channel, version, kind in (("stable", "0.1.0", "stable"), ("stable", "0.0.1", "stable"), ("stable", "0.1.0~beta.1", "development"),
                                       ("preview", "0.0.1", "development")):
            brand, ids = generate_brand.settings(channel)
            about = build_deb.ABOUT[channel]
            entry = ElementTree.fromstring(build_deb.metainfo(brand, ids, about, version, "0").encode())
            self.assertEqual(entry.findtext("id"), ids["app_id"])
            self.assertEqual(entry.findtext("launchable"), f"{ids['app_id']}.desktop")
            release = entry.find("releases/release")
            self.assertEqual((release.get("version"), release.get("type"), release.get("date")), (version, kind, "1970-01-01"))
            # Longer ones are cut in lists of packages.
            self.assertLessEqual(len(about["short"]), 80)

    def test_the_real_app_is_refused_while_its_ids_are_provisional(self):
        done = subprocess.run([sys.executable, ROOT / "tool/generate_brand.py", "--release", "--check"], capture_output=True, text=True)
        _, ids = generate_brand.settings("stable")
        self.assertEqual("provisional" in done.stderr and done.returncode != 0, ids["status"] == "provisional")

    def test_a_build_of_the_wrong_channel_is_noticed(self):
        def build(channel):
            brand, ids = generate_brand.settings(channel)
            return " ".join([brand["name"], *(ids[key] for key in check_channel.USED)])
        stable, preview = build("stable"), build("preview")
        self.assertEqual(check_channel.faults([("app", preview.encode())], "preview"), [])
        self.assertEqual(check_channel.faults([("app", stable.encode())], "stable"), [])
        self.assertTrue(check_channel.faults([("app", stable.encode())], "preview"))
        self.assertTrue(check_channel.faults([("app", (preview + stable).encode())], "preview"))
        self.assertTrue(check_channel.faults([("app", preview.encode()), ("manifest", stable.encode("utf-16-le"))], "preview"))
        self.assertTrue(check_channel.faults([], "preview"))
        # What Linux does not need is not missed there, but what belongs to the other channel is still found.
        brand, ids = generate_brand.settings("preview")
        linux = " ".join([brand["name"], *(ids[key] for key in check_channel.USED_ON_LINUX)])
        self.assertTrue(check_channel.faults([("app", linux.encode())], "preview"))
        self.assertEqual(check_channel.faults([("app", linux.encode())], "preview", check_channel.USED_ON_LINUX), [])
        self.assertTrue(check_channel.faults([("app", (linux + stable).encode())], "preview", check_channel.USED_ON_LINUX))
        self.assertTrue(check_channel.faults([("app", brand["name"].encode())], "preview", check_channel.USED_ON_LINUX))


    def test_the_keyring_entry_on_linux_has_the_own_id(self):
        brand, ids = generate_brand.settings("preview")
        app = ("app", " ".join([brand["name"], *(ids[key] for key in check_channel.USED)]).encode())
        library = "lib/libflutter_secure_storage_linux_plugin.so"
        self.assertEqual(check_channel.faults([app, (library, ids["app_id"].encode())], "preview"), [])
        self.assertTrue(check_channel.faults([app, (library, b"%s.secureStorage")], "preview"))

    def test_a_missing_licence_is_noticed(self):
        def packed(names):
            return [("flutter_assets/NOTICES.Z", gzip.compress("\n".join(names).encode()))]
        self.assertEqual(check_channel.unlicensed(packed(check_channel.LICENSED)), [])
        for name in check_channel.LICENSED:
            self.assertEqual(len(check_channel.unlicensed(packed(set(check_channel.LICENSED) - {name}))), 1)
        self.assertTrue(check_channel.unlicensed([]))
        # Flutter packs the files with this name of all packages of the app.
        texts = "\n".join((ROOT / f"packages/{package}/LICENSE").read_text(encoding="utf-8")
                          for package in ("app_matrix", "app_vault", "app_player", "app_mail_native"))
        texts += (ROOT / "app/LICENSE").read_text(encoding="utf-8")
        for name in ("SQLCipher", "OpenSSL", "curve25519-dalek", "mail-parser", "aws-lc-sys", "opus", "Unicode CLDR"):
            self.assertIn(name, texts.splitlines())


class About(unittest.TestCase):
    """What the app says about itself."""

    def test_the_notes_of_every_release_can_be_shown_in_both_languages(self):
        files = sorted((ROOT / "docs/releases").glob("*.md"))
        self.assertTrue(files)
        for file in files:
            shown = generate_brand.notes(file.read_text(encoding="utf-8"))
            self.assertEqual(list(shown), ["en", "de"])
            for lines in shown.values():
                self.assertGreater(len(lines), 5, file)
                for kind, text in lines:
                    self.assertIn(kind, ("title", "text", "item"))
                    self.assertNotRegex(text, r"\*\*|`|\]\(|^[#|-]|dpkg|\.deb|SHA256")

    def test_notes_that_cannot_be_shown_are_refused(self):
        whole = "Intro\n\n### What works\n\n- A [b](https://c.example) **d**\n\n### Which file\n\nx\n\n## Deutsch\n\n### Was geht\n\n- E\n"
        self.assertEqual(generate_brand.notes(whole), {
            "en": [["text", "Intro"], ["title", "What works"], ["item", "A b d"]], "de": [["title", "Was geht"], ["item", "E"]]})
        self.assertTrue(refused(generate_brand.notes, whole.replace("## Deutsch", "")))
        self.assertTrue(refused(generate_brand.notes, whole.replace("What works", "Works")))
        self.assertTrue(refused(generate_brand.notes, whole.replace("Was geht", "Geht")))

    def test_the_licence_and_the_exception_are_the_ones_of_the_repository(self):
        brand, _ = generate_brand.settings("stable")
        files = generate_brand.about(brand, "0.0.0")
        self.assertEqual(files["app/assets/about/licence.txt"], (ROOT / "LICENSE").read_text(encoding="utf-8"))
        self.assertIn(f"The copyright holders of {brand['short_name']} grant", files["app/assets/about/exception.txt"])
        self.assertEqual(files["app/assets/about/notes.json"], "{}\n")
        # The build of CI with an invented name.
        renamed = generate_brand.about({**brand, "real_name": brand["short_name"], "short_name": "Quillstone"}, "0.0.1")
        for text in renamed.values():
            self.assertNotIn(brand["short_name"], text)

    def test_every_file_of_a_release_knows_its_commit(self):
        text = (ROOT / ".github/workflows/release.yml").read_text(encoding="utf-8")
        builds = re.findall(r"flutter build .*", text)
        self.assertGreater(len(builds), 3)
        for build in builds:
            self.assertIn("--dart-define=COMMIT=$GITHUB_SHA", build)


class Texts(unittest.TestCase):
    def test_the_values_of_a_text_are_found_wherever_they_stand(self):
        for text, names in {
            "Hello": set(),
            "Hello {name}, {day}": {"name", "day"},
            "{icon, select, main{Asleep} awake{Awake} other{}}": {"icon"},
            # A value right behind a letter, in one case of a choice and beside one.
            "{kind, select, a{Dr{name}} other{x}}": {"kind", "name"},
            "Nr{number}: {kind, select, a{A} other{B}}": {"number", "kind"},
            "{count, plural, =0{None} one{Chat} other{{count} in {place}}} of {all}": {"count", "place", "all"},
            "{a, plural, other{{b, select, c{{d}} other{E}}}}{f}": {"a", "b", "d", "f"},
        }.items():
            self.assertEqual(check_l10n.placeholders(text), names, text)


class Manifest(unittest.TestCase):
    ID = "x.preview.app"

    def manifest(self, app="", more=""):
        def line(depth, name, value):
            return f"{' ' * depth}A: http://schemas.android.com/apk/res/android:{name}(0x01010003)={value}\n"
        text = f'  E: manifest (line=1)\n    A: package="{self.ID}" (Raw: "{self.ID}")\n'
        text += "      E: uses-permission (line=2)\n" + line(8, "name", '"android.permission.INTERNET" (Raw: "x")')
        text += "      E: application (line=3)\n" + line(8, "allowBackup", "false") + line(8, "dataExtractionRules", "@0x7f0f0000") + app
        text += "          E: activity (line=4)\n" + line(12, "name", '"app.messenger.MainActivity" (Raw: "x")') + line(12, "exported", "true")
        return text + "".join(f"          E: {kind} (line=5)\n" + "".join(line(12, *one) for one in about) for kind, about in more or [])

    def test_the_own_one_passes(self):
        self.assertEqual(check_manifest.faults(self.manifest(), self.ID), [])
        self.assertTrue(check_manifest.faults(self.manifest(), "x.other.app"))
        self.assertTrue(check_manifest.faults("", self.ID))

    def test_an_icon_opens_only_the_app_itself(self):
        def alias(name, target):
            return self.manifest(more=[("activity-alias", [("name", f'"{name}"'), ("exported", "true"), ("targetActivity", f'"{target}"')])])
        own = "app.messenger.MainActivity"
        self.assertEqual(check_manifest.faults(alias("app.messenger.icon.Main", own), self.ID), [])
        self.assertTrue(check_manifest.faults(alias("app.messenger.icon.Main", "a.Other"), self.ID))
        self.assertTrue(check_manifest.faults(alias("a.Icon", own), self.ID))

    def test_exactly_one_icon_is_on_at_first(self):
        text = (ROOT / generate_brand.MANIFEST).read_text(encoding="utf-8")
        self.assertEqual(re.findall(r'name="(\.icon\.\w+)"[^>]*?enabled="true"', text), [".icon.Main"])
        self.assertEqual(text.count("android.intent.category.LAUNCHER"), text.count("<activity-alias"))

    def test_what_a_library_or_a_slip_brings_is_noticed(self):
        for name in ("debuggable", "testOnly", "usesCleartextTraffic"):
            self.assertEqual(check_manifest.faults(self.manifest(f"        A: {name}(0x0101000f)=true\n"), self.ID), [f"{name} is on"])
        self.assertTrue(check_manifest.faults(self.manifest().replace("allowBackup(0x01010003)=false", "allowBackup(0x01010003)=true"), self.ID))
        for kind, *about in (("uses-permission", ("name", '"android.permission.WRITE_CONTACTS"')),
                             ("receiver", ("name", '"a.Open"'), ("exported", "true")),
                             ("receiver", ("name", '"androidx.profileinstaller.ProfileInstallReceiver"'), ("exported", "true")),
                             ("provider", ("name", '"a.Files"'), ("authorities", '"a.files"')),
                             ("permission", ("name", '"a.SHARED"'))):
            self.assertEqual(len(check_manifest.faults(self.manifest(more=[(kind, about)]), self.ID)), 1, about)


class MacRights(unittest.TestCase):
    def test_no_more_than_needed(self):
        rights = plistlib.loads((ROOT / "app/macos/Runner/Release.entitlements").read_bytes())
        self.assertEqual({name.removeprefix("com.apple.security.") for name in rights}, {
            "app-sandbox", "cs.disable-library-validation", "device.audio-input", "files.user-selected.read-write", "network.client",
            "personal-information.addressbook"})
        config = (ROOT / "app/macos/Runner/Configs/Release.xcconfig").read_text(encoding="utf-8")
        for line in ("CODE_SIGN_INJECT_BASE_ENTITLEMENTS = NO", "ENABLE_HARDENED_RUNTIME = YES"):
            self.assertIn(line, config.splitlines())

    def test_a_signature_without_the_hardened_runtime_is_noticed(self):
        line = "CodeDirectory v=20500 size=2771 flags={} hashes=76+7 location=embedded\n"
        self.assertTrue(build_dmg.is_hardened("Format=app\n" + line.format("0x10002(adhoc,runtime)")))
        self.assertFalse(build_dmg.is_hardened("Executable=/runtime/app\n" + line.format("0x2(adhoc)")))


class Workflow(unittest.TestCase):
    """What nobody may loosen by the way: who can write, and which code runs beside that right."""

    def setUp(self):
        self.text = (ROOT / ".github/workflows/release.yml").read_text(encoding="utf-8")
        head, jobs = self.text.split("\njobs:\n")
        self.head = head
        self.jobs = dict(zip(*[iter(re.split(r"^  ([a-z-]+):\n", jobs, flags=re.M)[1:])] * 2))

    def test_only_the_draft_may_write_and_only_for_a_tag(self):
        self.assertIn("\npermissions:\n  contents: read\n", self.head)
        self.assertNotIn("pull_request_target", self.head)
        for name, job in self.jobs.items():
            self.assertEqual(bool(re.search(r"permissions:|: write|write-all|github\.token|secrets\.", job)), name == "draft", name)
        condition = re.search(r'    if: "(.*)"\n', self.jobs["draft"])[1]
        for part in ("!failure()", "!cancelled()", "needs.checks.result == 'success'", "needs.collect.result == 'success'", "github.event_name == 'push'",
                     "(startsWith(github.ref, 'refs/tags/v') || startsWith(github.ref, 'refs/tags/preview-v'))"):
            self.assertIn(part, condition.split(" && "))
        self.assertIn("    needs: [prepare, checks, collect]\n", self.jobs["draft"])

    def test_the_draft_runs_nothing_of_the_repository_and_stays_a_draft(self):
        draft = self.jobs["draft"]
        for word in ("checkout", "*", "./", "python", "tool/"):
            self.assertNotIn(word, re.sub(r"release/files/\*|#.*", "", draft))
        self.assertEqual(re.findall(r"gh release .*", draft), [line for line in re.findall(r"gh release .*", draft) if "--draft " in line])
        # The real app is no pre-release, or GitHub would not show it as the latest one.
        self.assertIn('[ "$CHANNEL" = stable ] || kind=(--prerelease)\n', draft)
        self.assertEqual(draft.count("--prerelease"), 1)
        self.assertNotRegex(draft, r"draft=false|--method (PATCH|PUT)|release edit")
        self.assertIn('commits/tags/$TAG" --jq .sha)" = "$GITHUB_SHA"', draft)

    def test_actions_are_pinned_and_no_text_from_outside_gets_into_a_script(self):
        for used in re.findall(r"uses: (\S+)", self.text):
            self.assertRegex(used, r"^\./|@[0-9a-f]{40}$")
        scripts, inside = [], None
        for line in self.text.splitlines():
            depth = len(line) - len(line.lstrip(" "))
            if found := re.match(r"( *(?:- )?)run: (.*)", line):
                inside = len(found[1])
                scripts.append(found[2])
            elif inside is not None and (not line.strip() or depth > inside):
                scripts[-1] += "\n" + line
            else:
                inside = None
        self.assertGreater(len(scripts), 30)
        self.assertGreater(max(script.count("\n") for script in scripts), 5)
        for script in scripts:
            self.assertNotIn("${{", script)


class Shares(unittest.TestCase):
    """The tests of a package that several jobs share: none may be left out, and none may miss at the end."""

    def test_every_file_is_in_exactly_one_share(self):
        folder = ROOT / "packages/app_matrix"
        files = sorted(path.relative_to(folder).as_posix() for path in (folder / "test").rglob("*_test.dart"))
        self.assertGreater(len(files), 50)
        for count in (1, 2, 3):
            shares = share_of_tests.shares("app_matrix", count)
            self.assertEqual(sorted(name for share in shares for name in share), files)
            self.assertTrue(all(shares))

    def test_every_share_has_a_job_and_the_coverage_counts_them_all(self):
        text = (ROOT / ".github/workflows/app.yml").read_text(encoding="utf-8")
        parts = re.search(r"^ +parts: \[(.*)\]$", text, re.M)[1]
        shares = re.findall(r"app_matrix:(\d)/(\d)", parts)
        self.assertEqual(shares, [(str(number + 1), str(len(shares))) for number in range(len(shares))])
        self.assertIn(f'test "$(ls reports | wc -l)" = {len(shares)}\n', text)
        # The rest of the packages, and the app.
        self.assertEqual([part.strip(" '") for part in parts.split(",") if ":" not in part], ["static rest", "app"])


class AndroidEnd(unittest.TestCase):
    """What the log of a phone says about the end of an app."""

    ID = "org.example.app"

    def ends(self, crash="", events="", status=0, since=()):
        with tempfile.TemporaryDirectory() as folder:
            adb = Path(folder) / "adb"
            adb.write_text(f"""#!/bin/sh
echo "$*" >>'{folder}/asked'
case "$*" in *"-b crash"*) cat '{folder}/crash' ;; *"-b events"*) cat '{folder}/events' ;; esac
exit {status}
""", encoding="utf-8")
            adb.chmod(0o755)
            for name, text in (("crash", crash), ("events", events)):
                (Path(folder) / name).write_text(text + "\n", encoding="utf-8")
            done = subprocess.run(["sh", str(ROOT / "tool/check_android_end.sh"), self.ID, *since],
                                  env={**os.environ, "ADB": str(adb)}, capture_output=True, text=True)
            self.asked = (Path(folder) / "asked").read_text(encoding="utf-8")
            return done.returncode != 0

    def test_ours_is_seen(self):
        self.assertTrue(self.ends("01-01 10:00:00.000  9  9 E AndroidRuntime: Process: org.example.app, PID: 9"))
        self.assertTrue(self.ends("01-01 10:00:00.000  9  9 F DEBUG   : Cmdline: org.example.app"))
        self.assertTrue(self.ends("F DEBUG   : pid: 9, tid: 9, name: 1.ui  >>> org.example.app <<<"))
        self.assertTrue(self.ends("F DEBUG   : pid: 9, tid: 9, name: 1.ui  >>> org.example.app:web <<<"))
        self.assertTrue(self.ends(events="I am_anr  : [0,9,org.example.app,1,Input dispatching timed out]"))
        self.assertTrue(self.ends(events="I am_crash: [9,0,org.example.app,1,Native crash,Aborted,unknown,0]"))

    def test_others_are_not_ours_even_if_they_name_it(self):
        self.assertFalse(self.ends())
        for other in ("com.google.android.gms", "org.example.app.check", "org.example.apple", "eu.org.example.app", "orgXexample.app"):
            self.assertFalse(self.ends(f"E AndroidRuntime: Process: {other}, PID: 9\nF DEBUG   : >>> {other} <<<",
                                       f"I am_crash: [9,0,{other},1,a,b,c,0]\nI am_anr  : [0,9,{other},1,slow]"), other)
        self.assertFalse(self.ends("E AndroidRuntime: java.lang.RuntimeException: Unable to bind to org.example.app, really",
                                   "I am_anr  : [0,9,com.other,1,waits for (org.example.app/.Main)]"))

    def test_a_phone_that_does_not_answer_is_no_good_news(self):
        self.assertTrue(self.ends(status=1))

    def test_only_a_time_that_is_given_leaves_something_out(self):
        self.ends()
        self.assertNotIn("-T", self.asked)
        self.ends(since=["12-31 23:59:00.000"])
        self.assertEqual(self.asked.count("-T 12-31 23:59:00.000"), 2)


class Tags(unittest.TestCase):
    def test_the_channel_follows_from_the_tag(self):
        # By its first word, never by the number.
        self.assertEqual(prepare_release.release_of("v0.0.1"), ("stable", "0.0.1", 1))
        self.assertEqual(prepare_release.release_of("preview-v0.0.12"), ("preview", "0.0.12", 12))
        self.assertEqual(prepare_release.release_of("preview-v1.2.3")[0], "preview")
        self.assertEqual(prepare_release.release_of("v0.1.0"), ("stable", "0.1.0", 1000))
        self.assertEqual(prepare_release.release_of("v1.0.0")[0], "stable")

    def test_a_pull_request_takes_the_newest_one_that_can_be_built(self):
        names = ["0.0.1", "0.0.9", "0.0.10", "preview-0.0.1", "preview-0.3.0"]
        self.assertEqual(prepare_release.newest(names, True), "v0.0.10")
        self.assertEqual(prepare_release.newest(names, False), "preview-v0.3.0")
        self.assertTrue(refused(prepare_release.newest, ["0.0.1"], False))

    def test_numbers_grow_with_versions(self):
        tags = ["v0.0.1", "v0.0.2", "v0.0.10", "v0.1.0", "v0.1.1", "v0.2.0", "v1.0.0", "v1.0.1", "v2.0.0"]
        numbers = [prepare_release.release_of(tag)[2] for tag in tags]
        self.assertEqual(numbers, sorted(set(numbers)))

    def test_other_tags_are_refused(self):
        for tag in ("0.0.1", "v0.0.0", "v0.0.01", "v0.0", "v0.0.1.2", "v0.0.1-beta", "v0.0.1\n", "v0.0.1; ls", "main", "", "preview-0.0.1", "preview-v0.0.0", "a-v0.0.1", "preview-preview-v0.0.1"):
            self.assertTrue(refused(prepare_release.release_of, tag), repr(tag))


class Window(unittest.TestCase):
    def read(self, data):
        """Reads the file again, by its own description of where things are."""
        self.assertEqual(data[:8], b"\0\0\0\x01Bud1")
        disk = data[4:]
        start, size, again = struct.unpack(">III", disk[4:16])
        self.assertEqual((start, size), (again, 2048))
        count, = struct.unpack(">I", disk[start:start + 4])
        places = struct.unpack(f">{count}I", disk[start + 8:start + 8 + 4 * count])
        self.assertEqual(disk[start + 8 + 1024:start + 8 + 1024 + 13], b"\0\0\0\x01\x04DSDB\0\0\0\x01")
        # Free and used blocks fill the disk without a gap and without one on top of another.
        at, blocks = start + 8 + 1024 + 13, [(p & ~31, 1 << (p & 31)) for p in places] + [(0, 32)]
        for power in range(32):
            free, = struct.unpack(">I", disk[at:at + 4])
            blocks += [(p, 1 << power) for p in struct.unpack(f">{free}I", disk[at + 4:at + 4 + 4 * free])]
            at += 4 + 4 * free
        end = 0
        for place, length in sorted(blocks):
            self.assertEqual(place, end)
            end += length
        self.assertEqual(end, 1 << 31)
        root, _, records, _, _ = struct.unpack(">IIIII", disk[places[1] & ~31:(places[1] & ~31) + 20])
        at = places[root] & ~31
        _, count = struct.unpack(">II", disk[at:at + 8])
        self.assertEqual(count, records)
        at, found = at + 8, []
        for _ in range(count):
            size, = struct.unpack(">I", disk[at:at + 4])
            name = disk[at + 4:at + 4 + 2 * size].decode("utf-16-be")
            at += 4 + 2 * size
            code, kind = disk[at:at + 4], disk[at + 4:at + 8]
            size = struct.unpack(">I", disk[at + 8:at + 12])[0] if kind == b"blob" else 4
            at += 12 if kind == b"blob" else 8
            found.append((name, code, kind, disk[at:at + size]))
            at += size
        return found

    def test_what_is_written_can_be_read(self):
        records = build_dmg.look(b"alias" * 80, "An app.app")
        found = self.read(build_dmg.ds_store(records))
        self.assertEqual(sorted(found), sorted(records))
        self.assertEqual([r[:2] for r in found], sorted((r[:2] for r in found), key=lambda r: (r[0].lower(), r[1])))
        # The Finder of macOS 26.2 shows no picture beside one of these.
        self.assertNotIn(b"pBBk", {r[1] for r in found})

    def test_too_much_is_refused(self):
        self.assertTrue(refused(build_dmg.ds_store, build_dmg.look(b"x" * 4000, "An app.app")))

    def test_the_place_of_the_disk_image_goes(self):
        def part(number, data):
            return struct.pack(">hH", number, len(data)) + data + b"\0" * (len(data) % 2)
        end = struct.pack(">hH", -1, 0)
        head = b"\0" * 4 + struct.pack(">H", 999) + b"\0" * 144
        kept = build_dmg.without_image(head + part(14, b"odd") + part(20, b"/a/folder/of/mine") + part(18, b"/.x") + end)
        wanted = head + part(14, b"odd") + part(18, b"/.x") + end
        self.assertEqual(kept, wanted[:4] + struct.pack(">H", len(wanted)) + wanted[6:])

    def test_the_pictures_are_those_of_the_banner(self):
        done = subprocess.run([sys.executable, ROOT / "packaging/macos/draw_window.py", "--check"], capture_output=True, text=True)
        self.assertEqual(done.returncode, 0, done.stderr)
        for scale, file in draw_window.PICTURES.items():
            parts = dict(draw_window.chunks((ROOT / "packaging/macos" / file).read_bytes()))
            self.assertEqual(struct.unpack(">II", parts[b"IHDR"][:8]), (draw_window.WIDTH * scale, draw_window.HEIGHT * scale))


class Parts(unittest.TestCase):
    def test_libraries_inside_packages_are_listed(self):
        dart = [{"name": "sqlite3", "version": write_sbom.SQLITE3}]
        found = {part["name"]: part["version"] for part in write_sbom.bundled(dart, "    ffi: '1.0.22',\n")}
        self.assertEqual(found, {"sqlcipher": "4.21.0", "openssl": "4.1.1", "libsodium": "1.0.22"})
        self.assertTrue(refused(lambda: list(write_sbom.bundled([{"name": "sqlite3", "version": "9.9.9"}], "ffi: '1.0.22'"))))
        self.assertTrue(refused(lambda: list(write_sbom.bundled(dart, ""))))
        self.assertIn("\n  sqlite3:\n", lock := (ROOT / "pubspec.lock").read_text(encoding="utf-8"))
        self.assertRegex(lock, rf'name: sqlite3\n(?:      .*\n)*    source: hosted\n    version: "{re.escape(write_sbom.SQLITE3)}"')

    def test_packages_for_tests_stay_out(self):
        listed = {"packages": [
            {"name": "app", "source": "root", "version": "1", "directDependencies": ["core"], "dependencies": ["core", "tester"]},
            {"name": "core", "source": "root", "version": "1", "directDependencies": ["used"], "dependencies": ["used"]},
            {"name": "used", "source": "hosted", "version": "2.0.0+1", "directDependencies": ["deep"], "dependencies": ["deep"]},
            {"name": "deep", "source": "hosted", "version": "3.0.0", "directDependencies": [], "dependencies": []},
            {"name": "tester", "source": "hosted", "version": "4.0.0", "directDependencies": [], "dependencies": []}]}
        lock = "".join(f'  {name}:\n    dependency: transitive\n    description:\n      name: {name}\n      sha256: {letter * 64}\n'
                       f'      url: "https://pub.dev"\n    source: hosted\n' for name, letter in (("deep", "a"), ("used", "b")))
        found = list(write_sbom.dart_packages(listed, lock))
        self.assertEqual([(p["purl"], p["hashes"][0]["content"][0]) for p in found],
                         [("pkg:pub/deep@3.0.0", "a"), ("pkg:pub/used@2.0.0%2B1", "b")])
        self.assertTrue(refused(lambda: list(write_sbom.dart_packages(listed, ""))))


class Notes(unittest.TestCase):
    def test_they_name_the_files_of_their_release(self):
        notes = sorted((ROOT / "docs/releases").glob("*.md"))
        self.assertTrue(notes)
        for path in notes:
            is_preview = path.stem.startswith(generate_brand.PREVIEW_NOTES)
            channel, version = "preview" if is_preview else "stable", path.stem.removeprefix(generate_brand.PREVIEW_NOTES)
            systems = release_files.systems_of(channel, version)
            package = generate_brand.settings(channel)[0]["package"]
            named = set(re.findall(rf"\b{re.escape(package)}_[\w.]*\w", path.read_text(encoding="utf-8")))
            self.assertLessEqual(named, set(release_files.names(package, version, systems)), path.name)
            self.assertLessEqual(set(release_files.packages(package, version, systems)), named, path.name)

    def test_a_release_has_files_for_the_systems_that_its_line_names(self):
        def systems(line, channel="stable"):
            return release_files.systems_of(channel, "0.0.1", f"# 0.0.1: macos\n{line}\n")
        self.assertEqual(release_files.names("a", "0.0.1", systems("0.0.1: linux")),
                         ["a_0.0.1_amd64.deb", "a_0.0.1_arm64.deb", "a_0.0.1_source.tar.gz", "a_0.0.1_sbom.cdx.json"])
        self.assertEqual(systems("preview-0.0.1: linux android", "preview"), ["linux", "android"])
        for line in ("", "0.0.10: linux", "0.0.1: windows", "0.0.1: linux linux", "preview-0.0.1: linux", "0.0.1: linux\n0.0.1: macos",
                     # Without a lasting key nobody could ever update it.
                     "0.0.1: linux android"):
            self.assertTrue(refused(systems, line), line)

    def test_what_does_not_belong_to_the_release_stays_out(self):
        package, version = generate_brand.settings("stable")[0]["package"], "0.0.1"
        with tempfile.TemporaryDirectory() as work:
            built, release = Path(work) / "built", Path(work) / "release"
            built.mkdir(), release.mkdir()
            for end in ("source.tar.gz", "sbom.cdx.json"):
                (release / f"{package}_{version}_{end}").write_text("x")
            for end in ("amd64.deb", "arm64.deb", "macos.dmg", "android.apk"):
                (built / f"{package}_{version}_{end}").write_text("x")
            command = [sys.executable, str(ROOT / "tool/release_files.py"), str(release), "stable", version, str(built)]
            self.assertEqual(subprocess.run(command, capture_output=True).returncode, 0)
            there = {path.name for path in release.iterdir()}
            self.assertEqual(there, {*release_files.names(package, version, ["linux"]), release_files.SUMS})
            self.assertNotEqual(subprocess.run(command, capture_output=True).returncode, 0)


class Android(unittest.TestCase):
    """An invented adb, whose services have a number that changes when they end."""
    ADB = """#!/bin/sh
cd "$(dirname "$0")"
case "$*" in
  "shell pidof system_server") [ ! -s services ] || cat services ;;
  "shell pm path android") exit 0 ;;
  "shell am start"*|install*)
    echo "$*" >>asked
    ends="$(cat ends)"
    [ "$ends" -gt 0 ] || exit "$(cat refuses)"
    echo $((ends - 1)) >ends
    echo $(($(cat services) + 1)) >services
    exit 224 ;;
esac
"""

    def ask(self, *question, ends=0, refuses=0, script="ask_android.sh"):
        with tempfile.TemporaryDirectory() as work:
            adb = Path(work) / "adb"
            adb.write_text(self.ADB)
            adb.chmod(0o755)
            for name, value in (("services", 700), ("ends", ends), ("refuses", refuses)):
                (Path(work) / name).write_text(f"{value}\n")
            done = subprocess.run(["sh", str(ROOT / "tool" / script), *question], capture_output=True, text=True,
                                  env={**os.environ, "ADB": str(adb), "ANDROID_PAUSE": "0"})
            return done.returncode, (Path(work) / "asked").read_text().splitlines(), done.stderr

    def test_what_works_is_asked_once(self):
        self.assertEqual(self.ask("shell", "am", "start", "-W"), (0, ["shell am start -W"], ""))

    def test_what_android_refuses_stays_refused(self):
        code, asked, said = self.ask("shell", "am", "start", refuses=7)
        self.assertEqual((code, len(asked)), (1, 1))
        self.assertIn("code 7", said)

    def test_it_is_asked_once_more_if_the_services_have_ended(self):
        code, asked, said = self.ask("shell", "am", "start", ends=1)
        self.assertEqual((code, len(asked)), (0, 2))
        self.assertIn("services have ended", said)

    def test_it_is_never_asked_a_third_time(self):
        code, asked, _ = self.ask("shell", "am", "start", ends=5)
        self.assertEqual((code, len(asked)), (224, 2))

    def test_a_package_is_installed_by_the_same_rule(self):
        self.assertEqual(self.ask("a.apk", ends=1, script="install_apk.sh")[:2], (0, ["install -r --no-streaming a.apk"] * 2))
        self.assertEqual(self.ask("a.apk", refuses=1, script="install_apk.sh")[0], 1)


if __name__ == "__main__":
    unittest.main()
