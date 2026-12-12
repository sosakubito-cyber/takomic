"""Check both sides of the Windows translation table and its format arguments."""

import re
from pathlib import Path

root = Path(__file__).resolve().parents[1] / "windows" / "Takomic.Host"
literal = r'"((?:[^"\\]|\\.)*)"'
use = re.compile(r"L\.[TF]\(" + literal)
keys = {key for f in root.glob("*.cs") if f.name != "L.cs"
        for key in use.findall(f.read_text(encoding="utf-8"))}
entries = re.findall(r"\[" + literal + r"\]\s*=\s*" + literal, (root / "L.cs").read_text(encoding="utf-8"))
translations = dict(entries)
fields = re.compile(r"\{\d+[^}]*\}")
errors = {
    "missing": keys - translations.keys(),
    "unused": translations.keys() - keys,
    "wrong placeholders": {ja for ja, en in entries if sorted(fields.findall(ja)) != sorted(fields.findall(en))},
}
print(f"used {len(keys)}, translated {len(translations)}, duplicate keys {len(entries) - len(translations)}")
for reason, strings in errors.items():
    for text in sorted(strings):
        print(reason, text)
raise SystemExit(int(any(errors.values()) or len(translations) != len(entries)))
