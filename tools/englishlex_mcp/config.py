"""Print a mergeable Antigravity config without touching user settings."""
import json
import sys
from pathlib import Path

if len(sys.argv) < 2:
    sys.exit("Supply one or more course ZIPs or _preview.json files.")
server = Path(__file__).resolve().with_name("server.py")
sources = [str(Path(p).resolve(strict=True)) for p in sys.argv[1:]]
state = server.parents[2] / "private" / "mcp"
print(json.dumps({"mcpServers": {"englishlex": {
    "command": sys.executable,
    "args": [str(server), "--course", *sources, "--state", str(state)]
}}}, ensure_ascii=False, indent=2))
