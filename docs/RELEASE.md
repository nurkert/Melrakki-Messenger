# Making a release

GitHub builds a release from a tag and puts it into a draft. Publishing it, and every tag, is the maintainer's decision and work.

## Two kinds

| Tag | What it is |
|---|---|
| `v0.0.1`, `v0.1.0` and every other `v<version>` | The real app, whatever its number. The build refuses until `ids.yaml` has its final IDs |
| `preview-v0.0.1` and other `preview-v<version>` | An early preview: an app of its own with its own name, IDs and data (`preview_*` in `brand.yaml`, `ids-preview.yaml`). It stands beside the real app and shares nothing with it. Its IDs never change, or the people who have one lose what is in it |

`python3 tool/prepare_release.py v0.0.1` turns a checkout into the source of that release: version, name and IDs. Whoever builds from the source of a tag runs it first. The archive has no history, so `packaging/linux/build_deb.py` needs the date of the release there, as `SOURCE_DATE_EPOCH`. `flutter build … --dart-define=COMMIT=<commit>` lets the app say what it was built from, as in the workflow. Never commit what `prepare_release.py` changes.

## Before the tag

1. Write `docs/releases/<version>.md`, for a preview `docs/releases/preview-<version>.md`, in English and German: what works and what does not, by `docs/STATUS.md`. It becomes the text of the release. The app shows its beginning and the parts "What is new", "What works", "What is unfinished" and "What does not work" ("Was neu ist", "Was geht", "Was unfertig ist", "Was nicht geht") of its own version; `tool/generate_brand.py` takes them and refuses notes without one of these in both languages.
   Add its line to `docs/releases/systems.yaml`: for which systems it has files. The others are built and tried for a pull request, and stay out of the draft.
   A pull request tries the newest real release that has notes, and the newest preview as long as the permanent IDs are provisional.
2. Merge into `main` and wait for the checks.
3. Try it: run the workflow "Release" by hand. It does everything but the draft. Its artifact `release` holds the files, and `pictures-…` shows the window of the disk image in light and dark, and the app on both kinds of Mac and on Android. **Look at them.**
4. Install one file yourself.

## The tag

```sh
git tag -s v0.0.1 origin/main && git push origin v0.0.1
```

`-s` signs it and needs a key of yours; `-a` makes one without. After about an hour the draft stands under "Releases". A second run of the same tag replaces the draft, and stops if the release is public.

## Publishing

Read the draft, compare `SHA256SUMS` with the list on the page of the run, press "Publish". "Pre-release" is on for a preview and off for the real app; leave it so, because GitHub shows only the others as the latest release. Then run the workflow "Site" so that the website shows it.

## The files

The website finds them by the end of their names, so there is at most one of each. `docs/releases/systems.yaml` says which of the packages a release has, `tool/release_files.py` holds the names.

| File | For |
|---|---|
| `<package>_<version>_amd64.deb`, `<package>_<version>_arm64.deb` | Debian and Ubuntu |
| `<package>_<version>_macos.dmg` | macOS, both processors in one file |
| `<package>_<version>_android.apk` | Android, all processors in one file |
| `<package>_<version>_source.tar.gz` | The matching source |
| `<package>_<version>_sbom.cdx.json` | What it is made of, CycloneDX |
| `SHA256SUMS` | Checksums of all of them |

GitHub keeps the provenance: `gh attestation verify <file> --repo <owner>/<repository>`. It is written with the draft and goes into a public list, so whoever looks there sees names and checksums before the release is public.

## Signing

| System | Now | Later |
|---|---|---|
| macOS | "Ad hoc", which proves nobody. macOS asks once. The hardened runtime is on, so that no other program loads code into the app; without a certificate that needs the right `disable-library-validation` | Developer ID and notarization, see section 8 of the [plan](PLAN.md). Then that right goes |
| Android | A key that exists only during the build, so the next version cannot be installed over it | A key that the maintainer makes and keeps |
| Linux | The checksum | The key of the package repository |

No key lies in the repository, and none in its settings.

## Before the first .apk

Open. The real app has no `.apk` until this is done, and `tool/release_files.py` refuses one. CI goes on building and trying it. Nothing here is built yet.

Android installs an update only if its certificate is that of the version that is there, and [whoever loses the key can never update the app again](https://developer.android.com/studio/publish/app-signing). Today each build makes a key of its own.

1. **The maintainer makes the key,** once, with `keytool -genkeypair -keyalg RSA -keysize 4096 -validity 20000`, outside the repository, in a terminal of their own. Android advises at least 25 years. `keytool` asks for the password; it never stands in a command. Two copies, one of them not on that computer, and the password apart from both. Nobody else makes, sees or keeps it, also no assistant.
2. **Key and password go into the secrets of an environment** `release` on GitHub, which only tags `v*` may use and which asks the maintainer each time: `gh secret set <name> --env release < <file>`, never as an argument.
3. **The fingerprint of the certificate is no secret.** It goes into the repository.
4. **`release.yml` signs in a job of its own** that only a tag reaches. It runs `apksigner` on the finished file and no code of the repository, and compares the fingerprint (`apksigner verify --print-certs`). Pull requests go on with the throw-away key. The test in `tool/test_release_tools.py` that only the draft sees secrets has to name that job.
5. **Signature schemes:** [v2 for Android 7 and 8, v3 from Android 9](https://source.android.com/docs/security/features/apksigning/v3). v3 can exchange the key, but Android advises against using that on 12 and older, and the old key is needed for it: it does not help after a loss.
6. **To try, with a throw-away key:** an update over an installed older version keeps its data, and one with another key is refused.
7. Then take the refusal out of `systems_of` in `tool/release_files.py`, write `android` into the line of the release in `docs/releases/systems.yaml`, and say in its notes what a phone cannot do yet.

## Taking one back

1. Edit the release: put "Withdrawn", the reason and what people should do at the top, and delete the files. Keep the tag and the text, so that nobody has to guess.
2. Run the workflow "Site", so that the website stops offering it.
3. Correct it under the next number. Never put another file under a number that was public.
4. If it was a weakness, publish an advisory on GitHub as well.

**A stolen key** cannot happen yet, because there is none. If the GitHub account or a workflow was abused, treat all files since then as withdrawn, delete the tokens, and compare the files with the provenance and with a build from the source.

## The window of the disk image

`packaging/macos/draw_window.py` draws the picture from `brand/banner.svg`; run it again after a change there. `packaging/macos/build_dmg.py` puts it together without the Finder. Whether the Finder shows it as intended is seen only on GitHub, where `test_dmg.sh` opens it.
