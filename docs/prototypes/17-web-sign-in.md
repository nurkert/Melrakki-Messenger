# Prototype 17: a service's page inside the app

**Verdict: go on macOS, iOS and Linux** with a small plugin of our own over the engine of the system. **Not on Android:** its WebView lets a page lead a frame, or a form, out of the listed domains without asking, and does not forget everything. There the plan's fallback holds, and so it does on Windows, where nothing is built yet. iOS has the same engine and the same calls as macOS. It was only built at first; since 28 December 2026 the window runs in a simulator, see "On an iPhone".

**Headers of requests** can be read on Linux and not on Apple systems. So the web sign-ins of LinkedIn and Discord work in the window on Linux alone. Both services have another way to sign in, which comes first.

**Corrected on the same day, while the window was built:** criterion 8 did not pass on macOS as it was tried here. In a program that may ask for the microphone, such as the app, WebKit lets the *system* ask first when a page wants it, before anybody is asked for the page. The small program of the prototype had no such right. The app now switches on the engine's lockdown mode for these pages, which has neither microphone nor camera; iOS 15 and macOS 12 do not have it and get no window. The mode also takes other parts away, see the proposals. The prototype's code is left as it was.

The criteria below were written on 27 December 2026, before any test, and are in a commit of their own. They are unchanged.

## Question

Can the web engine of each system show the sign-in page of a service in a window of the app, within the limits of section 3 of the plan ("Web sign-in"), with a small plugin of our own and no new package? And which values can be read there: cookies that scripts cannot see, and headers of requests, which the web sign-ins of LinkedIn and Discord need?

## Pass criteria

Everything runs against an invented service on this computer (`prototypes/web/service.py`). No page of a real service is opened.

| # | Criterion | Passes when |
|---|---|---|
| 1 | Profile of its own | A sign-in sees no cookie, no local storage, no database, no service worker and no stored answer of the one before it, or of the app |
| 2 | Nothing stays | After closing, the values and the cookies are in no file of the app or the engine. What lies on disk while the window is open, and after the process is killed, is written down |
| 3 | Protected cookies | A cookie with `HttpOnly` can be read with its name, for one address |
| 4 | Headers of requests | `Authorization` and a header with an invented name, set by `fetch` and by `XMLHttpRequest`, can be read, with the address of the request, without a script of ours in the page |
| 5 | Name of the browser | It can be set, and the one in use can be read |
| 6 | Navigations | Refused before a request leaves, if the address is outside the domains: a link, a script, a form with POST, an answer that leads on (after GET and after POST), plain HTTP, another scheme, `data:` |
| 7 | Frames | The same for a frame inside the page, also if an allowed address leads on to another one |
| 8 | New windows, downloads, permissions | None opens, is stored or is granted. Camera, microphone, place and notices are refused without a question of the system |
| 9 | Certificates | A certificate that the system does not trust ends the page. There is no way past it |
| 10 | Scripts | A script can run before those of the page, and one can return a result later, in the main frame only |
| 11 | Shown in the window of the app | Below an address that the app draws itself |

**Hard rule:** 1, 2, 3, 6, 7, 8 and 9 are the limits of the plan. A platform on which one of them cannot be kept does not get the window; the app knows that as a fact and leads to another device. Without 4 the window works, but only for pages that need no header. 5, 10 and 11 can have other ways, which are named then.

## Setup

`prototypes/web/`: `service.py` is an invented service (`www.service.test`) that tries 23 ways to lead out to `www.foreign.test`, and a proxy that knows no other host. It writes down every request, so what was refused in time is proven at the server and not by what the engine says. Three small programs show it, each with nothing but the engine: `darwin/main.swift`, `linux/main.cc`, `android/Main.java`.

| | Version | Where |
|---|---|---|
| macOS | 27.0.1, WebKit of the system, not in a sandbox | Development Mac |
| Linux | WebKitGTK 2.54.5 (`webkit2gtk-4.1`), Debian 13, arm64 | Container with Xvfb |
| Android | 17 (API 37), WebView 145.0.7632.218 | Emulator |
| iOS | 26.5, WebKit of the system | Simulator on GitHub, with the window of the app instead of a small program |
| Windows | | From Microsoft's documentation only |

## Results

"Yes" means that it ran. The column for iOS comes from the window of the app, the one for Windows says what the documentation promises.

| # | macOS | Linux | Android | iOS | Windows (not run) |
|---|---|---|---|---|---|
| 1 Profile of its own | Yes, `nonPersistent()` for each window | Yes, an ephemeral data manager for each | **No.** One profile for the whole app. After erasing cookies, storage and cache, the cache storage and the service worker of the last sign-in are still there | As macOS | A folder of its own, or InPrivate |
| 2 Nothing stays | Yes: no value in any file while the window is open, after closing, or after `kill -9` | Yes, the same; `strace` shows only the caches of fonts, graphics and GStreamer | **No.** While it is open, answers, storage and databases lie in plain files. After erasing, the cache storage stays | As macOS | Lies on disk until the folder is deleted, unless InPrivate |
| 3 Protected cookies | Yes | Yes | Yes, but without their domain | As macOS | Yes |
| 4 Headers of requests | **No.** Only those of a navigation | Yes, `sent-request` | Yes, `shouldInterceptRequest` | No | `WebResourceRequested` |
| 5 Name of the browser | Yes | Yes | Yes | As macOS | Yes |
| 6 Navigations | Yes, all 13 refused before a request left | Yes, all 13 | **No.** A form that is led on with 307 reaches the foreign server, with its content | As macOS | `NavigationStarting`, also for an answer that leads on |
| 7 Frames | Yes, all 8 | Yes, all 8 | **No.** A frame that is led on is not asked about: 3 of 8 left | As macOS | `FrameNavigationStarting`, the same |
| 8 Windows, downloads, permissions | Yes with lockdown mode, see the correction | Yes | Yes | As macOS | Events for each |
| 9 Certificates | Yes | Yes | Not tried with an unknown one; the documented default is to cancel | As macOS | Not looked at |
| 10 Scripts | Yes, both | Yes for the early one; the later one was tried with the window itself | Early ones need `androidx.webkit` | As macOS | Both |
| 11 In the window of the app | A platform view | No platform views in Flutter for Linux: the engine's widget lies over Flutter's | A platform view | A platform view | Needs composition into a texture |

The documentation of Android says the same: `shouldInterceptRequest` hears only of the first address and of none it leads on to, and `shouldOverrideUrlLoading` is not called for POST.

**What else was seen**

- WKWebView made outside of the main thread ends the process at once, without a crash report.
- On Linux, a question for cookies whose context goes meanwhile ends the process. The plugin keeps the context until the answer is there, and since 28 December 2026 until the question itself is gone: the cookie manager of WebKitGTK 2.52 looks into its context even while it goes. Before that, closing a window at such a moment ended the app, or let it stand still forever.
- The memory of a crashed process holds all values. Where a Linux system writes core files, one would lie on disk. The app does not change that setting; the threat model names it.
- The engine of Linux can put its processes into a sandbox (bubblewrap), which it leaves off by itself. Where the system does not allow one, asking for it ends the whole app. So the plugin first tries the same walls with nothing in them, and asks for the sandbox only if that works. In a container with more rights it does, and the process of the page then has a network of its own and a filter for calls of the system; in a plain container, and for users under the rule of Ubuntu 24.04 (`apparmor_restrict_unprivileged_userns`), it does not, and there the page opens without it. The Debian package of WebKitGTK brings both programs it needs.
- On Linux, GnuTLS as GLib uses it goes on with an earlier TLS session to the same host, for a few minutes and also from another window, and does not check its certificate again. It was checked when the session began, so nothing untrusted gets in, but the server can tell that two sign-ins came from the same app. It misled our test once: there the certificate had been taken on purpose before.
- WebView on Android loads nothing in the first seconds behind a proxy of the system. This concerns only the test.

## On an iPhone

Added on 28 December 2026. The window of the app ran in a simulator (iPhone SE, the smallest screen, iOS 26.5) against the invented service: the same tests as on macOS, and real fingers that press, type, turn the phone, leave the app and come back. `sh tool/test_web.sh iphone` does both, and CI does so for every change that can touch it.

The criteria hold as on macOS, headers of requests included: they cannot be read. Beyond that:

- **The name of the browser.** By default the engine of Apple leaves out `Version` and `Safari`, and many pages turn away a browser they do not know. The window now names itself as Safari does on the same system, as the engine of Linux does by itself. The engine is that of Safari.
- **Pages for a computer.** Some profiles, Instagram's among them, ask for the page of a computer. On a phone the window therefore names itself as a computer, as Safari does for "Request Desktop Website", and leaves the engine in its mode for phones, so that no page is drawn as wide as a computer. The invented page, which says that it fits any width, had the same width in both modes; what a page without that would look like was not tried.
- **Small letters.** iOS comes closer to a field with letters below 16 points and stays there. The page gets its size back when the keyboard goes.
- **Across.** Above the keyboard of a phone that lies across there is hardly more than one field. There the window has no edge around it.
- **Apps of the service.** The system can open the app of a service not only for a link, but also for what a form or a script leads on to. The window now loads every page of another host by itself, which never opens an app. A form that is itself sent to another host cannot be loaded that way.
- **Films.** iOS shows a film on the whole screen after a press on the page and asks nobody, so it lies over the address. The window closes it as soon as it opens; it can be seen for a moment.
- **Dragging.** Nothing can be dragged out of the page or dropped on it, no file of another app either.
- **Passwords.** iOS offers its password managers above the keys, as in any browser.
- **The clipboard.** A page that wants to read it makes the system show "Paste". Only a finger on that gives it away.
- **The picture for the app switcher** shows the cover of the app and nothing of the page. The keyboard is not part of the app and can be seen in it.
- **Fetching a code** from another app or a mail: the page stays with what was typed, its cookies and its store while the app is behind, and also while the app keeps it out of sight, as behind its lock. Nothing is loaded again.
- **Memory.** When iOS ends the process of the page meanwhile, or the one that keeps its cookies, the window says that the page has ended and offers a new beginning. WebKit tells the first by itself. For the second the window keeps a cookie of its own at an address that nobody can have, and misses it.

A simulator has no camera, no app of a service, no password manager with anything in it, and more memory than a phone. These need a real iPhone.

## What the questions stop, and what they do not

Asked for, and refused outside of the domains: every page and every frame, by a link, a script, a form or a server that leads on (302, 303, 307, 308). Also refused, on every host: plain HTTP, other schemes and so other apps, `data:` and `blob:` as a page, a port, a user name in the address, a dot behind the host, any other alphabet. Domains are compared by whole names, so `www.service.test.foreign.test` and `myservice.test` are strangers. New windows, downloads, the choice of a file, printing and the full screen are never given.

**Not asked for:** what a page of the service loads or sends by itself, which is pictures, scripts, `fetch`, beacons, WebSockets and what its service worker does. All of it may go to any address, as in every browser, so a page can pass on what is typed into it. The rules decide whose pages open, not what these do. What a script writes into a frame of its own page (`about:blank`, `about:srcdoc`) is part of that page.

On Linux nobody says whether a page or a frame wants to become `about:blank`. If it is the page, the window ends and says that it was led out.

## Own plugin or a package

| | Version, first and latest release | Licence, who | Native code it brings | Why not |
|---|---|---|---|---|
| **A plugin of our own** | | | None: engines of the systems. | |
| webview_flutter | 4.14.1, 2018 to July 2026 | BSD-3, Flutter team | None | No Linux, no Windows. A profile for each window and the refusal of frames would need changes in it |
| flutter_inappwebview | 6.1.5, 2019 to October 2024 | Apache-2.0, one maintainer | WebView2 loader on Windows | No stable release for two years; Linux is one beta of February 2026. Very large |
| desktop_webview_window | 0.4.3, 2021 to November 2026 | Apache-2.0, Mixin | WebView2 loader | A separate window, no Android or iOS |
| webview_windows | 0.4.0, 2021 to February 2024 | BSD-3, one maintainer | WebView2 loader | No release for almost three years |
| webview_cef | 0.7.0, 2022 to December 2026 | Apache-2.0, one maintainer | All of Chromium, whose fixes we would have to ship | Size and upkeep |

All dates are from pub.dev on 27 December 2026. No package keeps the hard rules by itself, and on Android none can, because all of them use the same WebView.

## Recommendation

- One package, `app_web`, with the calls of the prototype and no logic: every question goes to Dart, where `WebPage.allows` answers it.
- macOS and iOS: WKWebView. Linux: `webkit2gtk-4.1`, in a library of its own that is opened when the first page is. So the app starts as fast as before and also where the engine is missing; that is then a fact like the others, and the package only recommends it.
- Android and Windows: no window. The app knows it, says so before anything opens and leads to another device.
- What a system cannot read is known for each kind of value. If a page needs one that cannot be read, the window does not open at all: nobody signs in for nothing.
- Everything the plugin needs to reach the invented service (a proxy, one certificate) is compiled into debug builds only.

## Proposals for the maintainer

None of this is built. Each needs a yes.

1. **Headers on Apple systems.** A script of ours, started before those of the page, could listen to `fetch` and `XMLHttpRequest`. That is how other programs do it. The plan allows only scripts from the API of a confirmed bridge, and the page can see and deceive such a script. Without it, LinkedIn and Discord have no web sign-in on a Mac or an iPhone. The same question stands for values in the local storage; no profile needs one today.
2. **Android.** Either it stays with another device, or two exceptions are accepted: no frames at all, which breaks some security checks, and one request that can leave when a form is led on with 307. It would also need `androidx.webkit` (Apache-2.0, Google) for profiles that can be deleted. Another way is an engine of our own such as GeckoView, which is large and has to be kept up to date by us.
3. **Windows.** WebView2 keeps the rules by its documentation. It needs Microsoft's SDK with its loader, a new package, and a computer with Windows to try it on.
4. **Security checks from elsewhere.** Services often show a check in a frame of another company. The window refuses it and says which address it was. A list of its own for such frames in the profile would allow it.

5. **Lockdown mode on Apple systems.** It keeps the microphone away, and with it go fast scripts, WebGL and some storage. A service that needs these would not work in the window. The only other public way is to let the system ask, which breaks criterion 8.

6. **The sandbox on Ubuntu.** Ubuntu allows it to programs that a profile of AppArmor names; browsers bring such a profile. Our package could bring one too. Until then the page has no sandbox there. The other choice is to open no page where there is no sandbox, which would take the window from most users of Ubuntu.

## Not tested

- Windows. On iOS a real iPhone: only a simulator was used.
- Any real service. Whether their pages accept these engines is for the maintainer to try.
- Passkeys. `hasPasskeys` stays false.
- x86-64 on Linux, Wayland, and versions of WebKitGTK other than the one above.
