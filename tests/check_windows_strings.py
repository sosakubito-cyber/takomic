"""Every L.T / L.F string in the Windows host must have an English entry in L.cs.
Usage: python tests/check_windows_strings.py"""
import glob
import io
import re
import sys
from pathlib import Path

root = Path(__file__).resolve().parent.parent / "windows" / "Takomic.Host"
use = re.compile(r'L\.[TF]\("((?:[^"\\]|\\.)*)"')
keys = set()
for f in glob.glob(str(root / "*.cs")):
    if f.endswith("L.cs"):
        continue
    keys.update(use.findall(io.open(f, encoding="utf-8").read()))
table = io.open(root / "L.cs", encoding="utf-8").read()
missing = sorted(k for k in keys if f'["{k}"]' not in table)
print(f"used {len(keys)}, missing {len(missing)}")
for m in missing:
    print("  ", m)
sys.exit(1 if missing else 0)
