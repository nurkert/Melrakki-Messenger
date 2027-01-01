# SPDX-License-Identifier: AGPL-3.0-or-later
# Only on a throwaway branch: takes one part of the drawing away.
import sys
p = 'packages/app_ui/lib/src/layers/app_place.dart'
s = open(p).read()
def sub(a, b, n=1):
    global s
    assert s.count(a) == n, (a, s.count(a))
    s = s.replace(a, b)
v = sys.argv[1]
if v == 'nolayer':
    sub('    if (shown < 1) {\n', '    if (shown < 0) {\n')
    sub('    if (shown < 1) canvas.restore();', '    if (shown < 0) canvas.restore();')
elif v == 'nosign':
    sub('    if (shown == 0) return;', '    if (shown >= 0) return;')
elif v == 'nofade':
    sub('    if (look.plain > 0) {', '    if (look.plain == 1) {')
else:
    assert v == 'base'
open(p, 'w').write(s)
