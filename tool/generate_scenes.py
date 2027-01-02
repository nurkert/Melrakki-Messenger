#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Writes the scene of the first start, brand/scenes/welcome.svg, as Dart paths for app_ui, with the closed eyes of
brand/scenes/locked.svg.

The sleeping fox in its bubble comes from the group "mark" of brand/app-icon.svg, with its gradients.
The files stay the single source: nothing is drawn here. What moves in the app keeps a list of its own: the four
lanes, the head, the near ear and the eyes. The hills go on beyond both edges, so that no window shows an end.
With --check, only compares."""
import math
import re
import subprocess
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TARGET = ROOT / "packages/app_ui/lib/src/scene/scenes.g.dart"
SVG = "{http://www.w3.org/2000/svg}"
TURNS = 4  # how often a hill is continued at each side, 1200 wide each time
LEFT, RIGHT, DEPTH = -1200 * TURNS, 1200 + 1200 * TURNS, 6000
SEEN_LANE = 900  # where the first lane ends in the drawing, before it goes on to the edge of any window


def mul(m, n):
    a, b, c, d, e, f = m
    g, h, i, j, k, l = n
    return (a * g + c * h, b * g + d * h, a * i + c * j, b * i + d * j, a * k + c * l + e, b * k + d * l + f)


def matrix(text):
    m = (1, 0, 0, 1, 0, 0)
    for name, args in re.findall(r"(\w+)\(([^)]*)\)", text or ""):
        v = [float(x) for x in re.split(r"[\s,]+", args.strip())]
        if name == "translate":
            m = mul(m, (1, 0, 0, 1, v[0], v[1] if len(v) > 1 else 0))
        elif name == "scale":
            m = mul(m, (v[0], 0, 0, v[1] if len(v) > 1 else v[0], 0, 0))
        elif name == "rotate":
            a = math.radians(v[0])
            turn = (math.cos(a), math.sin(a), -math.sin(a), math.cos(a), 0, 0)
            if len(v) == 3:
                turn = mul(mul((1, 0, 0, 1, v[1], v[2]), turn), (1, 0, 0, 1, -v[1], -v[2]))
            m = mul(m, turn)
        else:
            sys.exit(f"unknown transform {name}")
    return m


def arc(x1, y1, r, large, sweep, x2, y2):
    """A part of a circle as cubic curves."""
    dx, dy = (x1 - x2) / 2, (y1 - y2) / 2
    half = math.hypot(dx, dy)
    r = max(r, half)
    k = math.sqrt(max(0, r * r - half * half)) / half
    if large == sweep:
        k = -k
    cx, cy = k * dy + (x1 + x2) / 2, -k * dx + (y1 + y2) / 2
    start, end = math.atan2(y1 - cy, x1 - cx), math.atan2(y2 - cy, x2 - cx)
    turn = end - start
    if sweep and turn < 0:
        turn += 2 * math.pi
    if not sweep and turn > 0:
        turn -= 2 * math.pi
    steps = max(1, math.ceil(abs(turn) / (math.pi / 4) - 1e-9))
    part = turn / steps
    h = 4 / 3 * math.tan(part / 4) * r
    out = []
    for i in range(steps):
        a, b = start + i * part, start + (i + 1) * part
        ax, ay, bx, by = cx + r * math.cos(a), cy + r * math.sin(a), cx + r * math.cos(b), cy + r * math.sin(b)
        out.append(("C", [ax - h * math.sin(a), ay + h * math.cos(a), bx + h * math.sin(b), by - h * math.cos(b), bx, by]))
    return out


def commands(d):
    """As absolute M, L, C and Z only."""
    out, x, y, begin = [], 0, 0, (0, 0)
    for op, args in re.findall(r"([A-Za-z])([^A-Za-z]*)", d):
        v = [float(n) for n in re.findall(r"-?\d*\.?\d+", args)]
        size = {"M": 2, "L": 2, "H": 1, "V": 1, "C": 6, "A": 7, "Q": 4, "Z": 0}.get(op)
        if size is None:
            sys.exit(f"unknown command {op} in {d[:40]}")
        for i in range(0, len(v), size) if size else [0]:
            p = v[i:i + size]
            if op == "Z":
                out.append(("Z", []))
                x, y = begin
                continue
            if op == "A":
                out += arc(x, y, p[0], p[3], p[4], p[5], p[6])
            elif op == "Q":
                third = [(a + 2 * b) / 3 for a, b in ((x, p[0]), (y, p[1]), (p[2], p[0]), (p[3], p[1]))]
                out.append(("C", [*third, *p[2:]]))
            elif op in "HV":
                out.append(("L", [p[0], y] if op == "H" else [x, p[0]]))
            else:
                out.append((op, p))
            x, y = out[-1][1][-2:]
            if op == "M":
                begin = (x, y)
    return out


def moved(path, m):
    a, b, c, d, e, f = m
    return [(op, [v for i in range(0, len(p), 2) for v in
                  (a * p[i] + c * p[i + 1] + e, b * p[i] + d * p[i + 1] + f)]) for op, p in path]


def ellipse(e):
    cx, cy = float(e.get("cx")), float(e.get("cy"))
    rx, ry = (float(e.get("r")),) * 2 if e.tag == SVG + "circle" else (float(e.get("rx")), float(e.get("ry")))
    ring = commands("M1 0A1 1 0 0 1 0 1A1 1 0 0 1 -1 0A1 1 0 0 1 0 -1A1 1 0 0 1 1 0Z")
    return moved(ring, (rx, 0, 0, ry, cx, cy))


def beyond(path):
    """A hill from edge to edge, continued beyond both by turning its own line round the end point."""
    line = [path[0][1]] + [p for op, p in path if op == "C"]
    points = [line[0]] + [seg[i:i + 2] for seg in line[1:] for i in (0, 2, 4)]
    first, last = points[0], points[-1]
    if first[0] != 0 or last[0] != 1200:
        sys.exit("a hill has to reach from edge to edge")
    line = points
    for _ in range(TURNS):
        (x, y), (z, w) = line[0], line[-1]
        # The part at the edge, half a turn round the end point.
        near, far = line[:len(points)], line[-len(points):]
        line = ([[2 * x - a, 2 * y - b] for a, b in reversed(near)] + line[1:]
                + [[2 * z - a, 2 * w - b] for a, b in reversed(far)][1:])
    return [("M", line[0])] + [("C", line[i] + line[i + 1] + line[i + 2]) for i in range(1, len(line), 3)] + [
        ("L", [RIGHT, DEPTH]), ("L", [LEFT, DEPTH]), ("Z", [])]


class Shape:
    def __init__(self, path, tone, width=None, alpha=1.0, clips=()):
        self.path, self.tone, self.width, self.alpha, self.clips = path, tone, width, alpha, clips


def read(name):
    root = ET.parse(ROOT / f"brand/scenes/{name}.svg").getroot()
    ids = {e.get("id"): e for e in root.iter() if e.get("id")}
    return root, ids


def tone(value):
    m = re.fullmatch(r"var\((--scene-[\w-]+),#[0-9a-f]{6}\)", value)
    return m[1] if m else sys.exit(f"{value} is no scene colour")


def scale_of(m):
    return math.sqrt(abs(m[0] * m[3] - m[1] * m[2]))


def shapes(e, ids, m, style, clips, skip=()):
    """What [e] draws, in the order in which it is drawn, with every transform worked in."""
    if e in skip or e.tag in (SVG + "defs", SVG + "clipPath", SVG + "view"):
        return []
    style = {**style, **{k: v for k, v in e.attrib.items() if k in (
        "fill", "stroke", "stroke-width", "fill-opacity", "stroke-opacity", "stroke-linecap")}}
    if clip := e.get("clip-path"):
        inner = mul(m, matrix(e.get("transform")))
        area = ids[re.fullmatch(r"url\(#([\w-]+)\)", clip)[1]]
        (p,) = list(area)
        clips = (*clips, moved(commands(p.get("d")), mul(inner, matrix(p.get("transform")))))
    m = mul(m, matrix(e.get("transform")))
    if e.tag in (SVG + "g", SVG + "svg"):
        return [s for child in e for s in shapes(child, ids, m, style, clips, skip)]
    source = ids[e.get("href")[1:]] if e.tag == SVG + "use" else e
    if source.tag == SVG + "path":
        path = commands(source.get("d"))
    elif source.tag in (SVG + "ellipse", SVG + "circle"):
        path = ellipse(source)
    elif source.tag == SVG + "rect":
        return []  # The sky fills whatever there is.
    else:
        sys.exit(f"unknown element {source.tag}")
    out = []
    if style.get("fill", "none") != "none":
        out.append(Shape(moved(path, m), tone(style["fill"]), alpha=float(style.get("fill-opacity", 1)), clips=clips))
    if style.get("stroke", "none") != "none":
        out.append(Shape(moved(path, m), tone(style["stroke"]), float(style["stroke-width"]) * scale_of(m),
                         float(style.get("stroke-opacity", 1)), clips))
    return out


def one(found, what):
    return found[0] if len(found) == 1 else sys.exit(f"expected one {what}, found {len(found)}")


def welcome():
    root, ids = read("welcome")
    start = (1, 0, 0, 1, 0, 0)
    hills = [Shape(beyond(s.path), s.tone) for e in root if e.tag == SVG + "path"
             for s in shapes(e, ids, start, {}, ())]
    fox = one([e for e in root if e.tag == SVG + "g"], "fox")
    place = matrix(fox.get("transform"))
    strokes = one([e for e in fox if e.get("stroke-width")], "group of lanes")
    lanes = []
    for n in (1, 2, 3, 4):
        path = commands(ids[f"welcome-lane-{n}"].get("d"))
        if n == 1:
            if path[-1][1][0] != SEEN_LANE:
                sys.exit("the first lane ends elsewhere now")
            path.append(("L", [RIGHT - place[4], path[-1][1][1]]))
        lanes.append(Shape(moved(path, place), f"--scene-lane-{n}", float(strokes.get("stroke-width"))))
    cast = one([e for e in strokes if e.get("clip-path")], "shadow on the lanes")
    shade = shapes(cast, ids, place, {k: strokes.get(k) for k in ("fill", "stroke-width")}, ())
    # The head is the last group of the body and holds the eyes.
    body = [e for e in fox if e.tag == SVG + "g" and e is not strokes]
    head = one([g for b in body for g in b if g.tag == SVG + "g" and not g.get("clip-path")], "head")
    rest = [s for e in fox if e is not strokes for s in shapes(e, ids, place, {}, (), skip=(head,))]
    frame = mul(mul(place, matrix(one([b for b in body if head in list(b)], "body").get("transform"))),
                matrix(head.get("transform")))
    face = one([e for e in head if e.tag == SVG + "g"], "face")
    ink = {"fill": face.get("fill")}
    parts = [e for e in head if e.tag == SVG + "path"]
    ear = [s for e in parts[:2] for s in shapes(e, ids, start, {}, ())]
    skull = [s for e in parts[2:] for s in shapes(e, ids, start, {}, ())]
    eyes = [s for e in face if e.tag == SVG + "ellipse" for s in shapes(e, ids, start, ink, ())]
    nose = [s for e in face if e.tag == SVG + "path" for s in shapes(e, ids, start, ink, ())]
    if (len(eyes), len(nose), len(ear), len(skull)) != (2, 1, 2, 5):
        sys.exit("the head in welcome.svg is made of other parts now")
    return {"welcomeHills": hills, "welcomeLanes": lanes, "welcomeShade": shade, "welcomeBody": rest,
            "welcomeEar": ear, "welcomeHead": skull + nose, "welcomeEyes": eyes}, frame


def closed_eyes():
    """Of the sleeping fox with the same head, for the one that is awake and looks away."""
    root, ids = read("locked")
    start = (1, 0, 0, 1, 0, 0)
    lids = one([e for e in root.iter() if e.get("stroke-linecap") and e.get("fill") == "none"], "pair of lids")
    return {"closedEyes": shapes(lids, ids, start, {}, ())}


def gradient(e):
    """A gradient from point to point as Dart. Only plain colours, given in the units of the drawing."""
    if e.tag != SVG + "linearGradient" or e.get("gradientUnits") != "userSpaceOnUse" or e.get("gradientTransform"):
        sys.exit(f"{e.get('id')} is no plain gradient from point to point")
    x1, y1, x2, y2 = (number(float(e.get(k))) for k in ("x1", "y1", "x2", "y2"))
    colors = ", ".join(f"Color({hexed(stop.get('stop-color'))})" for stop in e)
    stops = ", ".join(str(float(stop.get("offset"))) for stop in e)
    return f"Gradient.linear(const Offset({x1}, {y1}), const Offset({x2}, {y2}), const [{colors}], const [{stops}])"


EYE = "#111827"


def mark():
    """The bubble with the sleeping fox, without sky and glow: every part as (path, colour or gradient, alpha, width of
    a line or None, whether it is cut at the bubble, whether it is an eye). And the bubble, and the tail in it."""
    root = ET.parse(ROOT / "brand/app-icon.svg").getroot()
    ids = {e.get("id"): e for e in root.iter() if e.get("id")}
    out = []

    def draw(e, style, is_inside):
        known = {"id", "d", "href", "transform", "fill", "stroke", "stroke-width", "stroke-linejoin", "opacity",
                 "clip-path", "cx", "cy", "rx", "ry"}
        if unknown := set(e.attrib) - known:
            sys.exit(f"the mark in app-icon.svg has {', '.join(sorted(unknown))}, which nobody draws")
        style = {**style, **{k: v for k, v in e.attrib.items() if k in ("fill", "stroke", "stroke-width")}}
        if e.tag == SVG + "g":
            if e.get("opacity") or e.get("transform"):
                sys.exit("a group in the mark of app-icon.svg fades or moves, which nobody draws")
            if e.get("clip-path") not in (None, "url(#inside)"):
                sys.exit("the mark in app-icon.svg is cut by something else now")
            for child in e:
                draw(child, style, is_inside or e.get("clip-path") is not None)
            return
        if e.tag not in (SVG + "path", SVG + "ellipse", SVG + "use"):
            sys.exit(f"unknown element {e.tag} in the mark of app-icon.svg")
        source = ids[e.get("href")[1:]] if e.tag == SVG + "use" else e
        m = matrix(e.get("transform"))
        path = moved(ellipse(source) if source.tag == SVG + "ellipse" else commands(source.get("d")), m)
        for kind, width in (("fill", None), ("stroke", float(style.get("stroke-width", 1)) * scale_of(m))):
            if (paint := style.get(kind, "none")) != "none":
                link = re.fullmatch(r"url\(#([\w-]+)\)", paint)
                if link and m != matrix(None):
                    sys.exit("a gradient in the mark of app-icon.svg is moved, which nobody draws")
                out.append((path, gradient(ids[link[1]]) if link else hexed(paint), float(e.get("opacity", 1)),
                            width, is_inside,
                            # The eyes are what is dark and leans: the scenes put them where the head has them.
                            style.get("fill") == EYE and e.get("transform") is not None))

    draw(ids["mark"], {}, False)
    if len({str(path) for path, *_, is_eye in out if is_eye}) != 2:
        sys.exit("the mark in app-icon.svg has other eyes now")
    return out, commands(ids["bubble"].get("d")), commands(ids["tail-side"].get("d"))


def hexed(value):
    m = re.fullmatch(r"#([0-9a-f]{3}|[0-9a-f]{6})", value or "")
    if not m:
        sys.exit(f"{value} is no plain colour")
    h = m[1] if len(m[1]) == 6 else "".join(c * 2 for c in m[1])
    return f"0xFF{h.upper()}"


def number(v):
    return f"{v:.2f}".rstrip("0").rstrip(".").replace("-0", "0") if abs(v) < 0.005 else f"{v:.2f}".rstrip("0").rstrip(".")


def dart(path):
    names = {"M": "moveTo", "L": "lineTo", "C": "cubicTo", "Z": "close"}
    return "Path()" + "".join(f"..{names[op]}({', '.join(map(number, p))})" for op, p in path)


def render():
    parts, frame = welcome()
    parts |= closed_eyes()
    areas = []
    for group in parts.values():
        for s in group:
            for c in s.clips:
                if c not in areas:
                    areas.append(c)
    out = ["// SPDX-License-Identifier: AGPL-3.0-or-later",
           "// Generated by tool/generate_scenes.py from brand/scenes and brand/app-icon.svg. Do not edit.",
           "import 'dart:ui';", "", "import 'scene_shape.dart';", ""]
    out += [f"final _area{i} = {dart(c)};" for i, c in enumerate(areas)]
    for name, group in parts.items():
        out += ["", f"final {name} = <SceneShape>["]
        for s in group:
            extra = ""
            if s.width:
                extra += f", width: {number(s.width)}"
            if s.alpha != 1:
                extra += f", alpha: {s.alpha}"
            if s.clips:
                extra += f", clips: [{', '.join(f'_area{areas.index(c)}' for c in s.clips)}]"
            out.append(f"SceneShape({dart(s.path)}, '{s.tone}'{extra}),")
        out.append("];")
    drawn, bubble, tail = mark()
    # The bubble touches its bounds only at points of its line, so they are the bounds.
    points = [p[i:i + 2] for op, p in bubble for i in range(0, len(p), 2)]
    left, top = min(x for x, _ in points), min(y for _, y in points)
    right, bottom = max(x for x, _ in points), max(y for _, y in points)
    out += ["", "/// The bubble around the sleeping fox. Its tail is the tip.", f"final markBubble = {dart(bubble)};",
            "", "/// Where the tail is, also a little beyond the bubble.", f"final markTail = {dart(tail)};",
            "", "/// The place of the bubble in its own units.",
            f"const markBounds = Rect.fromLTRB({', '.join(map(number, (left, top, right, bottom)))});",
            "", "/// The sleeping fox in its bubble, in the order in which it is drawn.",
            "final mark = <MarkPart>["]
    for path, paint, alpha, width, is_inside, is_eye in drawn:
        color = f"color: const Color({paint})" if paint.startswith("0x") else f"gradient: {paint}"
        extra = (f", alpha: {alpha}" if alpha != 1 else "") + (f", width: {number(width)}" if width else "")
        out.append(f"MarkPart({dart(path)}, {color}{extra}{', isInside: true' if is_inside else ''}"
                   f"{', isEye: true' if is_eye else ''}),")
    out.append("];")
    a, b, c, d, e, f = frame
    out += ["", "/// From the head of the fox, in which it turns, to the scene.",
            f"const headFrame = (x: {e:.3f}, y: {f:.3f}, scale: {scale_of(frame):.5f}, turn: {math.atan2(b, a):.5f});",
            "", "/// How far the first lane is drawn before it goes on beyond the edge.",
            f"const seenLaneEnd = {SEEN_LANE + 336}.0;"]
    return "\n".join(out) + "\n"


def main():
    code = subprocess.run(["dart", "format", "-o", "show", "--summary=none", "--language-version=3.12"],
                          input=render(), capture_output=True, text=True, check=True).stdout
    if "--check" in sys.argv:
        if not TARGET.exists() or TARGET.read_text(encoding="utf-8") != code:
            sys.exit("the scenes in app_ui are out of date; run python3 tool/generate_scenes.py")
        return
    TARGET.parent.mkdir(parents=True, exist_ok=True)
    TARGET.write_text(code, encoding="utf-8")


if __name__ == "__main__":
    main()
