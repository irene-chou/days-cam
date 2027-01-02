#!/usr/bin/env bash
# Nightly test report (#822), run by the `report` job of .github/workflows/swift.yml.
# Reads the conclusions of this run's `test (…)` jobs and, when a shard failed, opens a `bug`
# issue titled "main 每晚測試失敗（<date>，<short SHA>）" or comments on the one already open.
# Cancelled shards (no runner picked them up) are not failures and never open an issue.
#
# Env: GH_TOKEN, REPO (owner/name), RUN_ID, RUN_ATTEMPT, HEAD_SHA;
#      SIMULATED=true marks the issue as a workflow self-test; DRY_RUN=1 prints instead of writing.
set -euo pipefail

: "${GH_TOKEN:?}" "${REPO:?}" "${RUN_ID:?}" "${RUN_ATTEMPT:?}" "${HEAD_SHA:?}"
TITLE_PREFIX="main 每晚測試失敗"
RUN_URL="https://github.com/$REPO/actions/runs/$RUN_ID/attempts/$RUN_ATTEMPT"
SHORT_SHA="${HEAD_SHA:0:7}"
TODAY=$(TZ=Asia/Taipei date +%Y-%m-%d)
SUMMARY="${GITHUB_STEP_SUMMARY:-/dev/null}"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

# Prints the `test (…)` jobs of one attempt as a JSON array.
test_jobs() {
  gh api "repos/$REPO/actions/runs/$RUN_ID/attempts/$1/jobs?per_page=100" \
    --jq '[.jobs[] | select(.name | startswith("test (")) | {name, conclusion, id, html_url}]'
}

# Prints the failing test names found in one job's log, one per line (nothing when unavailable).
failing_tests() {
  curl -fsSL -H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github+json" \
    "https://api.github.com/repos/$REPO/actions/jobs/$1/logs" 2>/dev/null \
    | grep -oE "Test Case '-\[[^]]+\]' failed" \
    | sed -E "s/^Test Case '-\[([A-Za-z0-9_]+\.)?([^ ]+) ([^]]+)\]' failed$/\2.\3/" \
    | sort -u || true
}

CURRENT=$(test_jobs "$RUN_ATTEMPT")
PREVIOUS='[]'
if [ "$RUN_ATTEMPT" -gt 1 ]; then
  PREVIOUS=$(test_jobs "$((RUN_ATTEMPT - 1))")
fi

# A shard that already failed in the previous attempt was reported then; only report new failures.
FAILED=$(jq -n --argjson cur "$CURRENT" --argjson prev "$PREVIOUS" \
  '[$cur[] | select(.conclusion == "failure") | select(.name as $n | any($prev[]; .name == $n and .conclusion == "failure") | not)]')
CANCELLED=$(jq -r '[.[] | select(.conclusion == "cancelled") | .name] | join("、")' <<<"$CURRENT")

{
  echo "## 每晚測試（${TODAY}，\`$SHORT_SHA\`，第 $RUN_ATTEMPT 次）"
  echo
  echo "| 分片 | 結果 |"
  echo "|---|---|"
  jq -r '.[] | select(.conclusion != "skipped") | "| \(.name) | \(.conclusion) |"' <<<"$CURRENT"
  echo
  if [ -n "$CANCELLED" ]; then
    if [ "$RUN_ATTEMPT" -gt 1 ]; then
      echo "**沒有跑到**：${CANCELLED}（重跑後仍被取消，排不到執行機）。不算失敗、不開 issue。"
    else
      echo "被取消（排不到執行機）：${CANCELLED}。不算失敗、不開 issue；排程的 run 會由 \`swift-retry.yml\` 自動重跑一次。"
    fi
  fi
} | tee -a "$SUMMARY"

if [ "$(jq length <<<"$FAILED")" = 0 ]; then
  echo "沒有新的失敗分片，不開 issue。" | tee -a "$SUMMARY"
  exit 0
fi

BODY="$WORK/body.md"
{
  if [ "${SIMULATED:-false}" = true ]; then
    echo "> 這是用 \`workflow_dispatch\` 驗證每晚流程產生的，不是 \`main\` 真的失敗。"
    echo
  fi
  echo "每晚對 \`main\` 的完整測試有分片失敗（${TODAY}）。"
  echo
  echo "- commit：[\`$SHORT_SHA\`](https://github.com/$REPO/commit/$HEAD_SHA)"
  echo "- run：${RUN_URL}（第 $RUN_ATTEMPT 次）"
  echo
  while IFS=$'\t' read -r name id url; do
    echo "### $name"
    echo
    echo "[job 記錄]($url)"
    echo
    TESTS=$(failing_tests "$id")
    if [ -n "$TESTS" ]; then
      while IFS= read -r test; do echo "- \`$test\`"; done <<<"$TESTS"
    else
      echo "取不到失敗的測試名（分片可能在跑測試前就失敗，或記錄讀不到），請看 job 記錄。"
    fi
    echo
  done < <(jq -r '.[] | [.name, (.id | tostring), .html_url] | @tsv' <<<"$FAILED")
  if [ -n "$CANCELLED" ]; then
    echo "另有分片被取消、沒有跑到：${CANCELLED}。"
    echo
  fi
  echo "處理：先在 \`main\` 重跑同一個測試確認不是偶發，再依失敗測試的所有權派修；修好後關閉這張。"
} > "$BODY"

# Listed through the issues API, not search: the search index lags behind a just-opened issue.
EXISTING=$(gh api "repos/$REPO/issues?state=open&labels=bug&per_page=100" \
  --jq "[.[] | select(.pull_request | not) | select(.title | startswith(\"$TITLE_PREFIX\")) | .number] | first // empty")

if [ "${DRY_RUN:-}" = 1 ]; then
  echo "DRY_RUN：existing=${EXISTING:-無}，title=${TITLE_PREFIX}（${TODAY}，${SHORT_SHA}）"
  cat "$BODY"
  exit 0
fi

if [ -n "$EXISTING" ]; then
  gh issue comment "$EXISTING" --repo "$REPO" --body-file "$BODY"
  echo "已有開著的 #${EXISTING}，改在那張留言。" | tee -a "$SUMMARY"
else
  URL=$(gh issue create --repo "$REPO" --title "${TITLE_PREFIX}（${TODAY}，${SHORT_SHA}）" --label bug --body-file "$BODY")
  echo "已開 issue：$URL" | tee -a "$SUMMARY"
fi
