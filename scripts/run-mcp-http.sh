#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
exec .work/lex-mcp/bin/python tools/englishlex_mcp/server.py \
  --transport streamable-http \
  --host 127.0.0.1 \
  --port 8131 \
  --public-url https://english-mcp.vietlex.bond \
  --course \
    private/nce/nce.b01.r2.zip \
    private/nce/nce.b02.r2.zip \
    private/nce/nce.b03.r2.zip \
    private/nce/nce.b04.r2.zip \
  --state private/mcp
