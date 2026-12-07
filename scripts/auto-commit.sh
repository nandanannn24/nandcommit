#!/usr/bin/env bash
set -euo pipefail

# Prevent external env variables from forging or backdating commit history.
unset GIT_AUTHOR_DATE GIT_COMMITTER_DATE

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd -P)"
CONFIG_FILE="${REPO_ROOT}/config/settings.json"
TEMP_FILES=()

log_info() {
  printf '[nandcommit] [INFO] %s\n' "$1"
}

log_warn() {
  printf '[nandcommit] [WARN] %s\n' "$1" >&2
}

log_error() {
  printf '[nandcommit] [ERROR] %s\n' "$1" >&2
}

cleanup() {
  local f
  for f in "${TEMP_FILES[@]:-}"; do
    if [[ -n "$f" && -f "$f" ]]; then
      rm -f "$f"
    fi
  done
}

on_error() {
  local exit_code="$1"
  local line_no="$2"
  log_error "Unexpected failure at line ${line_no} (exit code ${exit_code})."
  exit "$exit_code"
}

trap cleanup EXIT
trap 'on_error "$?" "$LINENO"' ERR

write_summary() {
  local status="$1"
  local details="$2"
  local commit_sha="${3:-none}"

  log_info "Result: status=${status} | commit=${commit_sha} | details=${details}"

  if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
    {
      printf '### NandCommit Execution Summary\n\n'
      printf '| Field | Value |\n'
      printf '| :--- | :--- |\n'
      printf '| Status | `%s` |\n' "$status"
      printf '| Trigger | `%s` |\n' "${TRIGGER_EVENT:-local}"
      printf '| Mode | `%s` |\n' "${COMMIT_MODE:-unknown}"
      printf '| Dry Run | `%s` |\n' "${DRY_RUN:-unknown}"
      printf '| Timezone | `%s` |\n' "${TIMEZONE:-unknown}"
      printf '| Local Date / Time | `%s` |\n' "${NOW_DISPLAY:-unknown}"
      printf '| Target Branch | `%s` |\n' "${CURRENT_BRANCH:-unknown}"
      printf '| Commit SHA | `%s` |\n' "$commit_sha"
      printf '| Details | %s |\n' "$details"
    } >> "$GITHUB_STEP_SUMMARY"
  fi
}

normalize_bool() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]'
}

load_config_from_json() {
  local file="$1"
  local line key val

  local raw_lines
  if command -v jq >/dev/null 2>&1; then
    raw_lines="$(jq -r '
      def s(v): if v == null then "" else (v | tostring) end;
      "AUTO_COMMIT_ENABLED=" + s(.AUTO_COMMIT_ENABLED),
      "TIMEZONE=" + s(.TIMEZONE),
      "COMMIT_HOUR=" + s(.COMMIT_HOUR),
      "COMMIT_AUTHOR_NAME=" + s(.COMMIT_AUTHOR_NAME),
      "COMMIT_AUTHOR_EMAIL=" + s(.COMMIT_AUTHOR_EMAIL),
      "DRY_RUN=" + s(.DRY_RUN),
      "COMMIT_MODE=" + s(.COMMIT_MODE),
      "REPORT_PATH=" + s(.REAL_ACTIVITY.REPORT_PATH),
      "CHECK_EXTERNAL_LINKS=" + s(.REAL_ACTIVITY.CHECK_EXTERNAL_LINKS),
      "EXTERNAL_LINK_TIMEOUT_SECONDS=" + s(.REAL_ACTIVITY.EXTERNAL_LINK_TIMEOUT_SECONDS)
    ' "$file")"
  elif command -v python3 >/dev/null 2>&1 && python3 -c "import json" >/dev/null 2>&1; then
    raw_lines="$(python3 - "$file" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as fh:
    d = json.load(fh)
ra = d.get("REAL_ACTIVITY") if isinstance(d.get("REAL_ACTIVITY"), dict) else {}
def fmt(v):
    if v is None: return ""
    if isinstance(v, bool): return "true" if v else "false"
    return str(v).replace("\n", " ").replace("\r", "")
pairs = [
    ("AUTO_COMMIT_ENABLED", d.get("AUTO_COMMIT_ENABLED")),
    ("TIMEZONE", d.get("TIMEZONE")),
    ("COMMIT_HOUR", d.get("COMMIT_HOUR")),
    ("COMMIT_AUTHOR_NAME", d.get("COMMIT_AUTHOR_NAME")),
    ("COMMIT_AUTHOR_EMAIL", d.get("COMMIT_AUTHOR_EMAIL")),
    ("DRY_RUN", d.get("DRY_RUN")),
    ("COMMIT_MODE", d.get("COMMIT_MODE")),
    ("REPORT_PATH", ra.get("REPORT_PATH")),
    ("CHECK_EXTERNAL_LINKS", ra.get("CHECK_EXTERNAL_LINKS")),
    ("EXTERNAL_LINK_TIMEOUT_SECONDS", ra.get("EXTERNAL_LINK_TIMEOUT_SECONDS")),
]
for k, v in pairs:
    print(f"{k}={fmt(v)}")
PY
)"
  elif command -v python >/dev/null 2>&1 && python -c "import json" >/dev/null 2>&1; then
    raw_lines="$(python - "$file" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as fh:
    d = json.load(fh)
ra = d.get("REAL_ACTIVITY") if isinstance(d.get("REAL_ACTIVITY"), dict) else {}
def fmt(v):
    if v is None: return ""
    if isinstance(v, bool): return "true" if v else "false"
    return str(v).replace("\n", " ").replace("\r", "")
pairs = [
    ("AUTO_COMMIT_ENABLED", d.get("AUTO_COMMIT_ENABLED")),
    ("TIMEZONE", d.get("TIMEZONE")),
    ("COMMIT_HOUR", d.get("COMMIT_HOUR")),
    ("COMMIT_AUTHOR_NAME", d.get("COMMIT_AUTHOR_NAME")),
    ("COMMIT_AUTHOR_EMAIL", d.get("COMMIT_AUTHOR_EMAIL")),
    ("DRY_RUN", d.get("DRY_RUN")),
    ("COMMIT_MODE", d.get("COMMIT_MODE")),
    ("REPORT_PATH", ra.get("REPORT_PATH")),
    ("CHECK_EXTERNAL_LINKS", ra.get("CHECK_EXTERNAL_LINKS")),
    ("EXTERNAL_LINK_TIMEOUT_SECONDS", ra.get("EXTERNAL_LINK_TIMEOUT_SECONDS")),
]
for k, v in pairs:
    print(f"{k}={fmt(v)}")
PY
)"
  elif command -v node >/dev/null 2>&1; then
    raw_lines="$(node -e '
      const fs = require("fs");
      const d = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
      const ra = (d && typeof d.REAL_ACTIVITY === "object" && d.REAL_ACTIVITY) || {};
      const fmt = (v) => (v === null || v === undefined) ? "" : String(v).replace(/[\r\n]+/g, " ");
      const pairs = [
        ["AUTO_COMMIT_ENABLED", d.AUTO_COMMIT_ENABLED],
        ["TIMEZONE", d.TIMEZONE],
        ["COMMIT_HOUR", d.COMMIT_HOUR],
        ["COMMIT_AUTHOR_NAME", d.COMMIT_AUTHOR_NAME],
        ["COMMIT_AUTHOR_EMAIL", d.COMMIT_AUTHOR_EMAIL],
        ["DRY_RUN", d.DRY_RUN],
        ["COMMIT_MODE", d.COMMIT_MODE],
        ["REPORT_PATH", ra.REPORT_PATH],
        ["CHECK_EXTERNAL_LINKS", ra.CHECK_EXTERNAL_LINKS],
        ["EXTERNAL_LINK_TIMEOUT_SECONDS", ra.EXTERNAL_LINK_TIMEOUT_SECONDS],
      ];
      for (const [k, v] of pairs) process.stdout.write(`${k}=${fmt(v)}\n`);
    ' "$file")"
  else
    log_error "No JSON parser available (requires jq, python3, python, or node)."
    exit 1
  fi

  while IFS= read -r line; do
    line="${line%$'\r'}"
    [[ -z "$line" ]] && continue
    key="${line%%=*}"
    val="${line#*=}"
    case "$key" in
      AUTO_COMMIT_ENABLED) cfg_enabled="$val" ;;
      TIMEZONE) cfg_timezone="$val" ;;
      COMMIT_HOUR) cfg_hour="$val" ;;
      COMMIT_AUTHOR_NAME) cfg_author_name="$val" ;;
      COMMIT_AUTHOR_EMAIL) cfg_author_email="$val" ;;
      DRY_RUN) cfg_dry_run="$val" ;;
      COMMIT_MODE) cfg_mode="$val" ;;
      REPORT_PATH) cfg_report_path="$val" ;;
      CHECK_EXTERNAL_LINKS) cfg_check_ext="$val" ;;
      EXTERNAL_LINK_TIMEOUT_SECONDS) cfg_ext_timeout="$val" ;;
    esac
  done <<< "$raw_lines"
}

resolve_timezone_now() {
  local tz="$1"

  # Use native tzdata on Linux/macOS runners; fall back to Node/Python/POSIX on Windows Git Bash.
  if [[ -f "/usr/share/zoneinfo/${tz}" || "$tz" == "UTC" || "$tz" == "Etc/UTC" ]]; then
    TZ="$tz" date '+%Y-%m-%d|%H|%Y-%m-%d %H:%M:%S %Z (%z)'
    return 0
  fi

  if command -v node >/dev/null 2>&1; then
    node -e '
      const tz = process.argv[1];
      const d = new Date();
      const parts = new Intl.DateTimeFormat("en-CA", {
        timeZone: tz,
        year: "numeric", month: "2-digit", day: "2-digit",
        hour: "2-digit", minute: "2-digit", second: "2-digit",
        hourCycle: "h23", timeZoneName: "shortOffset"
      }).formatToParts(d);
      const get = (t) => (parts.find((p) => p.type === t) || {}).value || "";
      const dateStr = `${get("year")}-${get("month")}-${get("day")}`;
      const hourStr = get("hour");
      const display = `${dateStr} ${hourStr}:${get("minute")}:${get("second")} ${get("timeZoneName")}`;
      process.stdout.write(`${dateStr}|${hourStr}|${display}`);
    ' "$tz"
    return 0
  fi

  if command -v python3 >/dev/null 2>&1 && python3 -c "from zoneinfo import ZoneInfo; ZoneInfo('${tz}')" >/dev/null 2>&1; then
    python3 - "$tz" <<'PY'
from datetime import datetime
from zoneinfo import ZoneInfo
import sys
now = datetime.now(ZoneInfo(sys.argv[1]))
print(f"{now:%Y-%m-%d}|{now:%H}|{now:%Y-%m-%d %H:%M:%S %Z (%z)}")
PY
    return 0
  fi

  if [[ "$tz" == "Asia/Jakarta" ]]; then
    # Asia/Jakarta (WIB) has no daylight saving time (fixed UTC+7).
    TZ="WIB-7" date '+%Y-%m-%d|%H|%Y-%m-%d %H:%M:%S WIB (+0700)'
    return 0
  fi

  log_error "Unable to resolve IANA timezone '${tz}' on this host."
  exit 1
}

iso_timestamp_to_local_date() {
  local iso_ts="$1"
  local tz="$2"

  if [[ -f "/usr/share/zoneinfo/${tz}" || "$tz" == "UTC" || "$tz" == "Etc/UTC" ]]; then
    if TZ="$tz" date -d "$iso_ts" '+%Y-%m-%d' 2>/dev/null; then
      return 0
    fi
  fi

  if command -v node >/dev/null 2>&1; then
    node -e '
      const d = new Date(process.argv[1]);
      const tz = process.argv[2];
      const parts = new Intl.DateTimeFormat("en-CA", {
        timeZone: tz, year: "numeric", month: "2-digit", day: "2-digit"
      }).formatToParts(d);
      const get = (t) => (parts.find((p) => p.type === t) || {}).value || "";
      process.stdout.write(`${get("year")}-${get("month")}-${get("day")}`);
    ' "$iso_ts" "$tz"
    return 0
  fi

  if [[ "$tz" == "Asia/Jakarta" ]]; then
    TZ="WIB-7" date -d "$iso_ts" '+%Y-%m-%d' 2>/dev/null && return 0
  fi

  printf '%s' "${iso_ts:0:10}"
}

validate_bool() {
  local name="$1"
  local val="$2"
  if [[ "$val" != "true" && "$val" != "false" ]]; then
    log_error "${name} must be 'true' or 'false' (got '${val}')."
    exit 1
  fi
}

# Lock execution to this repository so other local repositories are never touched.
cd "$REPO_ROOT"
GIT_TOPLEVEL="$(git rev-parse --show-toplevel 2>/dev/null || true)"
if [[ -z "$GIT_TOPLEVEL" ]]; then
  log_error "Repository root '${REPO_ROOT}' is not an initialized Git repository."
  exit 1
fi

GIT_TOPLEVEL_NORM="$(cd "$GIT_TOPLEVEL" && pwd -P)"
if [[ "$GIT_TOPLEVEL_NORM" != "$REPO_ROOT" ]]; then
  log_error "Refusing to operate on parent repository '${GIT_TOPLEVEL_NORM}' (expected '${REPO_ROOT}')."
  exit 1
fi

if [[ ! -f "$CONFIG_FILE" ]]; then
  log_error "Configuration file not found: ${CONFIG_FILE}"
  exit 1
fi

# Load configuration: environment variables override config/settings.json when non-empty.
cfg_enabled=""
cfg_timezone=""
cfg_hour=""
cfg_author_name=""
cfg_author_email=""
cfg_dry_run=""
cfg_mode=""
cfg_report_path=""
cfg_check_ext=""
cfg_ext_timeout=""
load_config_from_json "$CONFIG_FILE"

AUTO_COMMIT_ENABLED="$(normalize_bool "${AUTO_COMMIT_ENABLED:-$cfg_enabled}")"
TIMEZONE="${TIMEZONE:-${cfg_timezone:-Asia/Jakarta}}"
COMMIT_HOUR="${COMMIT_HOUR:-${cfg_hour:-9}}"
COMMIT_AUTHOR_NAME="${COMMIT_AUTHOR_NAME:-$cfg_author_name}"
COMMIT_AUTHOR_EMAIL="${COMMIT_AUTHOR_EMAIL:-$cfg_author_email}"
DRY_RUN="$(normalize_bool "${DRY_RUN:-${cfg_dry_run:-false}}")"
COMMIT_MODE="${COMMIT_MODE:-${cfg_mode:-empty}}"
if [[ "$COMMIT_MODE" == "from-config" ]]; then
  COMMIT_MODE="${cfg_mode:-empty}"
fi
REPORT_PATH="${REPORT_PATH:-${cfg_report_path:-reports/health-report.md}}"
CHECK_EXTERNAL_LINKS="$(normalize_bool "${CHECK_EXTERNAL_LINKS:-${cfg_check_ext:-false}}")"
EXTERNAL_LINK_TIMEOUT_SECONDS="${EXTERNAL_LINK_TIMEOUT_SECONDS:-${cfg_ext_timeout:-8}}"
TRIGGER_EVENT="${TRIGGER_EVENT:-${GITHUB_EVENT_NAME:-local}}"
IGNORE_HOUR_WINDOW="$(normalize_bool "${IGNORE_HOUR_WINDOW:-false}")"

# Validate all configuration inputs strictly before touching Git.
validate_bool "AUTO_COMMIT_ENABLED" "$AUTO_COMMIT_ENABLED"
validate_bool "DRY_RUN" "$DRY_RUN"
validate_bool "CHECK_EXTERNAL_LINKS" "$CHECK_EXTERNAL_LINKS"
validate_bool "IGNORE_HOUR_WINDOW" "$IGNORE_HOUR_WINDOW"

if [[ ! "$TIMEZONE" =~ ^[A-Za-z0-9_/+.-]+$ || "$TIMEZONE" == *".."* ]]; then
  log_error "Invalid TIMEZONE '${TIMEZONE}'."
  exit 1
fi

if [[ ! "$COMMIT_HOUR" =~ ^[0-9]+$ ]] || (( 10#$COMMIT_HOUR < 0 || 10#$COMMIT_HOUR > 23 )); then
  log_error "COMMIT_HOUR must be an integer between 0 and 23 (got '${COMMIT_HOUR}')."
  exit 1
fi

if [[ ! "$EXTERNAL_LINK_TIMEOUT_SECONDS" =~ ^[0-9]+$ ]] || (( 10#$EXTERNAL_LINK_TIMEOUT_SECONDS < 1 || 10#$EXTERNAL_LINK_TIMEOUT_SECONDS > 30 )); then
  log_error "EXTERNAL_LINK_TIMEOUT_SECONDS must be between 1 and 30 (got '${EXTERNAL_LINK_TIMEOUT_SECONDS}')."
  exit 1
fi

if [[ "$COMMIT_MODE" != "empty" && "$COMMIT_MODE" != "real-activity" ]]; then
  log_error "COMMIT_MODE must be 'empty' or 'real-activity' (got '${COMMIT_MODE}')."
  exit 1
fi

if [[ -z "$COMMIT_AUTHOR_NAME" || "$COMMIT_AUTHOR_NAME" == *$'\n'* || "$COMMIT_AUTHOR_NAME" == *$'\r'* ]]; then
  log_error "COMMIT_AUTHOR_NAME must be a non-empty single-line string."
  exit 1
fi

if [[ ! "$COMMIT_AUTHOR_EMAIL" =~ ^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$ ]]; then
  log_error "COMMIT_AUTHOR_EMAIL must be a valid email address."
  exit 1
fi

if [[ "$REPORT_PATH" == /* || "$REPORT_PATH" == *".."* || "$REPORT_PATH" == .git/* || "$REPORT_PATH" == .github/* ]]; then
  log_error "REPORT_PATH '${REPORT_PATH}' must be a safe repository-relative path."
  exit 1
fi

CURRENT_BRANCH="$(git symbolic-ref --quiet --short HEAD 2>/dev/null || printf 'detached-HEAD')"
IFS='|' read -r TODAY_DATE CURRENT_HOUR_RAW NOW_DISPLAY <<< "$(resolve_timezone_now "$TIMEZONE" | tr -d '\r')"
CURRENT_HOUR=$((10#$CURRENT_HOUR_RAW))
TARGET_HOUR=$((10#$COMMIT_HOUR))

log_info "Starting NandCommit | trigger=${TRIGGER_EVENT} | mode=${COMMIT_MODE} | dry_run=${DRY_RUN} | branch=${CURRENT_BRANCH}"
log_info "Local time: ${NOW_DISPLAY} (${TIMEZONE}) | target_hour=${TARGET_HOUR}"

if [[ "$AUTO_COMMIT_ENABLED" != "true" ]]; then
  write_summary "skipped_disabled" "AUTO_COMMIT_ENABLED is false."
  exit 0
fi

# Reject unconfigured placeholder email before creating real commits.
if [[ "$COMMIT_AUTHOR_EMAIL" == *"replace-with-verified-or-noreply"* || "$COMMIT_AUTHOR_EMAIL" == *"@example.com" ]]; then
  if [[ "$DRY_RUN" == "true" ]]; then
    log_warn "COMMIT_AUTHOR_EMAIL still uses a placeholder value; set a verified or GitHub noreply email before disabling DRY_RUN."
  else
    log_error "COMMIT_AUTHOR_EMAIL uses a placeholder value. Set your verified or GitHub noreply email in config/settings.json or GitHub Repository Variables."
    write_summary "failed_invalid_email" "COMMIT_AUTHOR_EMAIL still contains a placeholder address."
    exit 1
  fi
fi

# Enforce execution window while tolerating GitHub Actions cron queue delays.
if [[ "$IGNORE_HOUR_WINDOW" != "true" && "$CURRENT_HOUR" -lt "$TARGET_HOUR" ]]; then
  write_summary "skipped_before_window" "Current local hour (${CURRENT_HOUR}) is before COMMIT_HOUR (${TARGET_HOUR}) in ${TIMEZONE}."
  exit 0
fi

# Enforce max 1 automated commit per local calendar day in TIMEZONE.
existing_auto_sha=""
existing_auto_subject=""
while IFS='|' read -r commit_sha commit_iso commit_subject; do
  [[ -z "$commit_sha" ]] && continue
  if [[ "$commit_subject" == chore\(nandcommit\):* ]]; then
    if [[ "$commit_subject" == *"(${TODAY_DATE} ${TIMEZONE})"* ]]; then
      existing_auto_sha="${commit_sha:0:7}"
      existing_auto_subject="$commit_subject"
      break
    fi
    commit_local_date="$(iso_timestamp_to_local_date "$commit_iso" "$TIMEZONE" | tr -d '\r')"
    if [[ "$commit_local_date" == "$TODAY_DATE" ]]; then
      existing_auto_sha="${commit_sha:0:7}"
      existing_auto_subject="$commit_subject"
      break
    fi
  fi
done < <(git log -n 50 --format='%H|%aI|%s' 2>/dev/null || true)

if [[ -n "$existing_auto_sha" ]]; then
  log_info "Duplicate prevention triggered: existing automated commit ${existing_auto_sha} (${existing_auto_subject})."
  write_summary "skipped_duplicate" "Automated commit already exists for ${TODAY_DATE} (${TIMEZONE})." "$existing_auto_sha"
  exit 0
fi

# Refuse to commit if unrelated tracked or staged changes exist.
if ! git diff --quiet || ! git diff --cached --quiet; then
  log_error "Working tree or index contains uncommitted tracked changes. Commit or stash them first."
  write_summary "failed_dirty_worktree" "Working tree or staging area is not clean."
  exit 1
fi

if [[ "$DRY_RUN" != "true" && "$CURRENT_BRANCH" == "detached-HEAD" ]]; then
  log_error "Cannot commit and push from a detached HEAD."
  write_summary "failed_detached_head" "HEAD is detached; checkout a branch before running."
  exit 1
fi

if [[ "$COMMIT_MODE" == "empty" ]]; then
  COMMIT_SUBJECT="chore(nandcommit): automated daily heartbeat (${TODAY_DATE} ${TIMEZONE}) [skip ci]"
  COMMIT_BODY="$(cat <<EOF
Automated check-in created by NandCommit.
Mode: empty (--allow-empty)
Trigger: ${TRIGGER_EVENT}
Local Time: ${NOW_DISPLAY} (${TIMEZONE})
Policy: Max 1 automated commit per day, real-time timestamp only, least privilege.
EOF
)"

  if [[ "$DRY_RUN" == "true" ]]; then
    log_info "[DRY_RUN] Would execute: git commit --allow-empty on branch '${CURRENT_BRANCH}'"
    log_info "[DRY_RUN] Author: ${COMMIT_AUTHOR_NAME} <${COMMIT_AUTHOR_EMAIL}>"
    log_info "[DRY_RUN] Subject: ${COMMIT_SUBJECT}"
    write_summary "dry_run_passed" "Dry-run succeeded in empty mode; no commit or push performed."
    exit 0
  fi

  git -c user.name="$COMMIT_AUTHOR_NAME" -c user.email="$COMMIT_AUTHOR_EMAIL" \
    commit --allow-empty -m "$COMMIT_SUBJECT" -m "$COMMIT_BODY" >/dev/null
else
  COMMIT_SUBJECT="chore(nandcommit): automated daily repository health report (${TODAY_DATE} ${TIMEZONE}) [skip ci]"
  COMMIT_BODY="$(cat <<EOF
Automated repository health update created by NandCommit.
Mode: real-activity
Report: ${REPORT_PATH}
Trigger: ${TRIGGER_EVENT}
Local Time: ${NOW_DISPLAY} (${TIMEZONE})
Policy: Committed only because health check results changed.
EOF
)"

  if [[ "$DRY_RUN" == "true" ]]; then
    tmp_report="$(mktemp)"
    TEMP_FILES+=("$tmp_report")
    bash "${SCRIPT_DIR}/health-check.sh" \
      --output "$tmp_report" \
      --report-rel-path "$REPORT_PATH" \
      --check-external-links "$CHECK_EXTERNAL_LINKS" \
      --timeout "$EXTERNAL_LINK_TIMEOUT_SECONDS"

    if [[ -f "${REPO_ROOT}/${REPORT_PATH}" ]] && cmp -s "${REPO_ROOT}/${REPORT_PATH}" "$tmp_report"; then
      log_info "[DRY_RUN] Real Activity Mode detected zero changes to ${REPORT_PATH}; commit would be skipped."
      write_summary "dry_run_no_changes" "Dry-run succeeded; no real changes detected in health check."
      exit 0
    fi

    log_info "[DRY_RUN] Real Activity Mode detected changes for ${REPORT_PATH}."
    log_info "[DRY_RUN] Would commit as: ${COMMIT_AUTHOR_NAME} <${COMMIT_AUTHOR_EMAIL}>"
    log_info "[DRY_RUN] Subject: ${COMMIT_SUBJECT}"
    write_summary "dry_run_passed_with_changes" "Dry-run succeeded; real changes detected in ${REPORT_PATH}, no commit or push performed."
    exit 0
  fi

  bash "${SCRIPT_DIR}/health-check.sh" \
    --output "${REPO_ROOT}/${REPORT_PATH}" \
    --report-rel-path "$REPORT_PATH" \
    --check-external-links "$CHECK_EXTERNAL_LINKS" \
    --timeout "$EXTERNAL_LINK_TIMEOUT_SECONDS"

  if [[ -z "$(git status --porcelain -- "$REPORT_PATH")" ]]; then
    log_info "Real Activity Mode produced no changes to ${REPORT_PATH}; skipping commit."
    write_summary "skipped_no_changes" "Health check completed with zero changes to ${REPORT_PATH}."
    exit 0
  fi

  git add -- "$REPORT_PATH"
  git -c user.name="$COMMIT_AUTHOR_NAME" -c user.email="$COMMIT_AUTHOR_EMAIL" \
    commit -m "$COMMIT_SUBJECT" -m "$COMMIT_BODY" >/dev/null
fi

NEW_COMMIT_SHA="$(git rev-parse --short HEAD)"
log_info "Created commit ${NEW_COMMIT_SHA}: ${COMMIT_SUBJECT}"

if ! git remote get-url origin >/dev/null 2>&1; then
  log_error "Git remote 'origin' is not configured; cannot push commit ${NEW_COMMIT_SHA}."
  write_summary "failed_no_remote" "Commit ${NEW_COMMIT_SHA} created locally, but remote 'origin' is missing." "$NEW_COMMIT_SHA"
  exit 1
fi

# Never use --force; fail safely if remote history diverged.
log_info "Pushing commit ${NEW_COMMIT_SHA} to origin/${CURRENT_BRANCH}..."
git push origin "HEAD:refs/heads/${CURRENT_BRANCH}"

write_summary "committed_and_pushed" "Automated commit created and pushed cleanly to origin/${CURRENT_BRANCH}." "$NEW_COMMIT_SHA"
