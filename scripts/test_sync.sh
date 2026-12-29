#!/usr/bin/env bash
set -euo pipefail

readonly REPO_ROOT="$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)"
readonly SYNC_SCRIPT="${REPO_ROOT}/scripts/sync.sh"
readonly AGENT_VALIDATOR="${REPO_ROOT}/scripts/validate_codex_agents.py"
readonly AGENT_CATALOG="${REPO_ROOT}/.codex/agent_catalog.toml"
readonly AGENT_RENDERER="${REPO_ROOT}/scripts/render_codex_agents.py"
readonly CONFIG_RENDERER="${REPO_ROOT}/scripts/render_codex_config.py"
readonly PROJECT_CONFIG="${REPO_ROOT}/.codex/config.toml"
readonly ROOT_GUIDANCE="${REPO_ROOT}/AGENTS.md"
readonly REPOSITORY_GUIDANCE="${REPO_ROOT}/REPOSITORY.md"
readonly CITATION_SKILL="${REPO_ROOT}/citation-verifier/SKILL.md"
readonly CITATION_INTERFACE="${REPO_ROOT}/citation-verifier/agents/openai.yaml"
readonly EMEND_SKILL="${REPO_ROOT}/emend/SKILL.md"
readonly EMEND_INTERFACE="${REPO_ROOT}/emend/agents/openai.yaml"
readonly EMEND_REFERENCE="${REPO_ROOT}/emend/references/asd-ste100.md"
readonly EMEND_CHECKER="${REPO_ROOT}/emend/scripts/check_asd_ste100.py"
readonly GIT_WORKFLOW="${REPO_ROOT}/git-github-workflow/references/git-workflow.md"
readonly AUDIT_SKILL="${REPO_ROOT}/audit-fixissues/SKILL.md"
readonly AUDIT_PLAYBOOK="${REPO_ROOT}/audit-fixissues/references/remediation-playbook.md"
readonly LIFECYCLE_SKILL="${REPO_ROOT}/manage-pr-lifecycle/SKILL.md"
readonly LIFECYCLE_PLAYBOOK="${REPO_ROOT}/manage-pr-lifecycle/references/lifecycle-playbook.md"
readonly GOAL_SKILL="${REPO_ROOT}/goal-mode/SKILL.md"
readonly GOAL_INTERFACE="${REPO_ROOT}/goal-mode/agents/openai.yaml"
readonly REVIEW_SKILL="${REPO_ROOT}/review-fix-loop/SKILL.md"
readonly REVIEW_INTERFACE="${REPO_ROOT}/review-fix-loop/agents/openai.yaml"
readonly AUTORESEARCH_SKILL="${REPO_ROOT}/autoresearch/SKILL.md"
readonly AUTORESEARCH_LIFECYCLE="${REPO_ROOT}/autoresearch/references/run-lifecycle.md"
readonly AUTORESEARCH_INTERFACE="${REPO_ROOT}/autoresearch/agents/openai.yaml"
readonly NOTIFY_WAKE_SKILL="${REPO_ROOT}/notify-wake/SKILL.md"
readonly NOTIFY_WAKE_SCRIPT="${REPO_ROOT}/notify-wake/scripts/notify_wake.py"
readonly NOTIFY_WAKE_PROJECT="${REPO_ROOT}/notify-wake/pyproject.toml"
readonly NOTIFY_WAKE_LOCK="${REPO_ROOT}/notify-wake/uv.lock"
readonly TEST_ROOT="$(mktemp -d)"
readonly NESTED_ARTIFACT_FIXTURE="$(mktemp -d "${REPO_ROOT}/.sync-artifact-fixture.XXXXXX")"

cleanup() {
  rm -rf "$NESTED_ARTIFACT_FIXTURE"
  rm -rf "$TEST_ROOT"
}
trap cleanup EXIT

# Keep the developer's real private overlay out of every test.
export SKILLS_CLAUDE_PRIVATE_SETTINGS="${TEST_ROOT}/no-private-settings.json"

readonly MODEL_RESOLVER="${REPO_ROOT}/scripts/resolve_codex_models.py"
readonly MODEL_FIXTURE="${REPO_ROOT}/scripts/tests/fixtures/codex-model-list.json"
UV_NO_PROGRESS=1 uv run --no-project --no-cache --python '>=3.11' python \
  "$MODEL_RESOLVER" --model-list "$MODEL_FIXTURE" --output "${TEST_ROOT}/models.json"
UV_NO_PROGRESS=1 uv run --no-project --no-cache --python '>=3.11' python \
  "$AGENT_RENDERER" --resolved-models "${TEST_ROOT}/models.json" --output-dir "${TEST_ROOT}/expected-agents"
readonly PR_AGENT_SOURCE="${TEST_ROOT}/expected-agents/pr-lifecycle-reporter.toml"
readonly CITATION_AGENT_SOURCE="${TEST_ROOT}/expected-agents/citation-verifier.toml"
readonly REVIEWER_AGENT_SOURCE="${TEST_ROOT}/expected-agents/lightweight-reviewer.toml"
readonly EDITOR_AGENT_SOURCE="${TEST_ROOT}/expected-agents/lightweight-editor.toml"
readonly WORKER_AGENT_SOURCE="${TEST_ROOT}/expected-agents/moderate-worker.toml"
readonly CONSULTANT_AGENT_SOURCE="${TEST_ROOT}/expected-agents/consultant.toml"
default_settings="$(UV_NO_PROGRESS=1 uv run --no-project --no-cache --python '>=3.11' python -c '
import sys, tomllib
with open(sys.argv[1], "rb") as source:
    catalog = tomllib.load(source)
profile = catalog["classes"][catalog["defaults"]["subagent_profile"]]
import json
with open(sys.argv[2]) as source:
    models = json.load(source)
print(models[profile["capability"]], profile["model_reasoning_effort"], sep="\t")
' "$AGENT_CATALOG" "${TEST_ROOT}/models.json")"
IFS=$'\t' read -r DEFAULT_SUBAGENT_MODEL DEFAULT_SUBAGENT_EFFORT <<<"$default_settings"
readonly DEFAULT_SUBAGENT_MODEL DEFAULT_SUBAGENT_EFFORT

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

assert_file_exists() {
  [[ -f "$1" ]] || fail "expected file to exist: $1"
}

assert_path_missing() {
  [[ ! -e "$1" ]] || fail "expected path to be absent: $1"
}

assert_files_equal() {
  cmp -s "$1" "$2" || fail "expected files to match: $1 and $2"
}

assert_contains() {
  local file="$1"
  local expected="$2"
  rg --fixed-strings --quiet -- "$expected" "$file" ||
    fail "expected $file to contain: $expected"
}

assert_not_contains() {
  local file="$1"
  local unexpected="$2"
  if rg --fixed-strings --quiet -- "$unexpected" "$file"; then
    fail "expected $file not to contain: $unexpected"
  fi
}

assert_count() {
  local expected_count="$1"
  local pattern="$2"
  local file="$3"
  local actual_count

  actual_count="$(rg --count-matches -- "$pattern" "$file" || true)"
  [[ "${actual_count:-0}" == "$expected_count" ]] ||
    fail "expected $expected_count matches for $pattern in $file, found ${actual_count:-0}"
}

file_checksum() {
  cksum <"$1"
}

new_codex_home() {
  local name="$1"
  local codex_home="${TEST_ROOT}/${name}/codex-home"

  mkdir -p "$codex_home"
  printf '%s\n' "$codex_home"
}

run_sync() {
  local codex_home="$1"
  shift

  CODEX_HOME="$codex_home" "$SYNC_SCRIPT" --codex --model-list "$MODEL_FIXTURE" "$@"
}

new_claude_home() {
  local name="$1"
  local claude_home="${TEST_ROOT}/${name}/claude-home"

  mkdir -p "$claude_home"
  printf '%s\n' "$claude_home"
}

run_claude_sync() {
  local claude_home="$1"
  shift

  CLAUDE_CONFIG_DIR="$claude_home" "$SYNC_SCRIPT" --claude "$@"
}

test_agent_source_contract() {
  assert_file_exists "$REPOSITORY_GUIDANCE"
  assert_contains "$ROOT_GUIDANCE" 'read `REPOSITORY.md` from that checkout'
  assert_contains "$REPOSITORY_GUIDANCE" '`scripts/ci.sh`'
  assert_not_contains "$ROOT_GUIDANCE" 'scripts/ci.sh'
  assert_file_exists "$PR_AGENT_SOURCE"
  assert_file_exists "$CITATION_AGENT_SOURCE"
  assert_file_exists "$REVIEWER_AGENT_SOURCE"
  assert_file_exists "$EDITOR_AGENT_SOURCE"
  assert_file_exists "$WORKER_AGENT_SOURCE"
  assert_file_exists "$CONSULTANT_AGENT_SOURCE"
  assert_file_exists "$AGENT_CATALOG"
  assert_file_exists "$CONFIG_RENDERER"
  assert_contains "$AGENT_CATALOG" 'subagent_profile = "lightweight_editor"'
  assert_file_exists "$CITATION_SKILL"
  assert_file_exists "$CITATION_INTERFACE"
  assert_path_missing "${REPO_ROOT}/citation-verifier/scripts"
  assert_file_exists "$PROJECT_CONFIG"
  assert_file_exists "$NOTIFY_WAKE_SKILL"
  assert_file_exists "$NOTIFY_WAKE_SCRIPT"
  [[ -x "$NOTIFY_WAKE_SCRIPT" ]] ||
    fail "notify-wake CLI entrypoint must be executable"
  assert_file_exists "$NOTIFY_WAKE_PROJECT"
  assert_file_exists "$NOTIFY_WAKE_LOCK"
  assert_file_exists "$AUTORESEARCH_SKILL"
  assert_file_exists "$AUTORESEARCH_INTERFACE"
  assert_contains "$PR_AGENT_SOURCE" 'name = "pr_lifecycle_reporter"'
  assert_contains "$PR_AGENT_SOURCE" 'sandbox_mode = "read-only"'
  assert_contains "$PR_AGENT_SOURCE" 'approval_policy = "never"'
  assert_contains "$PR_AGENT_SOURCE" 'developer_instructions = """'
  assert_contains "$CITATION_AGENT_SOURCE" 'name = "citation_verifier"'
  assert_contains "$CITATION_AGENT_SOURCE" 'sandbox_mode = "read-only"'
  assert_contains "$CITATION_AGENT_SOURCE" 'approval_policy = "never"'
  assert_contains "$CITATION_AGENT_SOURCE" 'Use $citation-verifier for every assignment'
  assert_contains "$CITATION_AGENT_SOURCE" 'exactly one citation occurrence'
  assert_contains "$CITATION_AGENT_SOURCE" 'Do not modify local files, Git state'
  assert_contains "$CITATION_AGENT_SOURCE" 'or external services through connectors or APIs.'
  assert_contains "$CITATION_AGENT_SOURCE" 'exactly one citation verification'
  assert_not_contains "$CITATION_AGENT_SOURCE" 'dissertation'
  assert_contains "$REVIEWER_AGENT_SOURCE" 'sandbox_mode = "read-only"'
  assert_contains "$REVIEWER_AGENT_SOURCE" 'external services'
  assert_contains "$EDITOR_AGENT_SOURCE" 'sandbox_mode = "workspace-write"'
  assert_contains "$WORKER_AGENT_SOURCE" 'sandbox_mode = "workspace-write"'
  assert_contains "$CONSULTANT_AGENT_SOURCE" 'sandbox_mode = "read-only"'
  assert_contains "$CONSULTANT_AGENT_SOURCE" 'If the caller is Astra, decline'
  assert_contains "$CITATION_SKILL" 'name: citation-verifier'
  assert_contains "$CITATION_SKILL" 'Verify one citation occurrence at a time.'
  assert_contains "$CITATION_SKILL" 'Status: VERIFIED | PARTIAL | INACCURATE | UNVERIFIABLE'
  assert_not_contains "$CITATION_SKILL" 'dissertation'
  assert_not_contains "$CITATION_SKILL" 'citation_check_mini.sh'
  assert_contains "$CITATION_INTERFACE" 'display_name: "Citation Verifier"'
  assert_contains "$CITATION_INTERFACE" 'short_description: "Verify academic citations against primary sources"'
  assert_contains "$CITATION_INTERFACE" 'default_prompt: "Use $citation-verifier to verify this claim and its bibliography entry."'
  assert_contains "$PROJECT_CONFIG" 'max_threads = 8'
  assert_contains "$PROJECT_CONFIG" 'max_depth = 1'
  assert_contains "$PR_AGENT_SOURCE" 'assigned queue position'
  assert_contains "$PR_AGENT_SOURCE" 'user explicitly asked for a GitHub Codex review'
  assert_contains "$PR_AGENT_SOURCE" 'record as a blocker for the parent, which runs $review-fix-loop'
  assert_contains "$PR_AGENT_SOURCE" 'Resolve a Codex-authored review thread'
  assert_contains "$PR_AGENT_SOURCE" 'Never resolve a human-authored'
  assert_contains "$PR_AGENT_SOURCE" 'Identify any Codex review'
  assert_contains "$PR_AGENT_SOURCE" 'one-request default and'
  assert_contains "$PR_AGENT_SOURCE" 'addressed-comment exception permit the request'
  assert_not_contains "$PR_AGENT_SOURCE" 'active CI target for queues'
  assert_not_contains "$PR_AGENT_SOURCE" 'large-queue CI context'
  assert_not_contains "$PR_AGENT_SOURCE" 'queue rules permit the rerun'
  assert_not_contains "$PR_AGENT_SOURCE" 'resolve or unresolve review threads'
  assert_not_contains "$ROOT_GUIDANCE" 'large-queue CI context'
  # Global guidance routes to task-specific contracts, which remain mandatory.
  assert_contains "$ROOT_GUIDANCE" '`$citation-verifier`'
  assert_contains "$ROOT_GUIDANCE" '`$manage-pr-lifecycle`'
  assert_contains "$ROOT_GUIDANCE" 'Astra primary agents do not use `consultant`.'
  assert_contains "$LIFECYCLE_SKILL" 'waves of at most eight reporter instances'
  assert_contains "$LIFECYCLE_SKILL" 'establish fixed lifecycle order before fan-out'
  assert_contains "$LIFECYCLE_SKILL" 'consolidate lifecycle rows by assigned queue position'
  assert_contains "$CITATION_SKILL" 'the parent agent must invoke `citation_verifier`'
  assert_contains "$CITATION_SKILL" 'assign exactly one citation occurrence to each instance'
  assert_contains "$CITATION_SKILL" 'source path, line or unique context, citation key, complete surrounding claim, and bibliography entry'
  assert_contains "$CITATION_SKILL" 'consolidate citation reports in source order'
  assert_contains "$SYNC_SCRIPT" "--exclude='.venv/'"
  assert_contains "$SYNC_SCRIPT" "--exclude='.pytest_cache/'"
  assert_contains "$SYNC_SCRIPT" "--exclude='.ruff_cache/'"
  assert_contains "$SYNC_SCRIPT" "--exclude='.coverage'"
  assert_contains "$SYNC_SCRIPT" "--exclude='dist/'"
  assert_contains "$NOTIFY_WAKE_SKILL" 'preflight'
  assert_contains "$NOTIFY_WAKE_SKILL" 'Prefer `clock.sleep`'
  assert_contains "$NOTIFY_WAKE_SKILL" '`attach` always reports terminal outcomes'
  assert_contains "$NOTIFY_WAKE_SKILL" "only for the compatibility fallback"
  assert_contains "$GOAL_SKILL" "Do not count the wait as a blocked turn"
  assert_contains "$AUTORESEARCH_LIFECYCLE" "Do not schedule routine model checks"
  assert_contains "$ROOT_GUIDANCE" '`clock.sleep`'
  assert_contains "$NOTIFY_WAKE_SKILL" 'turn/start'
  assert_contains "$NOTIFY_WAKE_SKILL" 'strictly more than 10 minutes'
  assert_contains "$NOTIFY_WAKE_SKILL" 'Elapsed before notification'
  assert_contains "$NOTIFY_WAKE_SKILL" 'https://github.com/TidalPaladin/skills'
  assert_not_contains "$NOTIFY_WAKE_SKILL" '/home/tidal/skills'
  assert_contains "$AUTORESEARCH_SKILL" 'keep the goal active'
  assert_contains "$AUTORESEARCH_SKILL" '(references/run-lifecycle.md)'
  assert_contains "$AUTORESEARCH_SKILL" '(references/study-protocol.md)'
  assert_file_exists "${REPO_ROOT}/autoresearch/references/study-protocol.md"
  assert_contains "$AUTORESEARCH_LIFECYCLE" 'Delegate wake authority capture, delivery state, reconciliation, retries, root delivery, and owned goal waits to `$notify-wake`.'
  assert_contains "$AUTORESEARCH_LIFECYCLE" 'Treat the research terminal record as canonical source truth.'
  assert_contains "$AUTORESEARCH_LIFECYCLE" 'Assign watchdog event delivery to the repository `$notify-wake` adapter or controller.'
  assert_contains "$AUTORESEARCH_LIFECYCLE" 'Provide an automated conformance check for these requirements.'
  assert_contains "$AUTORESEARCH_LIFECYCLE" 'Keep this skill responsible for research discipline, recoverability, and safety.'
  assert_not_contains "$AUTORESEARCH_SKILL" 'Weights & Biases'
  assert_not_contains "$AUTORESEARCH_SKILL" '[skip ci]'
  assert_not_contains "$AUTORESEARCH_SKILL" 'PyTorch'
  assert_contains "$AUTORESEARCH_INTERFACE" 'allow_implicit_invocation: false'
  assert_contains "$ROOT_GUIDANCE" 'strictly more than 10 minutes'
}

test_pull_request_contracts() {
  assert_file_exists "$AUDIT_SKILL"
  assert_file_exists "$AUDIT_PLAYBOOK"
  assert_file_exists "$GIT_WORKFLOW"
  assert_file_exists "$LIFECYCLE_SKILL"
  assert_file_exists "$LIFECYCLE_PLAYBOOK"

  assert_contains "$AUDIT_SKILL" 'required closing keyword'
  assert_contains "$AUDIT_SKILL" '(references/remediation-playbook.md)'
  assert_contains "$AUDIT_PLAYBOOK" '`## Motivation`, `## Solution`, `## Changes`, and `## Test plan`'
  assert_contains "$GIT_WORKFLOW" '## Test suite changes (Required when test coverage changed)'
  assert_contains "$AUDIT_PLAYBOOK" '`## Test suite changes (Required when test coverage changed)`'
  assert_contains "$AUDIT_PLAYBOOK" 'Fetch the created pull request again and verify its complete body'
  assert_not_contains "$AUDIT_SKILL" 'Adding automatic issue-closing keywords.'
  assert_not_contains "$AUDIT_SKILL" 'Addresses #N'

  assert_contains "$LIFECYCLE_SKILL" 'merged into the repository default branch'
  assert_contains "$LIFECYCLE_SKILL" 'state reason `completed`'
  assert_contains "$LIFECYCLE_SKILL" '(references/lifecycle-playbook.md)'
  assert_contains "$LIFECYCLE_PLAYBOOK" '`## Motivation`, `## Solution`, `## Changes`, and `## Test plan`'
  assert_contains "$LIFECYCLE_PLAYBOOK" '`## Test suite changes (Required when test coverage changed)`'
  assert_contains "$LIFECYCLE_PLAYBOOK" '`pull_request` field'
  assert_contains "$LIFECYCLE_PLAYBOOK" 'never send an issue-state update for it'
  assert_contains "$LIFECYCLE_PLAYBOOK" 'Re-fetch every issue changed during the iteration'
  assert_contains "$LIFECYCLE_PLAYBOOK" '| Issue closure |'

  assert_contains "$PR_AGENT_SOURCE" 'closing-linked issue'
  assert_contains "$PR_AGENT_SOURCE" '`pull_request` field'
  assert_contains "$PR_AGENT_SOURCE" 'Issue closure'
  assert_contains "$LIFECYCLE_SKILL" 'closing-linked issue state'
}

test_goal_mode_contract() {
  assert_file_exists "$GOAL_SKILL"
  assert_file_exists "$GOAL_INTERFACE"
  assert_file_exists "$REVIEW_SKILL"
  assert_file_exists "$REVIEW_INTERFACE"

  assert_contains "$GOAL_SKILL" 'Manual invocation grants permission for the current task'
  assert_contains "$GOAL_SKILL" '`get_goal`'
  assert_contains "$GOAL_SKILL" '`create_goal`'
  assert_contains "$GOAL_SKILL" '`update_goal`'
  assert_contains "$GOAL_SKILL" 'Outcome'
  assert_contains "$GOAL_SKILL" 'Constraints'
  assert_contains "$GOAL_SKILL" 'Verification'
  assert_contains "$GOAL_SKILL" '4,000 characters'
  assert_contains "$GOAL_SKILL" 'only when the user explicitly requests one'
  assert_contains "$GOAL_INTERFACE" 'default_prompt: "Use $goal-mode'
  assert_contains "$GOAL_INTERFACE" 'allow_implicit_invocation: false'

  assert_contains "$REVIEW_SKILL" 'Call `get_goal` before inspecting the repository.'
  assert_contains "$REVIEW_SKILL" 'call `create_goal` before initializing the loop'
  assert_contains "$REVIEW_SKILL" 'Do not replace an existing goal.'
  assert_contains "$REVIEW_INTERFACE" 'starts Goal Mode automatically when needed'
  assert_contains "$REVIEW_INTERFACE" 'allow_implicit_invocation: true'
  assert_not_contains "$REVIEW_SKILL" 'Start this workflow only when the current task is in Goal Mode.'
  assert_not_contains "$REVIEW_SKILL" '/goal Use $review-fix-loop'
}

test_autoresearch_contract() {
  assert_file_exists "$AUTORESEARCH_SKILL"
  assert_file_exists "$AUTORESEARCH_INTERFACE"

  assert_contains "$AUTORESEARCH_SKILL" 'Explicit `$autoresearch` invocation authorizes this skill to use `$git-github-workflow no pr`.'
  assert_contains "$AUTORESEARCH_SKILL" 'Explicit invocation also authorizes goal inspection, creation, and truthful terminal updates for the current study.'
  assert_contains "$AUTORESEARCH_SKILL" 'Do not create a pull request.'
  assert_contains "$AUTORESEARCH_SKILL" 'Call `get_goal` before the first study launch.'
  assert_contains "$AUTORESEARCH_SKILL" 'call `create_goal`'
  assert_contains "$AUTORESEARCH_SKILL" 'Do not replace an existing goal.'
  assert_contains "$AUTORESEARCH_SKILL" 'Call `update_goal` with `status=complete`'
  assert_contains "$AUTORESEARCH_SKILL" 'Do not set a goal token budget unless the user explicitly supplied one.'
  assert_not_contains "$AUTORESEARCH_SKILL" 'Do not treat invocation of this skill as authorization for Git publication'
  assert_not_contains "$AUTORESEARCH_SKILL" 'stop and ask the user to start one'
  assert_not_contains "$AUTORESEARCH_SKILL" 'Obtain authorization and use `$git-github-workflow` for Git publication.'
  assert_contains "$AUTORESEARCH_INTERFACE" 'starts Goal Mode when needed and commits and pushes study changes without creating a pull request'
  assert_contains "$AUTORESEARCH_INTERFACE" 'allow_implicit_invocation: false'
}

test_root_alias_codex_home_is_rejected() {
  local codex_home="${TEST_ROOT}/root-codex-home"
  local output="${TEST_ROOT}/root-codex-home.out"
  ln -s / "$codex_home"

  if run_sync "$codex_home" --dry-run >"$output" 2>&1; then
    fail "expected a CODEX_HOME resolving to root to be rejected"
  fi

  assert_contains "$output" 'Error: CODEX_HOME must resolve to a non-root absolute path.'
}

test_sync_does_not_require_gnu_realpath() {
  local codex_home
  local fake_bin="${TEST_ROOT}/bsd-realpath/bin"
  local output="${TEST_ROOT}/bsd-realpath.out"
  codex_home="$(new_codex_home bsd-realpath)"
  mkdir -p "$fake_bin"
  printf '%s\n' \
    '#!/usr/bin/env bash' \
    'echo "realpath: illegal option -- -" >&2' \
    'exit 1' \
    >"${fake_bin}/realpath"
  chmod +x "${fake_bin}/realpath"

  if ! PATH="${fake_bin}:${PATH}" run_sync "$codex_home" --dry-run >"$output" 2>&1; then
    fail "expected sync not to depend on GNU realpath options"
  fi

  assert_not_contains "$output" 'realpath: illegal option -- -'
}

test_agent_validation_requires_python_with_tomllib() {
  local codex_home
  local fake_bin="${TEST_ROOT}/validator-python/bin"
  local output="${TEST_ROOT}/validator-python.out"
  codex_home="$(new_codex_home validator-python)"
  mkdir -p "$fake_bin"
  cat >"${fake_bin}/uv" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

is_agent_validation=false
has_supported_python=false
previous_argument=""
for argument in "$@"; do
  if [[ "$argument" == */validate_codex_agents.py ]]; then
    is_agent_validation=true
  elif [[ "$previous_argument" == --python && "$argument" == '>=3.11' ]]; then
    has_supported_python=true
  fi
  previous_argument="$argument"
done

if "$is_agent_validation" && ! "$has_supported_python"; then
  echo "ModuleNotFoundError: No module named 'tomllib'" >&2
  exit 1
fi

exec "${REAL_UV:?}" "$@"
EOF
  chmod +x "${fake_bin}/uv"

  if ! REAL_UV="$(command -v uv)" PATH="${fake_bin}:${PATH}" \
    run_sync "$codex_home" --dry-run >"$output" 2>&1; then
    fail "expected agent validation to select Python 3.11 or newer"
  fi

  assert_not_contains "$output" "No module named 'tomllib'"
}

test_missing_codex_home_dry_run_succeeds_without_writes() {
  local codex_home="${TEST_ROOT}/missing-codex-home/codex-home"
  local output="${TEST_ROOT}/missing-codex-home.out"

  if ! run_sync "$codex_home" --dry-run >"$output" 2>&1; then
    fail "expected dry-run to support a missing CODEX_HOME"
  fi

  assert_path_missing "$codex_home"
  assert_contains "$output" 'pr-lifecycle-reporter.toml'
  assert_contains "$output" 'citation-verifier.toml'
  assert_contains "$output" 'lightweight-reviewer.toml'
  assert_contains "$output" 'lightweight-editor.toml'
  assert_contains "$output" 'moderate-worker.toml'
  assert_contains "$output" 'consultant.toml'
  assert_contains "$output" 'max_threads = 8'
  assert_contains "$output" "default_subagent_model = \"${DEFAULT_SUBAGENT_MODEL}\""
  assert_contains "$output" "default_subagent_reasoning_effort = \"${DEFAULT_SUBAGENT_EFFORT}\""
}

test_dry_run_lists_files_with_quiet_rsync() {
  local codex_home="${TEST_ROOT}/quiet-rsync/codex-home"
  local claude_home="${TEST_ROOT}/quiet-rsync/claude-home"
  local fake_bin="${TEST_ROOT}/quiet-rsync/bin"
  local output="${TEST_ROOT}/quiet-rsync.out"
  mkdir -p "$fake_bin"
  cat >"${fake_bin}/rsync" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
is_dry_run=false
for argument in "$@"; do
  [[ "$argument" != --dry-run ]] || is_dry_run=true
done
# Reproduce a successful rsync dry run that omits file listings.
if "$is_dry_run"; then
  exec "${REAL_RSYNC:?}" "$@" >/dev/null
fi
exec "${REAL_RSYNC:?}" "$@"
EOF
  chmod +x "${fake_bin}/rsync"
  REAL_RSYNC="$(command -v rsync)" PATH="${fake_bin}:${PATH}" \
    run_sync "$codex_home" --dry-run >"$output" 2>&1
  assert_not_contains "$output" 'unbound variable'
  assert_contains "$output" 'Rendered 6 Codex agents.'
  if ! rg --fixed-strings --quiet 'pr-lifecycle-reporter.toml' "$output"; then
    sed -n '1,60p' "$output" >&2
    fail "expected a preview of the managed Codex agent definitions"
  fi
  assert_contains "$output" 'moderate-worker.toml'
  assert_path_missing "$codex_home"
  REAL_RSYNC="$(command -v rsync)" PATH="${fake_bin}:${PATH}" \
    run_claude_sync "$claude_home" --dry-run >"$output" 2>&1
  assert_contains "$output" 'moderate-worker.md'
  assert_path_missing "$claude_home"
}

test_dry_run_is_non_mutating() {
  local codex_home
  local before_hash
  local output="${TEST_ROOT}/dry-run.out"
  codex_home="$(new_codex_home dry-run)"

  cat >"${codex_home}/config.toml" <<'EOF'
model = "gpt-5.6-sol"

[agents]
max_threads = 4

[features]
apps = true
EOF
  before_hash="$(file_checksum "${codex_home}/config.toml")"

  run_sync "$codex_home" --dry-run >"$output"

  [[ "$(file_checksum "${codex_home}/config.toml")" == "$before_hash" ]] ||
    fail "dry run changed config.toml"
  assert_path_missing "${codex_home}/agents"
  assert_path_missing "${codex_home}/skills"
  assert_contains "$output" 'max_threads = 4'
  assert_contains "$output" 'max_threads = 8'
  assert_contains "$output" 'pr-lifecycle-reporter.toml'
  assert_contains "$output" 'citation-verifier.toml'
}

test_apply_syncs_agents_and_preserves_unrelated_state() {
  local codex_home
  local config_hash
  codex_home="$(new_codex_home apply)"

  mkdir -p "${codex_home}/agents"
  cat >"${codex_home}/agents/personal-agent.toml" <<'EOF'
name = "personal_agent"
description = "Unrelated personal agent."
developer_instructions = "Remain installed."
EOF
  cat >"${codex_home}/config.toml" <<'EOF'
model = "gpt-5.6-sol"

[agents]
max_threads = 4 # preserve this comment

[features]
apps = true
EOF

  run_sync "$codex_home" --apply --delete >/dev/null

  assert_files_equal "$PR_AGENT_SOURCE" "${codex_home}/agents/pr-lifecycle-reporter.toml"
  assert_files_equal "$CITATION_AGENT_SOURCE" "${codex_home}/agents/citation-verifier.toml"
  assert_files_equal "$REVIEWER_AGENT_SOURCE" "${codex_home}/agents/lightweight-reviewer.toml"
  assert_files_equal "$EDITOR_AGENT_SOURCE" "${codex_home}/agents/lightweight-editor.toml"
  assert_files_equal "$WORKER_AGENT_SOURCE" "${codex_home}/agents/moderate-worker.toml"
  assert_files_equal "$CONSULTANT_AGENT_SOURCE" "${codex_home}/agents/consultant.toml"
  assert_file_exists "${codex_home}/agents/personal-agent.toml"
  assert_files_equal "${REPO_ROOT}/AGENTS.md" "${codex_home}/AGENTS.md"
  assert_path_missing "${codex_home}/REPOSITORY.md"
  assert_path_missing "${codex_home}/skills/REPOSITORY.md"
  assert_file_exists "${codex_home}/skills/manage-pr-lifecycle/SKILL.md"
  assert_files_equal "$CITATION_SKILL" "${codex_home}/skills/citation-verifier/SKILL.md"
  assert_files_equal "$GOAL_SKILL" "${codex_home}/skills/goal-mode/SKILL.md"
  assert_files_equal "$REVIEW_SKILL" "${codex_home}/skills/review-fix-loop/SKILL.md"
  assert_files_equal "$AUTORESEARCH_SKILL" "${codex_home}/skills/autoresearch/SKILL.md"
  assert_files_equal "$AUTORESEARCH_INTERFACE" "${codex_home}/skills/autoresearch/agents/openai.yaml"
  assert_files_equal "$EMEND_SKILL" "${codex_home}/skills/emend/SKILL.md"
  assert_files_equal "$EMEND_INTERFACE" "${codex_home}/skills/emend/agents/openai.yaml"
  assert_files_equal "$EMEND_REFERENCE" "${codex_home}/skills/emend/references/asd-ste100.md"
  assert_files_equal "$EMEND_CHECKER" "${codex_home}/skills/emend/scripts/check_asd_ste100.py"
  [[ -x "${codex_home}/skills/emend/scripts/check_asd_ste100.py" ]] ||
    fail "synced ASD-STE100 checker must be executable"
  assert_files_equal "$NOTIFY_WAKE_SKILL" "${codex_home}/skills/notify-wake/SKILL.md"
  assert_files_equal "$NOTIFY_WAKE_SCRIPT" "${codex_home}/skills/notify-wake/scripts/notify_wake.py"
  [[ -x "${codex_home}/skills/notify-wake/scripts/notify_wake.py" ]] ||
    fail "synced notify-wake CLI entrypoint must be executable"
  assert_files_equal "$NOTIFY_WAKE_PROJECT" "${codex_home}/skills/notify-wake/pyproject.toml"
  assert_files_equal "$NOTIFY_WAKE_LOCK" "${codex_home}/skills/notify-wake/uv.lock"
  assert_path_missing "${codex_home}/skills/.codex"
  assert_path_missing "${codex_home}/skills/.agents"
  assert_path_missing "${codex_home}/skills/.github"
  assert_path_missing "${codex_home}/skills/.pytest_cache"
  assert_path_missing "${codex_home}/skills/.venv"
  assert_path_missing "${codex_home}/skills/review-fix-loop/scripts/__pycache__"
  assert_path_missing "${codex_home}/skills/node_modules"
  assert_contains "${codex_home}/config.toml" 'model = "gpt-5.6-sol"'
  assert_contains "${codex_home}/config.toml" 'max_threads = 8 # preserve this comment'
  assert_contains "${codex_home}/config.toml" "default_subagent_model = \"${DEFAULT_SUBAGENT_MODEL}\""
  assert_contains "${codex_home}/config.toml" "default_subagent_reasoning_effort = \"${DEFAULT_SUBAGENT_EFFORT}\""
  assert_contains "${codex_home}/config.toml" 'apps = true'
  assert_count 1 '^max_threads[[:space:]]*=' "${codex_home}/config.toml"

  config_hash="$(file_checksum "${codex_home}/config.toml")"
  run_sync "$codex_home" --apply >/dev/null
  [[ "$(file_checksum "${codex_home}/config.toml")" == "$config_hash" ]] ||
    fail "repeated apply changed config.toml"
}

test_apply_excludes_nested_python_artifacts() {
  local codex_home
  local synced_fixture
  codex_home="$(new_codex_home nested-python-artifacts)"
  synced_fixture="${codex_home}/skills/$(basename "$NESTED_ARTIFACT_FIXTURE")"

  mkdir -p \
    "${NESTED_ARTIFACT_FIXTURE}/.venv" \
    "${NESTED_ARTIFACT_FIXTURE}/.pytest_cache" \
    "${NESTED_ARTIFACT_FIXTURE}/.ruff_cache" \
    "${NESTED_ARTIFACT_FIXTURE}/dist" \
    "${NESTED_ARTIFACT_FIXTURE}/runtime/__pycache__"
  printf '%s\n' 'fixture' >"${NESTED_ARTIFACT_FIXTURE}/SKILL.md"
  printf '%s\n' 'artifact' >"${NESTED_ARTIFACT_FIXTURE}/.venv/sentinel"
  printf '%s\n' 'artifact' >"${NESTED_ARTIFACT_FIXTURE}/.pytest_cache/sentinel"
  printf '%s\n' 'artifact' >"${NESTED_ARTIFACT_FIXTURE}/.ruff_cache/sentinel"
  printf '%s\n' 'artifact' >"${NESTED_ARTIFACT_FIXTURE}/.coverage"
  printf '%s\n' 'artifact' >"${NESTED_ARTIFACT_FIXTURE}/dist/sentinel"
  printf '%s\n' 'artifact' >"${NESTED_ARTIFACT_FIXTURE}/runtime/__pycache__/sentinel"

  run_sync "$codex_home" --apply >/dev/null

  assert_file_exists "${synced_fixture}/SKILL.md"
  assert_path_missing "${synced_fixture}/.venv"
  assert_path_missing "${synced_fixture}/.pytest_cache"
  assert_path_missing "${synced_fixture}/.ruff_cache"
  assert_path_missing "${synced_fixture}/.coverage"
  assert_path_missing "${synced_fixture}/dist"
  assert_path_missing "${synced_fixture}/runtime/__pycache__"
}

test_existing_equal_or_higher_limits_are_unchanged() {
  local name
  local limit
  local codex_home
  local before_hash

  for name in equal higher; do
    if [[ "$name" == equal ]]; then
      limit=8
    else
      limit=12
    fi
    codex_home="$(new_codex_home "$name")"
    cat >"${codex_home}/config.toml" <<EOF
model = "gpt-5.6-sol"

[agents]
max_threads = ${limit}
default_subagent_model = "${DEFAULT_SUBAGENT_MODEL}"
default_subagent_reasoning_effort = "${DEFAULT_SUBAGENT_EFFORT}"
EOF
    before_hash="$(file_checksum "${codex_home}/config.toml")"

    run_sync "$codex_home" --apply >/dev/null

    [[ "$(file_checksum "${codex_home}/config.toml")" == "$before_hash" ]] ||
      fail "apply changed an existing max_threads value of $limit"
  done
}

test_existing_defaults_are_updated_without_other_changes() {
  local codex_home
  local config_hash
  codex_home="$(new_codex_home existing-defaults)"

  cat >"${codex_home}/config.toml" <<'EOF'
model = "gpt-5.6-sol" # keep the primary model

[agents]
max_threads = 12 # keep higher capacity
max_depth = 2 # keep this limit
default_subagent_model = "gpt-5.6-luna" # keep this comment
default_subagent_reasoning_effort = "medium" # keep this comment too

[features]
apps = true
EOF

  run_sync "$codex_home" --apply >/dev/null

  assert_contains "${codex_home}/config.toml" 'model = "gpt-5.6-sol" # keep the primary model'
  assert_contains "${codex_home}/config.toml" 'max_threads = 12 # keep higher capacity'
  assert_contains "${codex_home}/config.toml" 'max_depth = 2 # keep this limit'
  assert_contains "${codex_home}/config.toml" "default_subagent_model = \"${DEFAULT_SUBAGENT_MODEL}\" # keep this comment"
  assert_contains "${codex_home}/config.toml" "default_subagent_reasoning_effort = \"${DEFAULT_SUBAGENT_EFFORT}\" # keep this comment too"
  assert_contains "${codex_home}/config.toml" 'apps = true'

  config_hash="$(file_checksum "${codex_home}/config.toml")"
  run_sync "$codex_home" --apply >/dev/null
  [[ "$(file_checksum "${codex_home}/config.toml")" == "$config_hash" ]] ||
    fail "repeated apply changed the default subagent settings"
}

test_quoted_agents_header_syncs_without_rewriting_other_fields() {
  local codex_home
  codex_home="$(new_codex_home quoted-agents-header)"

  cat >"${codex_home}/config.toml" <<'EOF'
model = "gpt-5.6-sol" # keep the primary model

["agents"]
max_threads = 12 # keep higher capacity
default_subagent_model = "old" # keep this comment

[features]
apps = true
EOF

  run_sync "$codex_home" --apply >/dev/null

  assert_contains "${codex_home}/config.toml" '["agents"]'
  assert_contains "${codex_home}/config.toml" 'model = "gpt-5.6-sol" # keep the primary model'
  assert_contains "${codex_home}/config.toml" 'max_threads = 12 # keep higher capacity'
  assert_contains "${codex_home}/config.toml" "default_subagent_model = \"${DEFAULT_SUBAGENT_MODEL}\" # keep this comment"
  assert_contains "${codex_home}/config.toml" "default_subagent_reasoning_effort = \"${DEFAULT_SUBAGENT_EFFORT}\""
  assert_contains "${codex_home}/config.toml" 'apps = true'
}

test_missing_config_and_section_are_created() {
  local missing_config_home
  local missing_section_home
  missing_config_home="$(new_codex_home missing-config)"
  missing_section_home="$(new_codex_home missing-section)"

  run_sync "$missing_config_home" --apply >/dev/null
  assert_contains "${missing_config_home}/config.toml" '[agents]'
  assert_contains "${missing_config_home}/config.toml" 'max_threads = 8'
  assert_contains "${missing_config_home}/config.toml" "default_subagent_model = \"${DEFAULT_SUBAGENT_MODEL}\""
  assert_contains "${missing_config_home}/config.toml" "default_subagent_reasoning_effort = \"${DEFAULT_SUBAGENT_EFFORT}\""

  cat >"${missing_section_home}/config.toml" <<'EOF'
model = "gpt-5.6-sol"

[features]
apps = true
EOF
  run_sync "$missing_section_home" --apply >/dev/null
  assert_contains "${missing_section_home}/config.toml" 'model = "gpt-5.6-sol"'
  assert_contains "${missing_section_home}/config.toml" 'apps = true'
  assert_contains "${missing_section_home}/config.toml" '[agents]'
  assert_contains "${missing_section_home}/config.toml" 'max_threads = 8'
  assert_contains "${missing_section_home}/config.toml" "default_subagent_model = \"${DEFAULT_SUBAGENT_MODEL}\""
  assert_contains "${missing_section_home}/config.toml" "default_subagent_reasoning_effort = \"${DEFAULT_SUBAGENT_EFFORT}\""
}

test_missing_limit_is_inserted_in_existing_section() {
  local codex_home
  codex_home="$(new_codex_home missing-limit)"

  cat >"${codex_home}/config.toml" <<'EOF'
[agents]
max_depth = 2

[features]
apps = true
EOF

  run_sync "$codex_home" --apply >/dev/null

  assert_contains "${codex_home}/config.toml" 'max_depth = 2'
  assert_contains "${codex_home}/config.toml" 'max_threads = 8'
  assert_contains "${codex_home}/config.toml" "default_subagent_model = \"${DEFAULT_SUBAGENT_MODEL}\""
  assert_contains "${codex_home}/config.toml" "default_subagent_reasoning_effort = \"${DEFAULT_SUBAGENT_EFFORT}\""
  assert_contains "${codex_home}/config.toml" 'apps = true'
  [[ "$(sed -n '/^\[agents\]$/,/^\[/p' "${codex_home}/config.toml" | rg --count-matches '^max_threads = 8$')" == 1 ]] ||
    fail "max_threads was not inserted into the existing agents section"
}

test_malformed_or_conflicting_config_is_rejected_atomically() {
  local name
  local codex_home
  local before_hash
  local output

  for name in malformed zero conflicting; do
    codex_home="$(new_codex_home "$name")"
    output="${TEST_ROOT}/${name}.out"
    if [[ "$name" == malformed ]]; then
      cat >"${codex_home}/config.toml" <<'EOF'
[agents]
max_threads = "four"
EOF
    elif [[ "$name" == zero ]]; then
      cat >"${codex_home}/config.toml" <<'EOF'
[agents]
max_threads = 0
EOF
    else
      cat >"${codex_home}/config.toml" <<'EOF'
[agents]
max_threads = 4

[agents]
max_threads = 6
EOF
    fi
    before_hash="$(file_checksum "${codex_home}/config.toml")"

    if run_sync "$codex_home" --apply >"$output" 2>&1; then
      fail "expected $name config to be rejected"
    fi

    [[ "$(file_checksum "${codex_home}/config.toml")" == "$before_hash" ]] ||
      fail "rejected $name config was modified"
    assert_path_missing "${codex_home}/agents"
    assert_contains "$output" 'Error:'
  done
}

test_strict_config_failure_is_rejected_before_sync() {
  local codex_home
  local config_hash
  local output="${TEST_ROOT}/strict-config-failure.out"
  codex_home="$(new_codex_home strict-config-failure)"

  cat >"${codex_home}/config.toml" <<'EOF'
model = [
EOF
  config_hash="$(file_checksum "${codex_home}/config.toml")"

  if run_sync "$codex_home" --apply >"$output" 2>&1; then
    fail "expected malformed global TOML to fail strict validation"
  fi

  [[ "$(file_checksum "${codex_home}/config.toml")" == "$config_hash" ]] ||
    fail "strict validation failure changed config.toml"
  assert_path_missing "${codex_home}/agents"
  assert_path_missing "${codex_home}/skills"
  assert_contains "$output" 'Error: cannot render personal Codex config:'
}

test_invalid_personal_agents_are_rejected_before_sync() {
  local fixture_name codex_home output
  for fixture_name in malformed missing-required invalid-setting; do
    codex_home="$(new_codex_home "${fixture_name}-agent")"
    output="${TEST_ROOT}/${fixture_name}-agent.out"
    mkdir -p "${codex_home}/agents"
    if [[ "$fixture_name" == malformed ]]; then
      printf '%s\n' 'name = [' >"${codex_home}/agents/personal.toml"
    elif [[ "$fixture_name" == missing-required ]]; then
      printf '%s\n' 'name = "personal"' 'description = ""' \
        'developer_instructions = "Instructions."' >"${codex_home}/agents/personal.toml"
    else
      printf '%s\n' 'name = "personal"' 'description = "Personal agent."' \
        'developer_instructions = "Instructions."' 'sandbox_mode = "invalid"' \
        >"${codex_home}/agents/personal.toml"
    fi
    if run_sync "$codex_home" --apply >"$output" 2>&1; then
      fail "expected the $fixture_name personal agent to fail validation"
    fi
    assert_path_missing "${codex_home}/skills"
    assert_path_missing "${codex_home}/config.toml"
    assert_contains "$output" 'Error: standalone Codex agent validation failed.'
  done
}

test_model_failure_blocks_both_targets() {
  local codex_home claude_home output
  codex_home="$(new_codex_home model-failure)"
  claude_home="$(new_claude_home model-failure)"
  output="${TEST_ROOT}/model-failure.out"
  printf '%s\n' '{"data":[],"nextCursor":null}' >"${TEST_ROOT}/empty-models.json"
  if CODEX_HOME="$codex_home" CLAUDE_CONFIG_DIR="$claude_home" \
    "$SYNC_SCRIPT" --model-list "${TEST_ROOT}/empty-models.json" --apply >"$output" 2>&1; then
    fail "expected missing models to stop both targets"
  fi
  assert_contains "$output" 'Error: cannot resolve Codex models:'
  assert_path_missing "${codex_home}/config.toml"
  assert_path_missing "${codex_home}/agents"
  assert_path_missing "${claude_home}/settings.json"
  assert_path_missing "${claude_home}/agents"
}

test_saved_evidence_skips_discovery_and_pin_is_temporary() {
  local codex_home fake_bin output
  codex_home="$(new_codex_home saved-models)"
  fake_bin="${TEST_ROOT}/saved-models-bin"
  output="${TEST_ROOT}/saved-models.out"
  mkdir -p "$fake_bin"
  cat >"${fake_bin}/codex" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == app-server && "${2:-}" != --strict-config ]]; then
  echo 'Unexpected model discovery' >&2
  exit 1
fi
exec "${REAL_CODEX:?}" "$@"
EOF
  chmod +x "${fake_bin}/codex"
  REAL_CODEX="$(command -v codex)" PATH="${fake_bin}:${PATH}" \
    run_sync "$codex_home" --apply --pin-model balanced=gpt-6-sol >"$output" 2>&1
  assert_contains "$output" 'availability not verified'
  assert_contains "$output" 'pinned for this invocation'
  assert_contains "${codex_home}/agents/moderate-worker.toml" 'model = "gpt-6-sol"'
  REAL_CODEX="$(command -v codex)" PATH="${fake_bin}:${PATH}" \
    run_sync "$codex_home" --apply >"$output" 2>&1
  assert_contains "${codex_home}/agents/moderate-worker.toml" 'model = "gpt-6.1-sol"'
  assert_files_equal "$EDITOR_AGENT_SOURCE" "${codex_home}/agents/lightweight-editor.toml"
}

test_discovery_failure_preserves_existing_targets() {
  local codex_home claude_home fake_bin output codex_hash claude_hash
  codex_home="$(new_codex_home discovery-failure)"
  claude_home="$(new_claude_home discovery-failure)"
  fake_bin="${TEST_ROOT}/discovery-failure-bin"
  output="${TEST_ROOT}/discovery-failure.out"
  mkdir -p "$fake_bin"
  printf '%s\n' '#!/usr/bin/env bash' 'exit 1' >"${fake_bin}/codex"
  chmod +x "${fake_bin}/codex"
  printf '%s\n' 'model = "gpt-6-sol"' >"${codex_home}/config.toml"
  printf '%s\n' '{"editorMode":"vim"}' >"${claude_home}/settings.json"
  codex_hash="$(file_checksum "${codex_home}/config.toml")"
  claude_hash="$(file_checksum "${claude_home}/settings.json")"
  if PATH="${fake_bin}:${PATH}" CODEX_HOME="$codex_home" CLAUDE_CONFIG_DIR="$claude_home" \
    "$SYNC_SCRIPT" --apply >"$output" 2>&1; then
    fail "expected discovery failure to stop both targets"
  fi
  assert_contains "$output" 'Error: cannot resolve Codex models:'
  [[ "$(file_checksum "${codex_home}/config.toml")" == "$codex_hash" ]] ||
    fail "discovery failure changed Codex config"
  [[ "$(file_checksum "${claude_home}/settings.json")" == "$claude_hash" ]] ||
    fail "discovery failure changed Claude settings"
  assert_path_missing "${codex_home}/agents"
  assert_path_missing "${codex_home}/skills"
  assert_path_missing "${claude_home}/agents"
  assert_path_missing "${claude_home}/skills"
}

test_claude_dry_run_is_non_mutating() {
  local claude_home
  local codex_home
  local output="${TEST_ROOT}/claude-dry-run.out"
  claude_home="$(new_claude_home claude-dry-run)"
  codex_home="$(new_codex_home claude-dry-run)"
  printf '%s\n' '{"editorMode": "vim"}' >"${claude_home}/settings.json"
  local before_hash
  before_hash="$(file_checksum "${claude_home}/settings.json")"

  CODEX_HOME="$codex_home" run_claude_sync "$claude_home" --dry-run >"$output"

  [[ "$(file_checksum "${claude_home}/settings.json")" == "$before_hash" ]] ||
    fail "Claude dry run changed settings.json"
  assert_path_missing "${claude_home}/agents"
  assert_path_missing "${claude_home}/skills"
  assert_path_missing "${claude_home}/CLAUDE.md"
  assert_path_missing "${claude_home}/AGENTS.md"
  assert_path_missing "${codex_home}/skills"
  assert_contains "$output" 'moderate-worker.md'
  assert_contains "$output" '"CLAUDE_CODE_SUBAGENT_MODEL": "sonnet"'
  assert_contains "$output" '+@AGENTS.md'
  assert_contains "$output" "No private Claude settings overlay at ${SKILLS_CLAUDE_PRIVATE_SETTINGS}"
}

test_claude_sync_does_not_invoke_codex() {
  local claude_home
  local fake_bin="${TEST_ROOT}/no-codex/bin"
  local output="${TEST_ROOT}/no-codex.out"
  local command_name
  claude_home="$(new_claude_home no-codex)"
  mkdir -p "$fake_bin"
  for command_name in diff git rsync uv cmp; do
    ln -s "$(command -v "$command_name")" "${fake_bin}/${command_name}"
  done

  cat >"${fake_bin}/codex" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' 'called' >>"${CODEX_PROBE_LOG:?}"
exit 1
EOF
  chmod +x "${fake_bin}/codex"
  if ! CODEX_PROBE_LOG="${TEST_ROOT}/codex-probe.log" PATH="${fake_bin}:/usr/bin:/bin" run_claude_sync "$claude_home" --dry-run \
    >"$output" 2>&1; then
    sed -n '1,40p' "$output" >&2
    fail "expected the Claude target to run without codex"
  fi
  assert_path_missing "${TEST_ROOT}/codex-probe.log"
  if CODEX_PROBE_LOG="${TEST_ROOT}/codex-probe.log" PATH="${fake_bin}:/usr/bin:/bin" CODEX_HOME="${TEST_ROOT}/no-codex/codex-home" \
    "$SYNC_SCRIPT" --dry-run >"$output" 2>&1; then
    fail "expected the default targets to require codex"
  fi
  assert_file_exists "${TEST_ROOT}/codex-probe.log"
  assert_contains "$output" 'Error: cannot resolve Codex models:'
}

test_claude_apply_exports_adapted_skills_and_agents() {
  local claude_home
  local codex_home
  local agents_hash
  local skill_hash
  claude_home="$(new_claude_home claude-apply)"
  codex_home="$(new_codex_home claude-apply)"

  mkdir -p "${claude_home}/agents" "${claude_home}/skills/personal-skill"
  printf '%s\n' '---' 'name: personal' 'description: Keep.' '---' 'Keep.' \
    >"${claude_home}/agents/personal.md"
  printf '%s\n' 'personal' >"${claude_home}/skills/personal-skill/SKILL.md"
  printf '%s\n' '# Personal guidance' >"${claude_home}/CLAUDE.md"
  printf '%s\n' '{"editorMode": "vim", "env": {"KEEP": "1"}}' >"${claude_home}/settings.json"

  CODEX_HOME="$codex_home" run_claude_sync "$claude_home" --apply --delete >/dev/null

  assert_path_missing "${codex_home}/skills"
  assert_path_missing "${codex_home}/AGENTS.md"
  assert_file_exists "${claude_home}/agents/personal.md"
  assert_path_missing "${claude_home}/skills/personal-skill"
  assert_files_equal "${REPO_ROOT}/.claude/agents/moderate-worker.md" \
    "${claude_home}/agents/moderate-worker.md"
  assert_contains "${claude_home}/agents/moderate-worker.md" 'model: opus'
  assert_contains "${claude_home}/agents/consultant.md" 'model: fable'
  assert_contains "${claude_home}/agents/lightweight-reviewer.md" 'model: sonnet'
  assert_contains "${claude_home}/agents/lightweight-reviewer.md" 'disallowedTools: Edit, Write, NotebookEdit'
  assert_not_contains "${claude_home}/agents/moderate-worker.md" 'disallowedTools'
  assert_contains "${claude_home}/agents/citation-verifier.md" 'Use /citation-verifier for every assignment'

  assert_path_missing "${claude_home}/skills/goal-mode"
  assert_path_missing "${claude_home}/skills/notify-wake"
  assert_path_missing "${claude_home}/skills/.claude"
  assert_path_missing "${claude_home}/skills/.codex"
  assert_path_missing "${claude_home}/skills/scripts"
  assert_files_equal "$CITATION_SKILL" "${claude_home}/skills/citation-verifier/SKILL.md"
  assert_files_equal "$EMEND_CHECKER" "${claude_home}/skills/emend/scripts/check_asd_ste100.py"
  [[ -x "${claude_home}/skills/emend/scripts/check_asd_ste100.py" ]] ||
    fail "Claude skill scripts must stay executable"
  [[ -z "$(find "${claude_home}/skills" -name openai.yaml)" ]] ||
    fail "Codex interface files must not be exported to Claude"
  assert_contains "${claude_home}/skills/autoresearch/SKILL.md" 'disable-model-invocation: true'
  assert_not_contains "${claude_home}/skills/emend/SKILL.md" 'disable-model-invocation'
  assert_files_equal "${REPO_ROOT}/.claude/overlays/skills/review-fix-loop/SKILL.md" \
    "${claude_home}/skills/review-fix-loop/SKILL.md"
  assert_not_contains "${claude_home}/skills/review-fix-loop/SKILL.md" 'disable-model-invocation'
  assert_files_equal "${REPO_ROOT}/review-fix-loop/scripts/run_review.py" \
    "${claude_home}/skills/review-fix-loop/scripts/run_review.py"
  assert_path_missing "${claude_home}/skills/review-fix-loop/scripts/run_review_claude.py"

  assert_contains "${claude_home}/CLAUDE.md" '# Personal guidance'
  assert_count 1 '^@AGENTS\.md$' "${claude_home}/CLAUDE.md"
  assert_not_contains "${claude_home}/AGENTS.md" 'codex-only'
  assert_not_contains "${claude_home}/AGENTS.md" 'notify-wake'
  assert_not_contains "${claude_home}/AGENTS.md" 'clock.sleep'
  assert_not_contains "${claude_home}/AGENTS.md" 'Luna'
  assert_not_contains "${claude_home}/AGENTS.md" 'Astra'
  assert_contains "${claude_home}/AGENTS.md" 'Fable primary agents do not use `consultant`.'
  assert_contains "${claude_home}/AGENTS.md" '`/emend`'
  assert_contains "${claude_home}/settings.json" '"editorMode": "vim"'
  assert_contains "${claude_home}/settings.json" '"KEEP": "1"'
  assert_contains "${claude_home}/settings.json" '"CLAUDE_CODE_SUBAGENT_MODEL": "sonnet"'
  assert_contains "${claude_home}/settings.json" '"CLAUDE_CODE_PLUGIN_DIR_WATCH": "1"'
  assert_contains "${claude_home}/settings.json" '"commit": ""'
  assert_contains "${claude_home}/settings.json" '"pr": ""'

  agents_hash="$(file_checksum "${claude_home}/CLAUDE.md")"
  skill_hash="$(file_checksum "${claude_home}/skills/autoresearch/SKILL.md")"
  CODEX_HOME="$codex_home" run_claude_sync "$claude_home" --apply >/dev/null
  [[ "$(file_checksum "${claude_home}/CLAUDE.md")" == "$agents_hash" ]] ||
    fail "repeated Claude apply changed CLAUDE.md"
  [[ "$(file_checksum "${claude_home}/skills/autoresearch/SKILL.md")" == "$skill_hash" ]] ||
    fail "repeated Claude apply changed an adapted skill"
}

test_claude_invalid_settings_are_rejected_before_sync() {
  local claude_home
  local output="${TEST_ROOT}/claude-invalid-settings.out"
  claude_home="$(new_claude_home claude-invalid-settings)"
  printf '%s\n' '{"env": [' >"${claude_home}/settings.json"

  if run_claude_sync "$claude_home" --apply >"$output" 2>&1; then
    fail "expected malformed Claude settings to be rejected"
  fi

  assert_path_missing "${claude_home}/skills"
  assert_path_missing "${claude_home}/agents"
  assert_path_missing "${claude_home}/CLAUDE.md"
  assert_contains "$output" 'Error: cannot render Claude config:'
}

write_private_settings() {
  local path="$1"
  local mode="$2"

  printf '%s\n' '{"autoMode": {' \
    '  "environment": ["$defaults", "PRIVATE-ENV-SECRET"],' \
    '  "allow": ["$defaults", "PRIVATE-ALLOW-SECRET"]' \
    '}}' >"$path"
  chmod "$mode" "$path"
}

test_claude_private_settings_dry_run_hides_values() {
  local claude_home
  local private_settings
  local output="${TEST_ROOT}/claude-private-dry-run.out"
  local before_hash
  claude_home="$(new_claude_home claude-private-dry-run)"
  private_settings="${TEST_ROOT}/claude-private-dry-run/private.json"
  write_private_settings "$private_settings" 600
  printf '%s\n' '{"editorMode": "vim", "autoMode": {"allow": ["LOCAL-ALLOW-SECRET"]}}' \
    >"${claude_home}/settings.json"
  before_hash="$(file_checksum "${claude_home}/settings.json")"

  SKILLS_CLAUDE_PRIVATE_SETTINGS="$private_settings" \
    run_claude_sync "$claude_home" --dry-run >"$output" 2>&1

  [[ "$(file_checksum "${claude_home}/settings.json")" == "$before_hash" ]] ||
    fail "Claude dry run with an overlay changed settings.json"
  assert_contains "$output" "Private Claude settings overlay: ${private_settings}"
  assert_contains "$output" '  autoMode.environment: 2 entries to add'
  assert_contains "$output" '  autoMode.allow: 2 entries to add'
  assert_contains "$output" '"autoMode": "<private overlay>"'
  assert_contains "$output" '"CLAUDE_CODE_SUBAGENT_MODEL": "sonnet"'
  assert_not_contains "$output" 'SECRET'
}

test_claude_private_settings_apply_merges_and_is_idempotent() {
  local claude_home
  local private_settings
  local output="${TEST_ROOT}/claude-private-apply.out"
  local settings_hash
  claude_home="$(new_claude_home claude-private-apply)"
  private_settings="${TEST_ROOT}/claude-private-apply/private.json"
  write_private_settings "$private_settings" 600
  printf '%s\n' '{"editorMode": "vim", "hooks": {"Stop": []},' \
    '"autoMode": {"allow": ["LOCAL-ALLOW", "PRIVATE-ALLOW-SECRET"], "soft_deny": ["LOCAL-DENY"]}}' \
    >"${claude_home}/settings.json"

  SKILLS_CLAUDE_PRIVATE_SETTINGS="$private_settings" \
    run_claude_sync "$claude_home" --apply >"$output" 2>&1
  assert_not_contains "$output" 'SECRET'

  UV_NO_PROGRESS=1 uv run --no-project --no-cache --python '>=3.11' python -c '
import json, sys
settings = json.load(open(sys.argv[1]))
assert settings["editorMode"] == "vim", settings
assert settings["hooks"] == {"Stop": []}, settings
assert settings["autoMode"] == {
    "allow": ["LOCAL-ALLOW", "PRIVATE-ALLOW-SECRET", "$defaults"],
    "soft_deny": ["LOCAL-DENY"],
    "environment": ["$defaults", "PRIVATE-ENV-SECRET"],
}, settings["autoMode"]
' "${claude_home}/settings.json" || fail "private overlay merge produced wrong settings"

  settings_hash="$(file_checksum "${claude_home}/settings.json")"
  SKILLS_CLAUDE_PRIVATE_SETTINGS="$private_settings" \
    run_claude_sync "$claude_home" --apply >"$output" 2>&1
  [[ "$(file_checksum "${claude_home}/settings.json")" == "$settings_hash" ]] ||
    fail "repeated Claude apply with an overlay changed settings.json"
  assert_contains "$output" 'Claude settings already matches the source settings.'
}

test_claude_unsafe_private_settings_are_rejected_before_sync() {
  local claude_home
  local private_dir="${TEST_ROOT}/claude-private-unsafe"
  local output="${TEST_ROOT}/claude-private-unsafe.out"
  local overlay
  claude_home="$(new_claude_home claude-private-unsafe)"
  write_private_settings "${private_dir}/open.json" 644
  write_private_settings "${private_dir}/target.json" 600
  ln -s "${private_dir}/target.json" "${private_dir}/link.json"
  printf '%s\n' '["PRIVATE-LIST-SECRET"]' >"${private_dir}/list.json"
  chmod 600 "${private_dir}/list.json"
  printf '%s\n' '{"editorMode": "vim"}' >"${claude_home}/settings.json"

  for overlay in open link list; do
    if SKILLS_CLAUDE_PRIVATE_SETTINGS="${private_dir}/${overlay}.json" \
      run_claude_sync "$claude_home" --apply >"$output" 2>&1; then
      fail "expected the ${overlay} private overlay to be rejected"
    fi
    assert_contains "$output" 'Error: cannot render Claude config: private settings overlay'
    assert_not_contains "$output" 'SECRET'
    assert_contains "${claude_home}/settings.json" '{"editorMode": "vim"}'
    assert_path_missing "${claude_home}/skills"
    assert_path_missing "${claude_home}/agents"
  done
}

test_failed_claude_validation_blocks_codex_writes() {
  local claude_home
  local codex_home
  local output="${TEST_ROOT}/combined-failure.out"
  claude_home="$(new_claude_home combined-failure)"
  codex_home="$(new_codex_home combined-failure)"
  printf '%s\n' 'not json' >"${claude_home}/settings.json"

  if CODEX_HOME="$codex_home" CLAUDE_CONFIG_DIR="$claude_home" \
    "$SYNC_SCRIPT" --model-list "$MODEL_FIXTURE" --apply >"$output" 2>&1; then
    fail "expected a Claude validation failure to stop the combined sync"
  fi

  assert_path_missing "${codex_home}/skills"
  assert_path_missing "${codex_home}/config.toml"
  assert_path_missing "${claude_home}/skills"
}

test_root_alias_claude_home_is_rejected() {
  local claude_home="${TEST_ROOT}/root-claude-home"
  local output="${TEST_ROOT}/root-claude-home.out"
  ln -s / "$claude_home"

  if run_claude_sync "$claude_home" --dry-run >"$output" 2>&1; then
    fail "expected a CLAUDE_CONFIG_DIR resolving to root to be rejected"
  fi

  assert_contains "$output" 'Error: CLAUDE_CONFIG_DIR must resolve to a non-root absolute path.'
}

test_agent_source_contract
test_dry_run_lists_files_with_quiet_rsync
test_pull_request_contracts
test_goal_mode_contract
test_autoresearch_contract
test_root_alias_codex_home_is_rejected
test_sync_does_not_require_gnu_realpath
test_agent_validation_requires_python_with_tomllib
test_missing_codex_home_dry_run_succeeds_without_writes
test_dry_run_is_non_mutating
test_apply_syncs_agents_and_preserves_unrelated_state
test_apply_excludes_nested_python_artifacts
test_existing_equal_or_higher_limits_are_unchanged
test_existing_defaults_are_updated_without_other_changes
test_quoted_agents_header_syncs_without_rewriting_other_fields
test_missing_config_and_section_are_created
test_missing_limit_is_inserted_in_existing_section
test_malformed_or_conflicting_config_is_rejected_atomically
test_strict_config_failure_is_rejected_before_sync
test_invalid_personal_agents_are_rejected_before_sync
test_model_failure_blocks_both_targets
test_discovery_failure_preserves_existing_targets
test_saved_evidence_skips_discovery_and_pin_is_temporary
test_claude_dry_run_is_non_mutating
test_claude_sync_does_not_invoke_codex
test_claude_apply_exports_adapted_skills_and_agents
test_claude_invalid_settings_are_rejected_before_sync
test_claude_private_settings_dry_run_hides_values
test_claude_private_settings_apply_merges_and_is_idempotent
test_claude_unsafe_private_settings_are_rejected_before_sync
test_failed_claude_validation_blocks_codex_writes
test_root_alias_claude_home_is_rejected

echo "All sync integration tests passed."
