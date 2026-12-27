#!/usr/bin/env bash
set -euo pipefail
: "${PREFIX:?Run from Termux}"
bin="$PREFIX/bin"
stamp=$(date +%Y%m%d_%H%M%S)
for n in logrun cliprun termux-log-upload; do
  [ ! -e "$bin/$n" ] || cp -p "$bin/$n" "$bin/$n.bak-$stamp"
done

cat > "$bin/termux-log-upload" <<'PY'
#!/data/data/com.termux/files/usr/bin/python
import base64, json, os, re, sys, urllib.request, urllib.error
from pathlib import Path

REPO = ""
CONFIG = Path.home() / ".config/termux-diagnostics"
TOKEN = CONFIG / "token"
MAX = 900 * 1024

# Best-effort blocklist, not a guarantee of secret detection.
SENSITIVE = re.compile(
    r"(?i)(?:\b(?:github_pat_[\w]+|gh[pousr]_[\w]+|eyJ[\w-]+\.[\w-]+\.[\w-]+)"
    r"|-----BEGIN [^-]*PRIVATE KEY-----"
    r"|\b(?:authorization\s*[:=]\s*(?:bearer|basic)\s+\S+)"
    r"|\b(?:password|passwd|api[_-]?key|access[_-]?token|refresh[_-]?token|client[_-]?secret|pairing[_-]?code|token|username)\b[\s\"']*[:=][\s\"']*[^\s\"'<>{}]+"
    r"|https?://[^/\s]+:[^/\s]+@"
    r"|\badb\s+pair\b"
    r"|(?:[?&](?:username|password|token|api_key|key|auth|secret|payload)=))"
)

def request(token, method, path, body=None):
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(
        "https://api.github.com/repos/" + REPO + path,
        data=data, method=method, headers={
            "Authorization": "Bearer " + token,
            "Accept": "application/vnd.github+json",
            "Content-Type": "application/json",
            "User-Agent": "termux-diagnostics/1",
            "X-GitHub-Api-Version": "2022-11-28",
        })
    # Do not follow redirects with credentials.
    class NoRedirect(urllib.request.HTTPRedirectHandler):
        def redirect_request(self, *args, **kwargs):
            return None
    with urllib.request.build_opener(NoRedirect()).open(req, timeout=7) as res:
        return json.load(res)

def main():
    global REPO
    REPO = (CONFIG / "repo").read_text().strip()
    if not re.fullmatch(r"[A-Za-z0-9-]+/[A-Za-z0-9_.-]+", REPO):
        raise ValueError("invalid repository configuration; expected owner/repo")
    file = Path(sys.argv[1])
    if file.stat().st_size > MAX:
        raise ValueError("log exceeds 900 KiB; attach local file")
    raw = file.read_bytes()
    text = raw.decode("utf-8", errors="replace")
    if SENSITIVE.search(text):
        raise ValueError("possible credential or sensitive URL detected; local only")
    if not TOKEN.is_file():
        raise ValueError("GitHub token not configured")
    if TOKEN.stat().st_mode & 0o077:
        raise ValueError("token permissions must be 600")
    token = TOKEN.read_text().strip()
    if not token:
        raise ValueError("empty token")
    repo = request(token, "GET", "")
    if repo.get("private") is not True:
        raise ValueError("repository not private; upload refused")
    branch = repo.get("default_branch", "main")
    date = file.name[4:12]
    path = "logs/" + date + "/" + file.name
    response = request(token, "PUT", "/contents/" + path, {
        "message": "Add diagnostic log " + file.name,
        "content": base64.b64encode(text.encode()).decode(),
        "branch": branch,
    })
    url = response["content"]["html_url"]
    if not url.startswith("https://github.com/" + REPO + "/"):
        raise ValueError("unexpected URL")
    print(url)

if __name__ == "__main__":
    try:
        main()
    except urllib.error.HTTPError as ex:
        print(f"GitHub HTTP {ex.code}; local log retained", file=sys.stderr)
        sys.exit(1)
    except Exception as ex:
        print(f"Upload skipped or failed: {ex}", file=sys.stderr)
        sys.exit(1)
PY

cat > "$bin/logrun" <<'BASH'
#!/data/data/com.termux/files/usr/bin/bash
mode="${LOGRUN_MODE:-file}"
local_only="${LOGRUN_LOCAL:-0}"
if [ "${1:-}" = "--local" ]; then
    local_only=1
    shift
fi
if [ "$#" -eq 0 ]; then
    echo "Usage: $(basename "$0") [--local] <command> [arguments]"
    exit 1
fi

dir="$HOME/storage/downloads/TermuxLogs"
mkdir -p "$dir" || exit 1
file=$(mktemp "$dir/log_$(date +%Y%m%d_%H%M%S)_XXXXXX.txt") || exit 1
name=$(basename "$file")
public="/sdcard/Download/TermuxLogs/$name"

finish() {
    status=$?
    trap - EXIT
    trap '' INT TERM
    if [ "$status" -eq 130 ]; then
        printf '\n[Interrupted by user]\n' | tee -a "$file"
    elif [ "$status" -eq 143 ]; then
        printf '\n[Terminated]\n' | tee -a "$file"
    fi
    printf '\nExit code: %s\n' "$status" | tee -a "$file"
    if command -v am >/dev/null 2>&1; then
        am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE \
            -d "file://$public" >/dev/null 2>&1 || true
    fi
    size=$(wc -c < "$file")
    printf '\n[logrun] Saved: %s\n[logrun] Size: %s bytes\n' "$public" "$size"
    url=""
    if [ "$size" -gt 4096 ]; then
        if [ "$local_only" = 1 ]; then
            echo '[logrun] Local-only requested; attach file manually.'
        else
            echo '[logrun] Uploading oversized log to private GitHub repository...'
            url=$(timeout -k 2 18 termux-log-upload "$file") || url=""
            if [ -n "$url" ]; then
                printf '[logrun] GitHub: %s\n' "$url"
            else
                echo '[logrun] Upload unavailable; attach local file manually.'
            fi
        fi
    fi
    if [ "$mode" = clipboard ]; then
        if [ "$size" -le 4096 ]; then
            payload=$({ printf '```\n'; cat "$file"; printf '```\n'; } | base64 -w0)
            message="Full output"
        else
            payload=$({
                if [ -n "$url" ]; then
                    printf 'Full log (private GitHub): %s\n' "$url"
                else
                    printf 'Full log (attach manually): %s\n' "$public"
                fi
                printf 'Size: %s bytes\nExit code: %s\n' "$size" "$status"
                if [ "$status" -eq 130 ]; then
                    printf 'Interrupted by user.\n'
                fi
            } | base64 -w0)
            message="Log reference"
        fi
        printf '\033]52;c;%s\a' "$payload"
        printf '\n[cliprun] %s sent to clipboard.\n' "$message"
    fi
    exit "$status"
}
trap finish EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
{
    printf '$ '
    printf '%q ' "$@"
    printf '\n\n'
} | tee "$file"
"$@" 2>&1 | (
    trap '' INT TERM
    tee -a "$file"
)
status=${PIPESTATUS[0]}
exit "$status"
BASH

cat > "$bin/cliprun" <<'BASH'
#!/data/data/com.termux/files/usr/bin/bash
export LOGRUN_MODE=clipboard
exec logrun "$@"
BASH
chmod 700 "$bin/logrun" "$bin/cliprun" "$bin/termux-log-upload"
echo 'Installed cliprun/logrun with automatic GitHub fallback.'
