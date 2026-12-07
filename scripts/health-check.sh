#!/usr/bin/env bash
set -euo pipefail

# Deterministic repository health check for NandCommit Real Activity Mode.
# Volatile timestamps are intentionally omitted from the generated report so
# commits occur only when repository health, docs, links, or stats change.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd -P)"

OUTPUT_PATH=""
REPORT_REL_PATH="reports/health-report.md"
CHECK_EXTERNAL_LINKS="false"
EXTERNAL_TIMEOUT="8"

usage() {
  cat <<'EOF'
Usage: health-check.sh --output <path> [--report-rel-path <relpath>] [--check-external-links <true|false>] [--timeout <seconds>]
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --output)
      OUTPUT_PATH="${2:-}"
      shift 2
      ;;
    --report-rel-path)
      REPORT_REL_PATH="${2:-}"
      shift 2
      ;;
    --check-external-links)
      CHECK_EXTERNAL_LINKS="${2:-false}"
      shift 2
      ;;
    --timeout)
      EXTERNAL_TIMEOUT="${2:-8}"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      printf '[health-check] ERROR: Unknown argument: %s\n' "$1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

if [[ -z "$OUTPUT_PATH" ]]; then
  OUTPUT_PATH="${REPO_ROOT}/${REPORT_REL_PATH}"
fi

cd "$REPO_ROOT"

if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  printf '[health-check] ERROR: %s is not a git repository.\n' "$REPO_ROOT" >&2
  exit 1
fi

validate_json_file() {
  local target="$1"
  if command -v jq >/dev/null 2>&1; then
    jq empty "$target" >/dev/null 2>&1
  elif command -v python3 >/dev/null 2>&1 && python3 -c "import json" >/dev/null 2>&1; then
    python3 -c 'import json, sys; json.load(open(sys.argv[1], encoding="utf-8"))' "$target" >/dev/null 2>&1
  elif command -v python >/dev/null 2>&1 && python -c "import json" >/dev/null 2>&1; then
    python -c 'import json, sys; json.load(open(sys.argv[1], encoding="utf-8"))' "$target" >/dev/null 2>&1
  elif command -v node >/dev/null 2>&1; then
    node -e 'JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"))' "$target" >/dev/null 2>&1
  else
    return 2
  fi
}

has_crlf() {
  local target="$1"
  LC_ALL=C grep -q $'\r' "$target"
}

is_blocked_external_url() {
  local url="$1"
  local host
  host="$(printf '%s' "$url" | sed -E 's|^https?://([^/@]+@)?([^/:?#]+).*|\2|' | tr '[:upper:]' '[:lower:]')"
  host="${host#[}"
  host="${host%]}"

  # Block loopback, link-local, and RFC1918 targets to prevent SSRF.
  case "$host" in
    ""|localhost|*.local|*.internal|0.0.0.0|::1|127.*|10.*|169.254.*|192.168.*)
      return 0
      ;;
    172.1[6-9].*|172.2[0-9].*|172.3[0-1].*)
      return 0
      ;;
  esac
  return 1
}

check_external_url() {
  local url="$1"
  local code

  if ! command -v curl >/dev/null 2>&1; then
    printf 'SKIPPED_NO_CURL'
    return 0
  fi

  if is_blocked_external_url "$url"; then
    printf 'BLOCKED_PRIVATE_HOST'
    return 0
  fi

  code="$(curl -sS -o /dev/null -w '%{http_code}' --head --location --max-redirs 5 \
    --connect-timeout 5 --max-time "$EXTERNAL_TIMEOUT" --proto '=http,https' "$url" 2>/dev/null || printf '000')"

  if [[ "$code" == "405" || "$code" == "403" || "$code" == "000" ]]; then
    code="$(curl -sS -o /dev/null -w '%{http_code}' --location --max-redirs 5 --range 0-0 \
      --connect-timeout 5 --max-time "$EXTERNAL_TIMEOUT" --proto '=http,https' "$url" 2>/dev/null || printf '000')"
  fi

  if [[ "$code" =~ ^[23][0-9][0-9]$ ]]; then
    printf 'OK'
  else
    printf 'HTTP_%s' "$code"
  fi
}

# 1. Core structure and syntax checks
REQUIRED_FILES=(
  ".github/workflows/auto-commit.yml"
  "scripts/auto-commit.sh"
  "scripts/health-check.sh"
  "config/settings.json"
  "README.md"
  ".gitignore"
  ".gitattributes"
)

missing_files=()
for rel in "${REQUIRED_FILES[@]}"; do
  if [[ ! -f "${REPO_ROOT}/${rel}" ]]; then
    missing_files+=("$rel")
  fi
done

script_syntax_issues=()
while IFS= read -r sh_file; do
  [[ -z "$sh_file" ]] && continue
  if ! bash -n "$sh_file" >/dev/null 2>&1; then
    script_syntax_issues+=("$sh_file")
  fi
done < <(find scripts -maxdepth 2 -type f -name '*.sh' 2>/dev/null | LC_ALL=C sort)

crlf_issues=()
while IFS= read -r checked_file; do
  [[ -z "$checked_file" ]] && continue
  if has_crlf "$checked_file"; then
    crlf_issues+=("$checked_file")
  fi
done < <(find .github scripts config -type f \( -name '*.sh' -o -name '*.yml' -o -name '*.yaml' -o -name '*.json' \) 2>/dev/null | LC_ALL=C sort)

config_json_status="PASS"
if [[ ! -f "config/settings.json" ]]; then
  config_json_status="FAIL (missing)"
elif ! validate_json_file "config/settings.json"; then
  config_json_status="FAIL (invalid JSON)"
fi

# 2. Documentation validation and Markdown link inspection
mapfile -t md_files < <(git ls-files '*.md' | grep -vxF "$REPORT_REL_PATH" | LC_ALL=C sort || true)
if [[ ${#md_files[@]} -eq 0 && -f "README.md" ]]; then
  md_files=("README.md")
fi

doc_issues=()
broken_local_links=()
broken_external_links=()
checked_local_count=0
checked_external_count=0
declare -A external_cache=()

for md_file in "${md_files[@]}"; do
  [[ ! -f "$md_file" ]] && continue

  if [[ ! -s "$md_file" ]]; then
    doc_issues+=("${md_file}: file is empty")
    continue
  fi

  if ! grep -qE '^# ' "$md_file"; then
    doc_issues+=("${md_file}: missing top-level H1 heading")
  fi

  fence_count="$(awk '/^[[:space:]]*```/ { c++ } END { print c + 0 }' "$md_file")"
  if (( fence_count % 2 != 0 )); then
    doc_issues+=("${md_file}: unbalanced fenced code blocks (${fence_count} markers)")
  fi

  # Extract markdown links outside fenced code blocks and inline code spans.
  md_dir="$(dirname "$md_file")"
  while IFS= read -r target; do
    [[ -z "$target" ]] && continue

    # Strip optional title text and surrounding angle brackets.
    target="${target%% *}"
    target="${target#<}"
    target="${target%>}"

    case "$target" in
      ""|\#*|mailto:*|tel:*)
        continue
        ;;
      http://*|https://*)
        if [[ "$CHECK_EXTERNAL_LINKS" == "true" ]]; then
          if [[ -z "${external_cache[$target]+x}" ]]; then
            external_cache["$target"]="$(check_external_url "$target")"
          fi
          checked_external_count=$((checked_external_count + 1))
          if [[ "${external_cache[$target]}" != "OK" && "${external_cache[$target]}" != "SKIPPED_NO_CURL" ]]; then
            broken_external_links+=("${md_file} -> ${target} (${external_cache[$target]})")
          fi
        fi
        ;;
      *)
        local_ref="${target%%#*}"
        local_ref="${local_ref%%\?*}"
        [[ -z "$local_ref" ]] && continue

        checked_local_count=$((checked_local_count + 1))
        if [[ "$local_ref" == /* ]]; then
          candidate="${REPO_ROOT}${local_ref}"
        else
          candidate="${REPO_ROOT}/${md_dir}/${local_ref}"
        fi

        if [[ ! -e "$candidate" ]]; then
          broken_local_links+=("${md_file} -> ${local_ref}")
        fi
        ;;
    esac
  done < <(
    awk '
      /^[[:space:]]*```/ { in_fence = !in_fence; next }
      in_fence { next }
      {
        line = $0
        gsub(/`[^`]*`/, "", line)
        while (match(line, /\]\([^)]+\)/)) {
          link = substr(line, RSTART + 2, RLENGTH - 3)
          print link
          line = substr(line, RSTART + RLENGTH)
        }
      }
    ' "$md_file"
  )
done

# 3. Deterministic project statistics (excluding generated report and auto-commits)
mapfile -t tracked_files < <(git ls-files | grep -vxF "$REPORT_REL_PATH" | LC_ALL=C sort || true)
tracked_count="${#tracked_files[@]}"

count_sh=0
count_yml=0
count_json=0
count_md=0
count_other=0
total_lines=0

for f in "${tracked_files[@]}"; do
  [[ ! -f "$f" ]] && continue
  case "$f" in
    *.sh) count_sh=$((count_sh + 1)) ;;
    *.yml|*.yaml) count_yml=$((count_yml + 1)) ;;
    *.json) count_json=$((count_json + 1)) ;;
    *.md) count_md=$((count_md + 1)) ;;
    *) count_other=$((count_other + 1)) ;;
  esac
  file_lines="$(wc -l < "$f" | tr -d ' ')"
  total_lines=$((total_lines + file_lines))
done

active_branch="$(git symbolic-ref --quiet --short HEAD 2>/dev/null || printf 'detached')"
manual_commits="$(git log --grep='^chore(nandcommit):' --invert-grep --format='%H' 2>/dev/null | wc -l | tr -d ' ')"
latest_manual_sha="$(git log -n 1 --grep='^chore(nandcommit):' --invert-grep --format='%h' 2>/dev/null || true)"
[[ -z "$latest_manual_sha" ]] && latest_manual_sha="none"

overall_status="HEALTHY"
if (( ${#missing_files[@]} > 0 || ${#script_syntax_issues[@]} > 0 || ${#crlf_issues[@]} > 0 || ${#doc_issues[@]} > 0 || ${#broken_local_links[@]} > 0 || ${#broken_external_links[@]} > 0 )) || [[ "$config_json_status" != "PASS" ]]; then
  overall_status="ATTENTION_REQUIRED"
fi

mkdir -p "$(dirname "$OUTPUT_PATH")"

{
  printf '# NandCommit Repository Health Report\n\n'
  printf '> Generated deterministically by `scripts/health-check.sh` (Real Activity Mode).  \n'
  printf '> Volatile timestamps are omitted so commits happen only when actual repository checks or statistics change.\n\n'

  printf '## Overall Status: `%s`\n\n' "$overall_status"

  printf '## 1. Repository Health Checks\n\n'
  printf '| Check | Status | Details |\n'
  printf '| :--- | :--- | :--- |\n'
  if (( ${#missing_files[@]} == 0 )); then
    printf '| Required core files | PASS | All %d required files present |\n' "${#REQUIRED_FILES[@]}"
  else
    printf '| Required core files | FAIL | Missing: %s |\n' "$(IFS=', '; printf '%s' "${missing_files[*]}")"
  fi
  if (( ${#script_syntax_issues[@]} == 0 )); then
    printf '| Shell script syntax (`bash -n`) | PASS | Zero syntax errors |\n'
  else
    printf '| Shell script syntax (`bash -n`) | FAIL | Issues in: %s |\n' "$(IFS=', '; printf '%s' "${script_syntax_issues[*]}")"
  fi
  printf '| JSON configuration (`config/settings.json`) | %s | Validated schema syntax |\n' "$config_json_status"
  if (( ${#crlf_issues[@]} == 0 )); then
    printf '| Unix LF line endings | PASS | No CRLF found in scripts/workflows/config |\n'
  else
    printf '| Unix LF line endings | FAIL | CRLF detected in: %s |\n' "$(IFS=', '; printf '%s' "${crlf_issues[*]}")"
  fi

  printf '\n## 2. Documentation & Link Validation\n\n'
  printf '| Metric | Value |\n'
  printf '| :--- | :--- |\n'
  printf '| Markdown files inspected | %d |\n' "${#md_files[@]}"
  printf '| Documentation structure issues | %d |\n' "${#doc_issues[@]}"
  printf '| Local relative links checked | %d |\n' "$checked_local_count"
  printf '| Broken local links | %d |\n' "${#broken_local_links[@]}"
  if [[ "$CHECK_EXTERNAL_LINKS" == "true" ]]; then
    printf '| External links checked | %d |\n' "$checked_external_count"
    printf '| Broken external links | %d |\n' "${#broken_external_links[@]}"
  else
    printf '| External link check | Disabled (`CHECK_EXTERNAL_LINKS=false`) |\n'
  fi

  if (( ${#doc_issues[@]} > 0 || ${#broken_local_links[@]} > 0 || ${#broken_external_links[@]} > 0 )); then
    printf '\n### Findings\n\n'
    for item in "${doc_issues[@]}"; do
      printf -- '- Doc: `%s`\n' "$item"
    done
    for item in "${broken_local_links[@]}"; do
      printf -- '- Broken local link: `%s`\n' "$item"
    done
    for item in "${broken_external_links[@]}"; do
      printf -- '- Broken external link: `%s`\n' "$item"
    done
  fi

  printf '\n## 3. Repository Statistics\n\n'
  printf '| Metric | Value |\n'
  printf '| :--- | :--- |\n'
  printf '| Active branch | `%s` |\n' "$active_branch"
  printf '| Tracked project files (excluding report) | %d |\n' "$tracked_count"
  printf '| Total lines across tracked files | %d |\n' "$total_lines"
  printf '| Shell scripts (`.sh`) | %d |\n' "$count_sh"
  printf '| Workflow files (`.yml`/`.yaml`) | %d |\n' "$count_yml"
  printf '| Config files (`.json`) | %d |\n' "$count_json"
  printf '| Markdown docs (`.md`) | %d |\n' "$count_md"
  printf '| Other tracked files | %d |\n' "$count_other"
  printf '| Non-automated commits | %s |\n' "$manual_commits"
  printf '| Latest non-automated commit | `%s` |\n' "$latest_manual_sha"
} > "$OUTPUT_PATH"

printf '[health-check] Report written to %s (overall=%s, tracked_files=%d, broken_local_links=%d)\n' \
  "$OUTPUT_PATH" "$overall_status" "$tracked_count" "${#broken_local_links[@]}"
