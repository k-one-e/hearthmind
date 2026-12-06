"""Small fixes to the pinned Open WebUI, applied by setup.sh after every install (idempotent).

Run with Open WebUI's own Python. Exits non-zero if a patch no longer applies (e.g. after an
upgrade), so the installer can warn; already-applied patches are skipped.
"""
import pathlib
import sys

import open_webui

PKG = pathlib.Path(open_webui.__file__).parent

PATCHES = [
    # qwen3-coder sometimes writes a sentence, then its XML tool call without the opening
    # <tool_call> tag, so Ollama returns the call as plain text. Open WebUI's recovery only accepted
    # messages made of nothing but calls; also accept prose before them and stray </tool_call> tags,
    # unless the calls sit inside an open ``` code block (then they are examples, not calls).
    ("utils/tool_calling.py", "hearthmind: tolerant recovery",
     "def recover_tool_calls(text, allowed_names):\n",
     "def recovered_prefix(text):  # hearthmind: tolerant recovery\n"
     "    match = _CALL_BLOCK.search(text) if isinstance(text, str) else None\n"
     "    return text[: match.start()].strip() if match else ''\n"
     "\n"
     "\n"
     "def recover_tool_calls(text, allowed_names):\n"
     "    first = _CALL_BLOCK.search(text) if isinstance(text, str) else None\n"
     "    if first:\n"
     "        if text[: first.start()].count('```') % 2:\n"
     "            return []\n"
     "        text = text[first.start():]\n"
     "        if '<tool_call>' not in text:\n"
     "            text = text.replace('</tool_call>', '')\n"),
    # Qwen's XML format puts each value on its own lines; drop one newline on each side like Ollama.
    ("utils/tool_calling.py", "hearthmind: trim value",
     "                    arguments[parameter[1]] = parameter[2]\n",
     "                    value = parameter[2]  # hearthmind: trim value\n"
     "                    value = value[1:] if value.startswith('\\n') else value\n"
     "                    arguments[parameter[1]] = value[:-1] if value.endswith('\\n') else value\n"),
    # Keep that sentence visible instead of dropping all text when calls are recovered.
    ("utils/middleware.py", "hearthmind: keep prose",
     "                            response_tool_calls = recovered\n"
     "                            output = [item for item in output if item not in text_items]\n",
     "                            response_tool_calls = recovered\n"
     "                            from open_webui.utils.tool_calling import recovered_prefix  # hearthmind: keep prose\n"
     "                            prefix = recovered_prefix(text)\n"
     "                            if prefix and text_items:\n"
     "                                text_items[0]['content'] = [{'type': 'output_text', 'text': prefix}]\n"
     "                                text_items = text_items[1:]\n"
     "                            output = [item for item in output if item not in text_items]\n"),
    # In Auto approval mode, models that don't label their calls (qwen3-coder) made every call ask
    # for approval, even reading a file. The coding agent's read-only tools never need approval;
    # writes, commands and reading the user's own terminal still do.
    ("utils/tool_permissions.py", "hearthmind: read-only tools",
     "def approval_required_from_call(call, tool):\n",
     "_HM_READ_ONLY = {  # hearthmind: read-only tools\n"
     "    'get_info', 'list_files', 'read_file', 'display_file', 'grep_search', 'match_files',\n"
     "    'search_files', 'glob_search', 'list_processes', 'get_process_status',\n"
     "}\n"
     "\n"
     "\n"
     "def approval_required_from_call(call, tool):\n"
     "    if tool.get('type') == 'terminal' and call.get('name') in _HM_READ_ONLY:\n"
     "        call['permission_review'] = {'engine': '', 'required': False}\n"
     "        return False\n"),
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
