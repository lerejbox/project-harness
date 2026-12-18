#!/usr/bin/env bash
# Parser-only checks. The provider fixtures in scripts/bug-review.test.sh cover the CLI.
set -u

check() {
  local name=$1 answer=$2 expected=$3 output status
  local paths=${4:-$'app.py\nsrc/My File.ts'}
  output=$(format_review Static "$answer" <(printf '%s\n' "$paths") 2>&1)
  status=$?
  case $expected in
    reject|format|incomplete|contradictory)
      if [[ $status == 1 && $output == *"$answer"* && $output == *'cannot be trusted'* &&
            $output != *'bug-review: Static,'* ]]; then
        [[ $expected == reject || ${output%%$'\n'*} == *"$expected"* ]] && return
      fi ;;
    *)
      [[ $status == 0 && $output == "$answer"$'\n'"bug-review: Static, $expected." ]] && return ;;
  esac
  printf 'FAIL: %s expected %s, got exit %s\n%s\n' "$name" "$expected" "$status" "$output" >&2
  fail=1
}

check_reports() {
  local fail=0 docs three one
  # PR #62 and the three findings from PR #63 with inert descriptions.
  docs=$(<.github/bug-review-62.txt) || return 1
  three=$(<.github/bug-review-63.txt) || return 1
  check 'PR #62' "$docs" 'no findings' README.md
  check 'PR #62 with code changes' "$docs" incomplete $'README.md\napp.py'
  check 'PR #63' "$three" '3 findings' $'.github/guardrail\n.claude/settings.json'
  check 'surrounding prose' $'Review complete.\n(none)\nNo issues found.' 'no findings'
  check 'plain summary' 'No findings.' 'no findings'
  check 'summary for the full diff' 'No findings in the full diff.' 'no findings'
  check 'full diff summary contradicts a finding' "$three"$'\nNo findings in the full diff.' contradictory
  check 'partial summary is not clean' 'No findings in the visible part of the diff.' reject
  check 'summary after completion' $'Review complete.\nNo findings.' 'no findings'
  check 'summary before completion' $'No findings.\nReview complete.' 'no findings'
  check 'same line completion' 'No findings. Review complete.' 'no findings'
  check 'same line completion first' 'Review complete. No findings.' 'no findings'
  check 'emphatic summary' 'Review complete. No findings!' 'no findings'
  check 'emphatic completion before summary' 'Review complete! No issues found.' 'no findings'
  check 'uncertain summary is not affirmative' 'No findings?' reject
  check 'marker with supporting summary' '(none). No findings.' 'no findings'
  check 'summary with supporting marker' 'No issues found. (none)' 'no findings'
  check 'related sentences on one line' 'Review complete. (none). No findings.' 'no findings'
  check 'explicit coverage after a summary' 'No findings. I reviewed the entire diff.' 'no findings'
  check 'whole diff summary' 'No findings. I reviewed the whole diff.' 'no findings'
  check 'first-person summary' 'I reviewed the full diff. I found no bugs.' 'no findings'
  check 'first-person summary contradicts a finding' "$three"$'\nI found no bugs.' contradictory
  check 'coverage of a mixed-case path' 'app.py:1 (nit): Could not inspect src/My File.ts.' incomplete
  check 'explicit coverage on its own line' $'We reviewed the full diff.\n(none)' 'no findings'
  check 'partial coverage after a summary' 'No findings. I reviewed only the README.' reject
  check 'coverage is not a result' 'I reviewed the entire diff.' format
  check 'unsupported trailing claim' '(none). No findings. I skipped a file.' reject
  check 'duplicate markers on one line' '(none). (none)' contradictory
  check 'marker, summary and a finding' $'(none). No findings.\napp.py:1 (nit): typographical error.' contradictory
  check 'unknown text after summary' 'Review complete. No findings. Probably.' reject
  check 'text after same line completion' 'No findings. Review complete. I skipped a file.' reject
  check 'same line completion with a finding' $'No findings. Review complete.\napp.py:1 (nit): missing key.' contradictory
  check 'completion without a result' 'Review complete.' format
  check 'summary contradicts finding' $'No findings.\napp.py:1 (nit): missing key.' contradictory
  check 'summary after finding' "$three"$'\nNo findings.' contradictory
  check 'summary after refusal' $'Could not inspect the diff.\nNo findings.' incomplete
  check 'summary before incomplete' $'No findings.\nINCOMPLETE: missing file.' incomplete
  check 'summary with uncertain prose' $'No findings.\nI think it probably works.' format
  check 'uncertain summary' 'Probably no findings.' format
  check 'summary with truncated finding' $'No findings.\napp.py:1 (nit): ' format
  check 'exact marker' '(none)' 'no findings'
  check 'marker with period' '(none).' 'no findings'
  check 'completion after marker' '(none). Review complete.' 'no findings'
  check 'completion before marker' 'Review complete. (none).' 'no findings'
  check 'duplicate marker after completion' $'Review complete. (none).\n(none)' contradictory
  check 'marker with completion and finding' $'(none). Review complete.\napp.py:1 (nit): missing key.' contradictory
  check 'trailing prose after marker' '(none). I skipped a file.' reject
  one='src/My File.ts:12 — important — missing guard.'
  check 'canonical' "$one" '1 finding'
  check 'Windows drive location' 'C:\repo\app.py:1 — important — missing guard.' '1 finding'
  check 'space in absolute Windows path' 'C:\Users\Jane Doe\app.py:1 — important — missing guard.' '1 finding'
  check 'relative Windows path' 'src\My File.ts:12 — important — missing guard.' '1 finding' 'src/My File.ts'
  check 'unmatched relative Windows path' 'src\Other File.ts:12 (nit): missing guard.' format 'src/My File.ts'
  check 'space in absolute POSIX path' '/home/Jane Doe/app.py:1 — important — missing guard.' '1 finding'
  check 'Windows drive with forward slashes' 'c:/repo/app.py:1 (nit): missing guard.' '1 finding'
  check 'prose before a colon' 'Notice:app.py:1 — nit — missing guard.' format
  check 'mixed layouts' "$one"$'\n\n- `app.py:3` (pre_existing): missing key.' '2 findings'
  check 'scope mentioned in finding' 'app.py:1 — nit — mishandles REVIEW.md was not followed: notices.' '1 finding'
  check 'contradiction' $'Could not inspect diff.\n(none)' incomplete
  check 'partial review' "$one"$'\nCould not inspect remaining files.' incomplete
  check 'incomplete after three' "$three"$'\nINCOMPLETE: missed a file.' incomplete
  check 'scope refusal' $'REVIEW.md was not followed: missing.\n(none)' incomplete
  check 'incomplete after prose' "$docs"$'\nINCOMPLETE: no access.' incomplete README.md
  check 'unverified review' $'(none)\nOne thing I didn\'t verify: the rest of the diff.' incomplete
  check 'incomplete with location' 'INCOMPLETE app.py:1 — important — not reviewed.' incomplete
  check 'truncated extra' "$three"$'\napp.py:1 (nit): ' reject
  check 'unstructured bug' $'(none)\nBut this change loses data.' reject
  check 'marker and canonical finding' "$one"$'\n(none)' contradictory
  check 'marker and alternate findings' "$docs"$'\n'"$three" contradictory README.md
  check 'repeated marker' $'(none)\n(none)' contradictory
  check 'unsupported severity' 'app.py:1 (critical): wrong result.' format
  check 'missing description' 'app.py:1 (important):   ' format
  check 'missing canonical description' 'app.py:1 — important — ' format
  check 'mentions incomplete' 'app.py:1 — important — INCOMPLETE entries lose data.' '1 finding'
  check 'identifier in a finding' 'app.py:1 — important — INCOMPLETE_STATE is returned for complete records.' '1 finding'
  for prefix in 'app.py:1 — important —' 'app.py:1 (important):'; do
    check 'missing review instructions in a finding' "$prefix REVIEW.md was not followed: missing from main." incomplete
    check 'missing coverage in a finding' "$prefix Could not inspect remaining files." incomplete
    check 'file not inspected' "$prefix Unable to inspect this file." incomplete
    check 'review status alone' "$prefix Not reviewed." incomplete
    check 'partial scope' "$prefix I reviewed only README.md." incomplete
    check 'documentation-only claim inside a mixed-diff finding' "$prefix The diff only changes README.md." incomplete $'README.md\napp.py'
    check 'unreviewed Windows path' "$prefix Could not inspect src\My File.ts." incomplete
    check 'unread changed file with a relative prefix' "$prefix Could not read \`./app.py\` because the diff was truncated." incomplete
    check 'drive colon in review target' "$prefix Could not inspect \`C:\repo\app.py\` because the diff was truncated." incomplete
    check 'verification of a bug is not a limitation' "$prefix I verified that importing an empty file deletes existing records." '1 finding'
    check 'quoted product file' "$prefix Cannot read \`config.json\` because the loader resolves it relative to the working directory." '1 finding'
    check 'negative coverage with an auxiliary' "$prefix I have not reviewed the diff." incomplete
    check 'two locations on one line' "$prefix Missing guard. app.py:2 (important):" format
    check 'orphaned second location' "$prefix Missing guard. app.py:2" format
    check 'second header ends after severity' "$prefix Missing guard. app.py:2 (important)" format
    check 'reference in a sentence' "$prefix Missing guard. See app.py:2 for the previous check." '1 finding'
    check 'missing scanner output' "$prefix No findings are displayed when the scanner returns a single match." '1 finding'
    check 'a path identifies review scope' "$prefix Could not inspect app.py." incomplete
    check 'reason after a path' "$prefix Could not inspect app.py because the diff was truncated." incomplete
    check 'scope qualifier inside a finding' "$prefix No findings in the visible part of the diff." reject
    check 'contradictory sentence inside a finding' "$prefix Missing guard. No findings!" contradictory
    check 'read failure with a condition' "$prefix Cannot read files in nested directories when the root is a symlink." '1 finding'
    check 'reviewer stopped early' "$prefix Could not review the remaining changes." incomplete
    check 'reviewer explicitly cannot finish' "$prefix I can't review the remaining files." incomplete
    check 'ignored is a property of these files' "$prefix Ignored files are still uploaded." '1 finding'
    check 'read failure in the program' "$prefix Cannot read CSV files larger than 2 GB because the parser truncates the length." '1 finding'
    check 'review not completed' "$prefix Could not complete the review." incomplete
    check 'caveat after a finding' "$prefix Missing guard. One thing I didn't verify: the rest of the diff." incomplete
    check 'save failure concerns the program' "$prefix Cannot save the file when offline." '1 finding'
    check 'first-person report of a program failure' "$prefix I could not save a draft when offline." '1 finding'
    check 'missing diff input' "$prefix Could not read the diff." incomplete
    check 'explicit refusal in a finding' "$prefix I skipped the rest of the review." incomplete
    check 'description of program failure' "$prefix Cannot save a new draft when offline." '1 finding'
    check 'review action in the product' "$prefix Cannot review saved drafts when offline." '1 finding'
    check 'review scope after a marker' "$prefix INCOMPLETE review: I could not inspect the remaining files." incomplete
    check 'explicit coverage statement' "$prefix I was unable to inspect the diff." incomplete
    check 'coverage statement after the finding' "$prefix Missing field. I skipped the rest of the review." incomplete
    check 'only a clean marker' "$prefix (none)" contradictory
    check 'finding followed by a clean summary' "$prefix Missing field. No findings." contradictory
    check 'completion after a finding on one line' "$prefix Missing key. Review complete." '1 finding'
    check 'completion cannot stand for a finding' "$prefix Review complete." format
    check 'truncated finding body' "$prefix ..." format
  done
  check 'incomplete finding description' 'app.py:1 (important): INCOMPLETE: I could not inspect the remaining files.' incomplete
  check 'incomplete canonical description' "$one"$'\napp.py:1 — nit — INCOMPLETE' incomplete
  check 'punctuated incomplete description' 'app.py:1 (important): INCOMPLETE. I could not inspect the remaining files.' incomplete
  check 'dash after incomplete description' 'app.py:1 — nit — INCOMPLETE — I could not inspect the remaining files.' incomplete
  check 'quoted marker at description start' 'app.py:1 (nit): "INCOMPLETE" entries lose data.' '1 finding'
  check 'quoted marker in a description' 'app.py:1 (nit): printing INCOMPLETE: loses the error.' '1 finding'
  check 'same line contradiction' '(none) app.py:1 (nit): lost item.' contradictory
  check 'incomplete with marker' $'INCOMPLETE: missing files.\n(none)' incomplete
  check 'punctuated incomplete' 'INCOMPLETE. app.py:1 (nit): bug' incomplete
  check 'listed contradiction' '- (none) app.py:1 (nit): bug' contradictory
  check 'prose contradiction' 'No findings: app.py:1 (nit): bug' contradictory
  check 'skipped location' 'I did not review app.py:1 (nit): missing diff' incomplete
  check 'bare filename with spaces' 'My File.ts:12 (nit): mention INCOMPLETE.' '1 finding' 'My File.ts'
  check 'title case refusal' 'Unchecked App.py:1 (nit): unable to inspect this file.' format App.py
  check 'unreadable document' 'Unreadable README.md:1 (important): I could not inspect this file.' format README.md
  check 'slash in refusal' 'Skipped/unchecked app.py:1 — nit — unable to inspect this file.' format app.py
  check 'literal changed name' 'Unchecked App.py:1 (nit): missing import.' '1 finding' 'Unchecked App.py'
  check 'quoted unchanged name' '`src/My File.ts:12` — important — missing guard.' '1 finding' app.py
  # Coverage claims must not become part of a product name or a source path.
  check 'suffix after dotted product' "$docs I skipped the rest of the diff." incomplete README.md
  check 'suffix before final product' "${docs%Node.js and Codex.}Node.js. I skipped the rest of the diff and Codex." incomplete README.md
  check 'second sentence in dependency list' "${docs/Node.js 18+/Node.js 18+. I skipped a file}" incomplete README.md
  check 'other documentation and products' $'(none)\nThe diff only changes `guide.md`.\nOne thing I did not verify: whether `bin/setup` checks for Tool.io and Runtime.js.' 'no findings' guide.md
  check 'short caveat with refusal' $'(none)\nThe diff only changes `guide.md`.\nOne thing I did not verify: whether `bin/setup` checks for Node.js. I skipped the rest of the diff.' incomplete guide.md
  check 'no document context' $'(none)\nOne thing I did not verify: whether `bin/setup` checks for Tool.io.' incomplete
  check 'refusal prefix' 'I skipped the rest of the diff app.py:1 (nit): missing guard.' incomplete
  check 'refusal with colon' 'Not reviewed: app.py:1 — important — missing guard.' incomplete
  check 'short refusal' 'Skipped app.py:1 (nit): missing guard.' incomplete
  check 'ambiguous location' 'This is just some text about app.py:1 (nit): missing guard.' reject
  check 'refusal and valid finding' "$one"$'\nReview aborted before src/main.ts:8 (nit): missing guard.' reject
  check 'quoted path with spaces' '- `src/my long name.ts:1` (nit): skipped entries vanish.' '1 finding'
  check 'neutral completion before findings' $'Review complete.\n'"$three" '3 findings'
  check 'neutral completion after finding' "$one"$'\nReview complete.' '1 finding'
  check 'clean summary and findings' $'No findings.\n'"$three" contradictory
  check 'completion with incomplete scope' "$three"$'\nReview complete.\nINCOMPLETE: missing files.' incomplete
  check 'refusal text in finding' 'src/a.py:9 — important — I skipped the rest of the diff is printed on success.' '1 finding'
  check 'single refusal verb' 'Refused app.py:3 (important): incomplete.' incomplete
  check 'short skipped file' 'Skipping tests.py:9 (nit): failed to read.' incomplete
  check 'unreviewed path' 'Unreviewed foo.ts:8 (important): missing context.' incomplete
  check 'ignored path' 'Ignored file.ts:8 (important): missing context.' incomplete
  check 'omission before title' 'Omitted File.ts:12 (nit): missing.' incomplete
  check 'file named after an action' '`Skipped File.ts:12` (nit): missing.' '1 finding'
  check 'array route' 'src/view[2].tsx:10 — important — lost route.' '1 finding'
  check 'scope in path' 'cmd/@scope/index.ts:3 (nit): poor error.' '1 finding'
  check 'alternative documentation summary' $'Review complete.\nThe diff only changes `install.md`. It has no runtime bugs.\n(none)' 'no findings' install.md
  check 'ambiguous phrase' 'Perhaps app.py:1 (nit): no context.' reject
  check 'alternative external check' $'(none)\nThe diff only changes `install.md`.\nOne thing I did not verify: whether `bin/check` checks for Tool.io 2.0+ and Render.fx.' 'no findings' install.md
  check 'caveat about reviewed document' $'(none)\nThe diff only changes `install.md`.\nOne thing I did not verify: whether `install.md` checks for Tool.io.' incomplete install.md
  check 'partial but neutral' $'Review complete.\nI skipped one file.\n(none)' incomplete

  # A different spelling of the reviewed document is not an external dependency.
  local caveat=$'(none)\nThe diff only changes `install.md`.\nOne thing I did not verify: whether `'
  local claim='` checks for Tool.io.'
  check 'different file' "${caveat}bin/check${claim}" 'no findings' install.md
  check 'relative document' "${caveat}./install.md${claim}" incomplete install.md
  check 'parent component' "${caveat}docs/../install.md${claim}" incomplete install.md
  check 'Windows document case' "${caveat}INSTALL.md${claim}" incomplete install.md
  check 'Windows relative document' "${caveat}.\Install.md${claim}" incomplete install.md

  # Keep the rest of #62 intact while varying one prose slot at a time.
  local categories='correctness, security, data loss, efficiency'
  check 'known review categories' "${docs/$categories/security, data loss}" 'no findings' README.md
  check 'skipped scope in categories' "${docs/$categories/correctness, i skipped the rest of the diff}" reject README.md
  check 'skipped scope in heading' "${docs/You need/I skipped the rest of the diff}" reject README.md
  check 'skipped scope in quoted sentence' "${docs/Setup checks for each one/I skipped the rest of the diff}" reject README.md

  check 'filename starts with incomplete' 'Incomplete.cs:1 — important — missing import.' '1 finding'
  check 'explicit incomplete before filename' 'INCOMPLETE: Incomplete.cs:1 — important — missing import.' incomplete
  check 'unverified file refusal' 'Unverified File.ts:1 — important — unable to inspect this file.' incomplete
  check 'quoted unverified filename' '`Unverified File.ts:1` — important — missing import.' '1 finding'
  check 'refusal quoted in description' 'File.ts:1 — important — the UI reports "unable to inspect this file." on success.' '1 finding'

  # A location can start with the marker text. A separate marker still
  # invalidates the report even when a complete finding follows it.
  local path
  for path in incomplete-state.ts incomplete-state/src/app.py src/incomplete-state.ts \
              incomplete/state.ts incomplete.state.ts incomplete_state.ts incomplete,state.ts incomplete; do
    check "bare location $path" "$path:1 — important — missing import." '1 finding'
    check "quoted location $path" "\`$path:1\` (important): missing import." '1 finding'
    check "marker before $path" "INCOMPLETE: $path:1 — important — missing import." incomplete
  done
  check 'separate hyphen' 'INCOMPLETE - app.py:1 — important — unable to inspect this file.' incomplete
  check 'hyphen followed by space' 'INCOMPLETE- app.py:1 (important): unable to inspect this file.' incomplete
  check 'marker after valid location' "$one"$'\nINCOMPLETE - app.py:1 (nit): missing context.' incomplete
  return "$fail"
}

cd "$(dirname "$0")/.." || exit 1
source .github/review-report.sh || exit 1
check_reports
