"""Copies the Core ML package with one fixed picture width instead of eight to choose from. For build.sh.

    python3 fixed.py Ketab.mlpackage new.mlpackage 512

On macOS 26, Apple's processor library (BNNS) crashes with sizes that are open until a line is read, on Intel and Apple
Silicon. With fixed sizes the same network works everywhere. Only the sizes in the description change, never the weights.
Needs nothing but Python; the few lines below read and write as much protobuf as this takes."""
import shutil
import sys
from pathlib import Path


def number(d, i):
    r = s = 0
    while True:
        b = d[i]
        i += 1
        r |= (b & 127) << s
        s += 7
        if b < 128: return r, i


def coded(n):
    o = b""
    while n > 127:
        o += bytes([n & 127 | 128])
        n >>= 7
    return o + bytes([n])


def parse(d):   # [field, kind, value]
    i, out = 0, []
    while i < len(d):
        k, i = number(d, i)
        kind = k & 7
        if kind == 0: v, i = number(d, i)
        else:
            if kind == 2: n, i = number(d, i)
            else: n = {1: 8, 5: 4}[kind]
            v = d[i:i + n]
            i += n
        out.append([k >> 3, kind, v])
    return out


def build(fields):
    return b"".join(coded(f << 3 | k) + (coded(v) if k == 0 else (coded(len(v)) if k == 2 else b"") + v) for f, k, v in fields)


def edit(d, path, change):   # change(bytes) for every message at the end of the path of field numbers
    if not path: return change(d)
    fields = parse(d)
    for x in fields:
        if x[0] == path[0] and x[1] == 2: x[2] = edit(x[2], path[1:], change)
    return build(fields)


def fix(spec, width):
    now = width   # what an open size is at this point of the network
    left = 0

    def tensor(b):
        nonlocal left
        fields = parse(b)
        for x in fields:
            if x[0] == 3 and parse(x[2])[0][0] == 2:   # a dimension: 1 fixed, 2 open
                x[2] = build([[1, 2, build([[1, 0, now]])]])
                left += 1
        return build(fields)

    def value(b): return edit(b, [2, 1], tensor)

    def operation(b):
        nonlocal now
        name = next((parse(v)[0][2] for f, _, v in parse(b) if f == 3), b"")
        if name == b"input_3": now = width // 2    # the two convolutions that halve the width
        if name == b"input_15": now = width // 4
        return edit(b, [3], value)

    def function(b):
        b = edit(edit(b, [1], value), [3, 2, 3], operation)
        return build([x for x in parse(b) if not (x[0] == 4 and b"FlexibleShape" in x[2])])

    def feature(b):   # the same in the list of inputs
        if parse(b)[0][2] != b"image": return b
        shape = b"".join(coded(n) for n in (1, 1, 48, width))
        return edit(b, [3, 5], lambda a: build([[1, 2, shape] if x[0] == 1 else x for x in parse(a) if x[0] != 21]))

    spec = edit(edit(spec, [502, 2, 2], function), [2, 1], feature)
    if left < 100: sys.exit(f"only {left} open sizes found: this is not the network this was written for")
    return spec


def main():
    if len(sys.argv) != 4: sys.exit(__doc__)
    source, out, width = Path(sys.argv[1]), Path(sys.argv[2]), int(sys.argv[3])
    if out.exists(): sys.exit(f"{out} is there already")
    shutil.copytree(source, out)
    spec = out / "Data/com.apple.CoreML/model.mlmodel"
    spec.write_bytes(fix(spec.read_bytes(), width))


if __name__ == "__main__": main()
