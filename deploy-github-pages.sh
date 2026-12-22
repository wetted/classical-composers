#!/usr/bin/env bash
#
# deploy-github-pages.sh
# Deploys the Classical Composers site to GitHub Pages.
#
# Usage:
#   ./deploy-github-pages.sh [repo-name] [public|private]
#
#   repo-name   GitHub repository name (default: classical-composers)
#   visibility  public or private       (default: public)
#
# Authentication (either one):
#   1. GitHub CLI, logged in:      brew install gh && gh auth login
#   2. A personal access token:   export GITHUB_TOKEN=ghp_xxx
#      (classic token needs "repo" scope; fine-grained token needs
#       Contents: read/write, Pages: read/write, Administration: read/write)
#
# Re-running the script is safe: it updates the existing repo instead of
# failing, and re-enables Pages only if needed.

set -euo pipefail

REPO_NAME="${1:-classical-composers}"
VISIBILITY="${2:-public}"

cd "$(dirname "$0")"

log()  { printf '\033[0;33m==>\033[0m %s\n' "$*"; }
die()  { printf '\033[0;31mError:\033[0m %s\n' "$*" >&2; exit 1; }

# ---------------------------------------------------------------- auth check

AUTH_MODE=""
if command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
  AUTH_MODE="gh"
elif [[ -n "${GITHUB_TOKEN:-}" ]]; then
  AUTH_MODE="token"
else
  die "No GitHub authentication found.
Either install and log in to the GitHub CLI:
    brew install gh && gh auth login
Or export a personal access token:
    export GITHUB_TOKEN=ghp_xxxxxxxxxxxx"
fi

# ---------------------------------------------------------------- git setup

command -v git >/dev/null 2>&1 || die "git is not installed."

if [[ -z "$(git config user.name || true)" || -z "$(git config user.email || true)" ]]; then
  die "git identity is not configured. Run:
    git config --global user.name \"Your Name\"
    git config --global user.email \"you@example.com\""
fi

if [[ ! -d .git ]]; then
  log "Initializing git repository..."
  git init -b main >/dev/null 2>&1 || git init >/dev/null
  git checkout -B main >/dev/null 2>&1 || true
fi

BRANCH="$(git branch --show-current)"

if [[ -n "$(git status --porcelain)" ]]; then
  log "Committing local changes..."
  git add -A
  git commit -m "Deploy site to GitHub Pages" >/dev/null
fi

git rev-parse HEAD >/dev/null 2>&1 || die "Repository has no commits."

# ---------------------------------------------------------------- repo create / push

api() { # api METHOD PATH [JSON_BODY]
  local method="$1" path="$2" body="${3:-}"
  if [[ "$AUTH_MODE" == "gh" ]]; then
    if [[ -n "$body" ]]; then
      gh api -X "$method" "$path" --input - <<<"$body"
    else
      gh api -X "$method" "$path"
    fi
  else
    local args=(-sS -X "$method" -H "Accept: application/vnd.github+json"
                -H "Authorization: Bearer $GITHUB_TOKEN")
    [[ -n "$body" ]] && args+=(-H "Content-Type: application/json" -d "$body")
    curl "${args[@]}" "https://api.github.com$path"
  fi
}

jq_field() { # jq_field FIELD  (reads JSON on stdin)
  if command -v jq >/dev/null 2>&1; then
    jq -r ".$1 // empty"
  else
    python3 -c "import json,sys; d=json.load(sys.stdin); v=d.get('$1'); print('' if v is None else v)"
  fi
}

if [[ "$AUTH_MODE" == "gh" ]]; then
  OWNER="$(gh api user --jq .login)"
else
  OWNER="$(api GET /user | jq_field login)"
fi
[[ -n "$OWNER" ]] || die "Could not determine GitHub username."

if gh repo view "$OWNER/$REPO_NAME" >/dev/null 2>&1 || \
   [[ "$AUTH_MODE" != "gh" ]] && api GET "/repos/$OWNER/$REPO_NAME" | jq_field id | grep -q .; then
  log "Repository $OWNER/$REPO_NAME already exists — updating it."
  if ! git remote get-url origin >/dev/null 2>&1; then
    git remote add origin "https://github.com/$OWNER/$REPO_NAME.git"
  fi
  PUSH_URL="https://github.com/$OWNER/$REPO_NAME.git"
  if [[ "$AUTH_MODE" == "token" ]]; then
    PUSH_URL="https://x-access-token:${GITHUB_TOKEN}@github.com/$OWNER/$REPO_NAME.git"
  fi
  log "Pushing to GitHub..."
  git push "$PUSH_URL" "$BRANCH" >/dev/null 2>&1 \
    || git push --force "$PUSH_URL" "$BRANCH"
else
  log "Creating $VISIBILITY repository $OWNER/$REPO_NAME..."
  if [[ "$AUTH_MODE" == "gh" ]]; then
    gh repo create "$REPO_NAME" "--$VISIBILITY" --source=. --remote=origin --push
  else
    CREATED="$(api POST /user/repos "{\"name\":\"$REPO_NAME\",\"private\":$([[ "$VISIBILITY" == "private" ]] && echo true || echo false),\"auto_init\":false}" || true)"
    [[ -n "$(jq_field full_name <<<"$CREATED" 2>/dev/null || true)" ]] \
      || die "Could not create repository: $(jq_field message <<<"$CREATED" 2>/dev/null || echo unknown error)"
    if ! git remote get-url origin >/dev/null 2>&1; then
      git remote add origin "https://github.com/$OWNER/$REPO_NAME.git"
    fi
    PUSH_URL="https://github.com/$OWNER/$REPO_NAME.git"
    [[ "$VISIBILITY" == "private" ]] || PUSH_URL="https://x-access-token:${GITHUB_TOKEN}@github.com/$OWNER/$REPO_NAME.git"
    log "Pushing to GitHub..."
    git push -u "$PUSH_URL" "$BRANCH"
  fi
fi

# ---------------------------------------------------------------- enable Pages

log "Enabling GitHub Pages..."
PAGES_JSON="$(api GET "/repos/$OWNER/$REPO_NAME/pages" 2>/dev/null || true)"
if [[ "$(jq_field id <<<"$PAGES_JSON" 2>/dev/null || true)" != "" ]]; then
  log "Pages is already enabled."
else
  api POST "/repos/$OWNER/$REPO_NAME/pages" \
    "{\"source\":{\"branch\":\"$BRANCH\",\"path\":\"/\"}}" >/dev/null \
    || log "Note: could not enable Pages automatically (private repos require GitHub Pro). Continuing anyway."
fi

# ---------------------------------------------------------------- wait for build

SITE_URL="https://$OWNER.github.io/$REPO_NAME/"
log "Waiting for the site to go live (this can take a minute)..."

for i in $(seq 1 24); do
  STATUS="$(api GET "/repos/$OWNER/$REPO_NAME/pages" 2>/dev/null | jq_field status || true)"
  if [[ "$STATUS" == "built" ]]; then
    log "Site is live!"
    echo
    echo "   $SITE_URL"
    echo
    exit 0
  fi
  sleep 5
done

log "Pages build is still in progress. Check status here:"
echo "   https://github.com/$OWNER/$REPO_NAME/pages"
echo "   $SITE_URL"