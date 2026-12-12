"""Writes dart_defines.json from environment variables set by CI secrets.

Only non-empty values are written, so a missing secret just leaves that
setting blank in the build (the app then explains what is missing).
Usage: python3 tool/write_dart_defines.py dart_defines.json
"""
import json
import os
import sys

KEYS = (
    "SHEET_ID",
    "GOOGLE_WEB_CLIENT_ID",
    "GOOGLE_DESKTOP_CLIENT_ID",
    "GOOGLE_DESKTOP_CLIENT_SECRET",
)

defines = {k: os.environ[k] for k in KEYS if os.environ.get(k)}
with open(sys.argv[1], "w", encoding="utf-8") as f:
    json.dump(defines, f)
print("dart defines set:", ", ".join(sorted(defines)) or "none")
