#!/usr/bin/env python3
"""Writes ios/CuePhone/CueIconPaths.swift from the web app's icons and logo.

The iPhone app draws the same icons as the web app. This reads their paths
from web/src/components/Icon.tsx and CueWordmark.tsx and writes them as
plain moves, lines and curves, which CueIcon.swift draws. Run it again when
an icon changes:  python3 tools/apple/phone_icons.py
"""
import math
import pathlib
import re

ROOT = pathlib.Path(__file__).resolve().parents[2]
TOKENS = re.compile(r"[A-Za-z]|[-+]?(?:\d+\.\d*|\.\d+|\d+)(?:[eE][-+]?\d+)?")
COUNT = {"M": 2, "L": 2, "H": 1, "V": 1, "C": 6, "S": 4, "Q": 4, "T": 2, "A": 7, "Z": 0}


def arc(x1, y1, rx, ry, turn, large, sweep, x2, y2):
    """An SVG arc as cubic curves (the SVG spec's centre conversion)."""
    if (x1, y1) == (x2, y2):
        return []
    rx, ry = abs(rx), abs(ry)
    if rx == 0 or ry == 0:
        return [(x1, y1, x2, y2, x2, y2)]
    phi = math.radians(turn)
    c, s = math.cos(phi), math.sin(phi)
    dx, dy = (x1 - x2) / 2, (y1 - y2) / 2
    px, py = c * dx + s * dy, -s * dx + c * dy
    grow = (px / rx) ** 2 + (py / ry) ** 2
    if grow > 1:
        rx, ry = rx * math.sqrt(grow), ry * math.sqrt(grow)
    top = (rx * ry) ** 2 - (rx * py) ** 2 - (ry * px) ** 2
    k = math.sqrt(max(0, top / ((rx * py) ** 2 + (ry * px) ** 2))) * (-1 if large == sweep else 1)
    cxp, cyp = k * rx * py / ry, -k * ry * px / rx
    cx, cy = c * cxp - s * cyp + (x1 + x2) / 2, s * cxp + c * cyp + (y1 + y2) / 2
    a = math.atan2((py - cyp) / ry, (px - cxp) / rx)
    d = math.atan2((-py - cyp) / ry, (-px - cxp) / rx) - a
    if sweep and d < 0:
        d += 2 * math.pi
    if not sweep and d > 0:
        d -= 2 * math.pi
    n = max(1, math.ceil(abs(d) / (math.pi / 2) - 1e-9))
    step = d / n
    t = 4 / 3 * math.tan(step / 4)

    def at(x, y):
        return c * rx * x - s * ry * y + cx, s * rx * x + c * ry * y + cy
    out = []
    for i in range(n):
        p, q = a + i * step, a + (i + 1) * step
        out.append(at(math.cos(p) - t * math.sin(p), math.sin(p) + t * math.cos(p))
                   + at(math.cos(q) + t * math.sin(q), math.sin(q) - t * math.cos(q))
                   + at(math.cos(q), math.sin(q)))
    return out


def flat(path):
    """The path as absolute M, L, C and Z only."""
    tokens = []
    for t in TOKENS.findall(re.sub(r"([aA])([^a-zA-Z]*)", flags, path)):
        tokens.append(t)
    out, i, cmd = [], 0, ""
    x = y = sx = sy = 0.0
    last = None  # the last curve's control point, for S and T
    while i < len(tokens):
        if tokens[i].isalpha():
            cmd = tokens[i]
            i += 1
        up, rel = cmd.upper(), cmd.islower()
        v = [float(t) for t in tokens[i:i + COUNT[up]]]
        i += COUNT[up]
        ox, oy = (x, y) if rel else (0, 0)
        kept = None
        if up == "Z":
            out.append("Z")
            x, y = sx, sy
        elif up in "ML":
            x, y = v[0] + ox, v[1] + oy
            out.append(("M" if up == "M" else "L", x, y))
            if up == "M":
                sx, sy = x, y
                cmd = "l" if rel else "L"
        elif up == "H":
            x = v[0] + ox
            out.append(("L", x, y))
        elif up == "V":
            y = v[0] + oy
            out.append(("L", x, y))
        elif up == "A":
            ex, ey = v[5] + ox, v[6] + oy
            for part in arc(x, y, v[0], v[1], v[2], v[3] != 0, v[4] != 0, ex, ey):
                out.append(("C", *part))
            x, y = ex, ey
        else:
            p = [n + (ox if k % 2 == 0 else oy) for k, n in enumerate(v)]
            if up in "ST":
                first = (2 * x - last[0], 2 * y - last[1]) if last else (x, y)
                p = [*first, *p]
            if up in "QT":
                qx, qy, ex, ey = p
                kept = (qx, qy)
                p = [x + 2 / 3 * (qx - x), y + 2 / 3 * (qy - y), ex + 2 / 3 * (qx - ex), ey + 2 / 3 * (qy - ey), ex, ey]
            else:
                kept = (p[2], p[3])
            out.append(("C", *p))
            x, y = p[4], p[5]
        last = kept
    return " ".join("Z" if o == "Z" else o[0] + " " + " ".join(f"{n:.3f}".rstrip("0").rstrip(".") for n in o[1:]) for o in out)


def flags(m):
    """Arc flags may be written without spaces ("a2 2 0 012 2"): split them."""
    number = r"\s*,?\s*([-+]?(?:\d+\.\d*|\.\d+|\d+))"
    one = re.compile(number * 3 + r"\s*,?\s*([01])\s*,?\s*([01])" + number * 2)
    return m.group(1) + " " + " ".join(" ".join(a.groups()) for a in one.finditer(m.group(2))) + " "


def main():
    icons = dict((a or b, p) for a, b, p in re.findall(
        r"^  (?:'([\w-]+)'|([\w]+)): *\n? *'([^']+)',", (ROOT / "web/src/components/Icon.tsx").read_text(), re.M))
    mark, word = re.findall(r'<path d="([^"]+)"', (ROOT / "web/src/components/CueWordmark.tsx").read_text())
    icons["skip-back-arrow"] = "M3 12a9 9 0 1 0 3-6.7L3 8M3 3v5h5"
    lines = [
        "// Written by tools/apple/phone_icons.py from the web app's icons",
        "// (web/src/components/Icon.tsx) and logo. Don't edit it by hand.",
        "",
        "enum CueIconPaths {",
        "    // The logo's mark and the word beside it, in a 652 by 256 box.",
        f'    static let mark = "{flat(mark)}"',
        f'    static let word = "{flat(word)}"',
        "",
        "    // The icons, each in a 24 by 24 box, drawn as lines 2 wide.",
        "    static let all: [String: String] = [",
        *[f'        "{n}": "{flat(p)}",' for n, p in sorted(icons.items())],
        "    ]",
        "}",
    ]
    (ROOT / "ios/CuePhone/CueIconPaths.swift").write_text("\n".join(lines) + "\n")
    print(len(icons), "icons")


if __name__ == "__main__":
    main()
