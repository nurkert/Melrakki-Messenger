# SPDX-License-Identifier: AGPL-3.0-or-later
"""The two scenes of brand/scenes for the draft of the first start: the fox awake, with a head that turns, eyes that
close and lanes that get their colour, and asleep. The app gets the same from tool/generate_scenes.py."""
import re
from pathlib import Path

SCENES = Path(__file__).resolve().parents[2] / "brand/scenes"
SKY = '<rect x="-1200" y="-900" width="3600" height="1900" fill="var(--scene-sky)"/>'


def one(text, old, new):
    assert text.count(old) >= 1, old[:60]
    return text.replace(old, new, 1)


def load(name, id):
    text = re.sub(r"<view[^>]*/>", "", (SCENES / f"{name}.svg").read_text())
    # The hills go on beyond both edges.
    text = re.sub(r'd="M0 (\d+)C([^"]*?)V900H0Z"', r'd="M-1200 \1H0C\2H2400V2500H-1200Z"', text)
    return one(text, 'viewBox="0 0 1200 900" preserveAspectRatio="xMidYMax slice"',
               f'id="{id}" viewBox="0 0 1200 900" preserveAspectRatio="xMidYMin slice"')


def render():
    a = load("welcome", "awake")
    lanes = re.search(r'(<use href="#welcome-lane-4" stroke="[^"]*"/>.*?<use href="#welcome-lane-1" stroke="[^"]*"/>)', a, re.S)[1]
    a = one(a, lanes, "".join(f'<use href="#welcome-lane-{n}" stroke="var(--sky-lane-rest)"/>' for n in (4, 3, 2, 1))
            + "".join(f'<use href="#welcome-lane-{n}" class="lane" data-n="{n}" stroke="var(--scene-lane-{n})"/>' for n in (4, 3, 2, 1)))
    a = re.sub(r'(<path id="welcome-lane-\d")', r'\1 pathLength="100"', a)
    fade = lambda n, stops: f'<linearGradient id="{n}" x1="0" y1="0" x2="0" y2="1">' + "".join(
        f'<stop offset="{at}" stop-color="var(--{c})" stop-opacity="{o}"/>' for at, c, o in stops) + "</linearGradient>"
    defs = "<defs>" + fade("dawn", [(".1", "scene-sun", 0), (".8", "scene-sun", 1)]) + fade("ray", [
        ("0", "sky-aurora-high", 0), (".35", "sky-aurora-mid", ".55"), (".72", "sky-aurora-low", ".7"),
        (".93", "sky-aurora-foot", 1), ("1", "sky-aurora-foot", 0)]) + "</defs>"
    sky = (SKY + '<g class="stars"></g><g id="curtain"></g><g id="morning"><rect x="-1200" y="-300" width="3600" height="1100" '
           'fill="url(#dawn)"/><circle cx="830" cy="430" r="62" fill="var(--sky-sun-disc)"/></g>')
    a = re.sub(r'<rect width="1200" height="900"[^>]*/>', lambda _: defs + sky, a, count=1)
    a = one(a, '<g transform="translate(384 304) rotate(-3) scale(.61)">', '<g transform="translate(384 304) rotate(-3) scale(.61)"><g id="fhead">')
    ears = re.findall(r'<path fill="[^"]*" d="M-(?:66 -170|128 -152)[^>]*/>', a)
    a = one(a, ears[0], '<g id="earl">' + ears[0])
    a = one(a, ears[1], ears[1] + "</g>")
    eyes = re.search(r'<ellipse cx="-122".*?<ellipse cx="122"[^>]*/>', a, re.S)[0]
    lids = re.search(r'<path fill="none"[^>]*stroke-linecap="round"[^>]*/>', (SCENES / "locked.svg").read_text())[0]
    a = one(a, eyes, f'<g id="open">{eyes}</g>' + one(lids, "<path", '<path id="shut"'))
    nose = re.search(r'<path d="M0 188C24 188[^>]*/>\s*</g>', a)[0]
    a = one(a, nose, nose + "</g>")
    z = load("locked", "asleep")
    z = re.sub(r'<rect width="1200" height="900"[^>]*/>', lambda _: SKY + '<g class="stars"></g>', z, count=1)
    return a + z


def head():
    """The head of the fox by itself, from brand/app-icon.svg, without the crescent of light at its edge."""
    import xml.etree.ElementTree as ET
    ns = "{http://www.w3.org/2000/svg}"
    tree = ET.parse(SCENES.parent / "app-icon.svg").getroot()
    ids = {e.get("id"): e for e in tree.iter() if e.get("id")}
    (found,) = [g for g in tree.iter(ns + "g") for f in g if len(f.findall(ns + "ellipse")) == 2]
    clips = {}

    def draw(e):
        if e.tag == ns + "mask" or e.get("mask"):
            return ""
        if e.tag == ns + "g" and (clip := e.get("clip-path")):
            name = re.search(r"#([\w-]+)", clip)[1]
            clips[name] = ids[name][0].get("d")
        attributes = "".join(f' {k}="{v.replace("url(#", "url(#fox-")}"' for k, v in e.attrib.items())
        return f"<{e.tag[len(ns):]}{attributes}>" + "".join(map(draw, e)) + f"</{e.tag[len(ns):]}>"

    body = "".join(map(draw, found))
    areas = "".join(f'<clipPath id="fox-{k}"><path d="{d}"/></clipPath>' for k, d in clips.items())
    return f'<svg class="fx" viewBox="-322 -318 644 644" aria-hidden="true">{areas}{body}</svg>'
