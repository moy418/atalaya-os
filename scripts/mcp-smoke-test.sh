#!/usr/bin/env bash
# Usage: scripts/mcp-smoke-test.sh <token>
# Talks to the local Atalaya MCP endpoint: initialize, list tools, call status.
set -euo pipefail
TOKEN="${1:?pass the bearer token from the menu bar command}"
URL="http://127.0.0.1:47701/mcp"

headers=$(mktemp)
curl -s -D "$headers" "$URL" \
  -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
  -H "Accept: application/json, text/event-stream" \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"smoke-test","version":"1"}}}'
echo
SID=$(grep -i '^mcp-session-id:' "$headers" | awk '{print $2}' | tr -d '\r')
echo "session: $SID"

call() {
  curl -s "$URL" -H "Authorization: Bearer $TOKEN" -H "Content-Type: application/json" \
    -H "Mcp-Session-Id: $SID" -d "$1"
  echo
}
call '{"jsonrpc":"2.0","method":"notifications/initialized"}'
call '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' | head -c 600; echo "..."
call '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"status","arguments":{}}}'
rm -f "$headers"
