#!/usr/bin/env python3
"""Decompile Brotato.pck (Godot 3.x, GDSC bytecode v13) into readable .gd text for REFERENCE ONLY.

Usage: python3 decompile_brotato.py <path/to/Brotato.pck> <out_dir>

Writes <out_dir>/<res path>.gd for every .gdc script (identifiers, constants and indentation are exact;
spacing is approximate, comments are gone) and copies text resources (.tscn/.tres/.gd/.cfg/.json).
The output is the game's copyrighted code: never commit it (keep it under a gitignored dir).
"""
import os
import struct
import sys

TK = """EMPTY IDENTIFIER CONSTANT SELF BUILT_IN_TYPE BUILT_IN_FUNC in == != < <= > >= and or not + - * / % << >> = += -= *= /= %= <<= >>= &= |= ^= & | ^ ~ if elif else for while break continue pass return match func class class_name extends is onready tool static export setget const var as void enum preload assert yield signal breakpoint remote sync master slave puppet remotesync mastersync puppetsync [ ] { } ( ) , ; . ? : $ -> NEWLINE PI TAU _ INF NAN ERROR EOF CURSOR""".split()
FUNCS = """sin cos tan sinh cosh tanh asin acos atan atan2 sqrt fmod fposmod posmod floor ceil round abs sign pow log exp is_nan is_inf is_equal_approx is_zero_approx ease decimals step_decimals stepify lerp lerp_angle inverse_lerp range_lerp smoothstep move_toward dectime randomize randi randf rand_range seed rand_seed deg2rad rad2deg linear2db db2linear polar2cartesian cartesian2polar wrapi wrapf max min clamp nearest_po2 weakref funcref convert typeof type_exists char ord str print printt prints printerr printraw print_debug push_error push_warning var2str str2var var2bytes bytes2var range load inst2dict dict2inst validate_json parse_json to_json hash Color8 ColorN print_stack get_stack instance_from_id len is_instance_valid deep_equal""".split()
TYPES = """null bool int float String Vector2 Rect2 Vector3 Transform2D Plane Quat AABB Basis Transform Color NodePath RID Object Dictionary Array PoolByteArray PoolIntArray PoolRealArray PoolStringArray PoolVector2Array PoolVector3Array PoolColorArray""".split()
FLOAT_COUNTS = {5: 2, 6: 4, 7: 3, 8: 6, 9: 4, 10: 4, 11: 6, 12: 9, 13: 12, 14: 4}


def u32(b, o):
    return struct.unpack("<I", b[o:o + 4])[0]


def read_pck(path):
    f = open(path, "rb")
    if f.read(4) != b"GDPC":
        sys.exit("not a Godot pck")
    f.read(16)
    f.read(64)
    count = struct.unpack("<I", f.read(4))[0]
    entries = {}
    for _ in range(count):
        n = struct.unpack("<I", f.read(4))[0]
        p = f.read(n).rstrip(b"\0").decode()
        off, size = struct.unpack("<QQ", f.read(16))
        f.read(16)
        entries[p] = (off, size)

    def rd(p):
        off, size = entries[p]
        f.seek(off)
        return f.read(size)

    return entries, rd


def dec_variant(b, o):
    t = u32(b, o)
    o += 4
    ty, fl = t & 0xFFFF, t >> 16
    if ty == 0:
        return "null", o
    if ty == 1:
        return ("true" if u32(b, o) else "false"), o + 4
    if ty == 2:
        if fl & 1:
            return str(struct.unpack("<q", b[o:o + 8])[0]), o + 8
        return str(struct.unpack("<i", b[o:o + 4])[0]), o + 4
    if ty == 3:
        if fl & 1:
            return repr(struct.unpack("<d", b[o:o + 8])[0]), o + 8
        return repr(round(struct.unpack("<f", b[o:o + 4])[0], 6)), o + 4
    if ty == 4:
        n = u32(b, o)
        o += 4
        s = b[o:o + n].decode("utf8", "replace")
        o += n + ((4 - n % 4) % 4)
        return '"' + s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n") + '"', o
    if ty in FLOAT_COUNTS:
        k = FLOAT_COUNTS[ty]
        v = struct.unpack("<%df" % k, b[o:o + 4 * k])
        return "%s(%s)" % (TYPES[ty], ", ".join(repr(round(x, 4)) for x in v)), o + 4 * k
    if ty == 15:
        n = u32(b, o)
        o += 4
        if n & 0x80000000:
            names = n & 0x7FFFFFFF
            subs = u32(b, o)
            o += 8
            parts = []
            for _ in range(names + subs):
                m = u32(b, o)
                o += 4
                parts.append(b[o:o + m].decode())
                o += m + ((4 - m % 4) % 4)
            return 'NodePath("%s")' % "/".join(parts), o
    if ty in (18, 19):
        n = u32(b, o) & 0x7FFFFFFF
        o += 4
        items = []
        for _ in range(n * (2 if ty == 18 else 1)):
            v, o = dec_variant(b, o)
            items.append(v)
        if ty == 19:
            return "[" + ", ".join(items) + "]", o
        return "{" + ", ".join("%s: %s" % (items[i], items[i + 1]) for i in range(0, len(items), 2)) + "}", o
    raise ValueError("unsupported variant type %d" % ty)


def decompile(b):
    _v, ni, nc, nl, nt = struct.unpack("<5I", b[4:24])
    o = 24
    idents, consts = [], []
    for _ in range(ni):
        n = u32(b, o)
        o += 4
        idents.append(bytes(x ^ 0xB6 for x in b[o:o + n]).split(b"\0")[0].decode("utf8", "replace"))
        o += n
    for _ in range(nc):
        s, o = dec_variant(b, o)
        consts.append(s)
    o += nl * 8
    out, line = [], []
    for _ in range(nt):
        if b[o] & 0x80:
            t = u32(b, o) & ~0x80
            o += 4
        else:
            t = b[o]
            o += 1
        kind, data = TK[t & 0xFF], t >> 8
        if kind == "IDENTIFIER":
            s = idents[data]
        elif kind == "CONSTANT":
            s = consts[data]
        elif kind == "SELF":
            s = "self"
        elif kind == "BUILT_IN_TYPE":
            s = TYPES[data]
        elif kind == "BUILT_IN_FUNC":
            s = FUNCS[data] if data < len(FUNCS) else "FUNC%d" % data
        elif kind == "NEWLINE":
            out.append("".join(line))
            line = ["\t" * data]
            continue
        elif kind == "EOF":
            break
        else:
            s = kind
        prev = line[-1] if line else ""
        if prev and not prev.endswith(("\t", "(", "[", ".", "$")) and s not in ("(", ")", "]", ",", ".", ":", "["):
            line.append(" ")
        line.append(s)
    out.append("".join(line))
    return "\n".join(out)


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    entries, rd = read_pck(sys.argv[1])
    root = sys.argv[2]
    ok = failed = copied = 0
    for p in entries:
        if p.endswith(".gdc"):
            try:
                text = decompile(rd(p))
                ok += 1
            except Exception as e:  # keep going: one odd constant must not lose the rest
                text = "# DECOMPILE FAILED: %r" % e
                failed += 1
            dest = os.path.join(root, p[len("res://"):-1])
        elif p.endswith((".tscn", ".tres", ".gd", ".cfg", ".json")):
            text = rd(p)
            if text[:4] in (b"RSRC", b"RSCC"):
                continue
            dest = os.path.join(root, p[len("res://"):])
            copied += 1
        else:
            continue
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        with open(dest, "wb" if isinstance(text, bytes) else "w") as fh:
            fh.write(text)
    print("scripts: %d ok, %d failed; text resources: %d -> %s" % (ok, failed, copied, root))


if __name__ == "__main__":
    main()
