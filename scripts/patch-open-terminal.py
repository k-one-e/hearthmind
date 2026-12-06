"""Small fixes to the pinned Open Terminal, applied by setup.sh after every install (idempotent).

Run with Open Terminal's own Python. Exits non-zero if a patch no longer applies (e.g. after an
upgrade), so the installer can warn; already-applied patches are skipped.
"""
import pathlib
import sys

import open_terminal

PKG = pathlib.Path(open_terminal.__file__).parent

PATCHES = [
    # Local models pad replace_file_content with empty {target:"", replacement:""} entries; an empty
    # target "matches" everywhere, so the whole edit was rejected.
    ("main.py", "hearthmind: skip empty",
     "    for chunk in request.replacements:\n",
     "    for chunk in request.replacements:\n"
     "        if not chunk.target or chunk.target == chunk.replacement:\n"
     "            continue  # hearthmind: skip empty/no-op entries\n"),
    # The chat's @ file picker: with nothing typed, show recently changed files instead of the
    # shortest names (which were things like "C", "bin", "pip").
    ("main.py", "hearthmind: recent first",
     "                yield (rank, len(name), os.path.relpath(full_path, target).lower(), {\n",
     "                # hearthmind: recent first when nothing is typed\n"
     "                yield (rank, len(name) if query_lower else -info.st_mtime, os.path.relpath(full_path, target).lower(), {\n"),
    # Outside git repos the search walks every folder; skip virtual environments and dependency
    # caches so they don't flood the @ picker (inside git repos .gitignore already does this).
    ("utils/search.py", "hearthmind: skip dependency folders",
     "def walk_entries(fs, root, show_hidden=True):\n",
     "_HM_SKIP = {\"node_modules\", \"__pycache__\", \"site-packages\"}\n\n\n"
     "def _hm_skip_dir(directory, name):  # hearthmind: skip dependency folders\n"
     "    return name in _HM_SKIP or os.path.isfile(os.path.join(directory, name, \"pyvenv.cfg\"))\n\n\n"
     "def walk_entries(fs, root, show_hidden=True):\n"),
    ("utils/search.py", "and not _hm_skip_dir(",
     "                   and fs.is_path_allowed(os.path.join(directory, name))]\n",
     "                   and fs.is_path_allowed(os.path.join(directory, name))\n"
     "                   and not _hm_skip_dir(directory, name)]\n"),
]

failed = []
for rel, marker, old, new in PATCHES:
    path = PKG / rel
    text = path.read_text()
    if marker in text:
        continue
    if text.count(old) != 1:
        failed.append(f"{rel}: {marker}")
        continue
    path.write_text(text.replace(old, new))

if failed:
    print("Patches that no longer apply: " + "; ".join(failed), file=sys.stderr)
    sys.exit(1)
