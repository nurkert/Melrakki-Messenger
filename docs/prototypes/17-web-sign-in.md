# Prototype 17: a service's page inside the app

**Verdict: open.** The criteria below were written on 27 December 2026, before any test.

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
