#!/usr/bin/env python3
"""boot2commands.py - render an EdgeOS/Vyatta config.boot as `set` commands (one leaf per line).

    tools/boot2commands.py config/config.boot > config/config.commands

The router's own `show configuration commands` is authoritative; this is for reading and diffing a
config.boot offline (and for a configuration that is not on a router). Quoting imitates EdgeOS: values
with characters outside [A-Za-z0-9._/@+-] are single-quoted. Blocks without children are emitted as a
bare path (`set interfaces loopback lo`), as EdgeOS does."""
import re, shlex, sys

SAFE = re.compile(r"^[A-Za-z0-9._/@+-]+$")

def q(v):
    return v if SAFE.match(v) else "'" + v.replace("'", "'\\''") + "'"

def main(path):
    out, stack, children = [], [], [0]
    for raw in open(path, encoding="utf-8"):
        line = raw.strip()
        if not line or line.startswith("/*"):
            continue
        if line == "}":
            path_tokens = stack.pop()
            if children.pop() == 0:
                out.append("set " + " ".join(q(t) for t in sum(stack + [path_tokens], [])))
            continue
        children[-1] += 1
        opens = line.endswith("{")
        toks = shlex.split(line[:-1] if opens else line, posix=True)
        if opens:
            stack.append(toks)
            children.append(0)
        else:
            out.append("set " + " ".join(q(t) for t in sum(stack, []) + toks))
    if stack:
        sys.exit("unbalanced braces in " + path)
    print("\n".join(out))

if __name__ == "__main__":
    main(sys.argv[1])
