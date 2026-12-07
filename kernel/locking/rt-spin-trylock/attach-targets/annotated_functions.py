#!/usr/bin/env python3
# SPDX-License-Identifier: MPL-2.0
"""List the functions whose declaration or definition carries a lock
context annotation that lets them return with a different set of held
locks: __acquires, __releases, __cond_acquires, __acquires_ret and their
_shared forms.  The kernel's convention, checked by sparse and, in the
files that set CONTEXT_ANALYSIS, by Clang's context analysis, is that every
other function returns holding exactly the locks it was called with.

usage: annotated_functions.py <linux tree>
       (writes name<TAB>file:line<TAB>annotation text)
"""
import os
import re
import sys

ANN = re.compile(r"\b__(?:cond_)?(?:acquires|releases)(?:_ret|_shared(?:_ret)?)?\b")
SKIP_DIRS = {"tools", "Documentation", "samples", "scripts", ".git"}
NOT_NAME = {"if", "for", "while", "switch", "return", "sizeof", "typeof", "__typeof__",
            "__attribute__", "__printf", "__scanf", "__aligned", "__section", "__must_check",
            "__acquire", "__release", "__releases", "__acquires", "__cond_acquires",
            "__must_hold", "__no_context_analysis", "__rq_lockp", "__alloc_size",
            "__nocfi", "noinline", "__noreturn", "asmlinkage", "__visible"}
IDENT = re.compile(r"\b([A-Za-z_]\w*)\s*\(")


def main():
    root = sys.argv[1]
    seen = {}
    for d, dirs, files in os.walk(root):
        rel = os.path.relpath(d, root)
        if rel.split(os.sep)[0] in SKIP_DIRS:
            dirs[:] = []
            continue
        for fn in files:
            if not fn.endswith((".c", ".h")):
                continue
            p = os.path.join(d, fn)
            try:
                lines = open(p, errors="replace").read().split("\n")
            except OSError:
                continue
            for i, l in enumerate(lines):
                if not ANN.search(l) or l.lstrip().startswith(("#", "*", "/*", "//")):
                    continue
                # The statement this annotation belongs to: back to the last
                # line that ends a statement or a block.
                j = i
                while j > 0 and not re.search(r"[;{}]\s*$|^\s*$|^#|\*/\s*$", lines[j - 1]) and i - j < 6:
                    j -= 1
                text = " ".join(lines[j:i + 1])
                head = text[:ANN.search(text).start()]
                if re.match(r"\s*(DECLARE|DEFINE)_", head) or "(" not in head:
                    continue
                # The annotations of the declaration: this line and the
                # annotation lines right after it.
                k = i
                ann = [l.strip()]
                while k + 1 < len(lines) and ANN.search(lines[k + 1]) and k - i < 4:
                    k += 1
                    ann.append(lines[k].strip())
                for m in IDENT.finditer(head):
                    n = m.group(1)
                    if n not in NOT_NAME and not n.isupper():
                        a = " ".join(" ".join(ann)[ANN.search(" ".join(ann)).start():].split())
                        prev = seen.get(n)
                        loc = f"{os.path.relpath(p, root)}:{i + 1}"
                        if prev is None:
                            seen[n] = (loc, a)
                        elif a not in prev[1]:
                            seen[n] = (prev[0], prev[1] + " | " + a)
                        break
    for n in sorted(seen):
        print(f"{n}\t{seen[n][0]}\t{seen[n][1]}")


if __name__ == "__main__":
    main()
