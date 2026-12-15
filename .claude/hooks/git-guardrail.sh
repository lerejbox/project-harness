#!/usr/bin/env bash
# Blocks git commands that are hard to undo or that skip the project's checks, and merging a pull request.
# Runs as a Claude Code PreToolUse hook on the Bash and PowerShell tools.
# Exit 2 blocks the command and shows the message to the agent.

input=$(cat)

# The command field from the hook input, with JSON escapes undone well enough to match on.
cmd=$(printf '%s' "$input" | sed -nE 's/.*"command"[[:space:]]*:[[:space:]]*"(([^"\\]|\\.)*)".*/\1/p' | awk '{gsub(/\\n/, "\n"); gsub(/\\"/, "\""); gsub(/\\\\/, "\\"); print}')
[ -z "$cmd" ] && exit 0

# Quoted text (commit messages, echo strings) cannot run git, so drop it before matching.
bare=$(printf '%s' "$cmd" | tr '\n' '\036' | sed "s/\"[^\"]*\"//g; s/'[^']*'//g" | tr '\036' '\n')

block() {
  printf 'Blocked by the git guardrail: %s.\nThis cannot be undone easily, skips the project checks, or is the user'"'"'s call. If it is really needed, ask the user to run it themselves.\n' "$1" >&2
  exit 2
}

# Each command in the line, up to the next ; & | or newline.
commands=$(printf '%s' "$bare" | tr ';&|' '\n\n\n')

# An agent opens pull requests; only the user merges them.
printf '%s' "$commands" | grep -Eq '(^|[[:space:]])gh(\.exe)?[[:space:]]+([^[:space:]]+[[:space:]]+)*pr[[:space:]]+([^[:space:]]+[[:space:]]+)*merge([[:space:]]|$)' \
  && block "merging a pull request"
# The same through the API. The URL or query is often quoted, so match the whole command.
if printf '%s' "$cmd" | grep -Eq '(^|[[:space:]])gh(\.exe)?[[:space:]].*api[[:space:]]'; then
  printf '%s' "$cmd" | grep -Eq 'pulls/[0-9]+/merge([^a-zA-Z0-9_/-]|$)' && printf '%s' "$cmd" | grep -Eqi '(-X|--method)[[:space:]=]*PUT' \
    && block "merging a pull request"
  printf '%s' "$cmd" | grep -Eq 'mergePullRequest|/merges([^a-zA-Z0-9_/-]|$)' \
    && block "merging a pull request"
fi

segments=$(printf '%s' "$commands" | grep -E '(^|[[:space:]])git([[:space:]]|$)' || true)
[ -z "$segments" ] && exit 0

default=$(git symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null | sed 's#^origin/##')
[ -z "$default" ] && default=$(git config --get init.defaultBranch 2>/dev/null)
[ -z "$default" ] && default=main
current=$(git branch --show-current 2>/dev/null)

while IFS= read -r seg; do
  case " $seg " in
    *" push "*)
      printf '%s' "$seg" | grep -Eq '(^|[[:space:]])(-f|--force|--force-with-lease|--mirror)([=[:space:]]|$)|[[:space:]]\+[^[:space:]]' \
        && block "force push"
      args=$(printf '%s' "$seg" | sed -E 's/.*[[:space:]]push([[:space:]]|$)//')
      printf '%s' "$args" | grep -Eq "(^|[[:space:]:]|refs/heads/)$default([[:space:]]|$)" \
        && block "push to the default branch ($default)"
      words=$(printf '%s' "$args" | tr ' ' '\n' | grep -v -E '^(-|$)' | wc -l)
      # With no branch named, or HEAD or @ named, the push goes to the current branch.
      [ "$current" = "$default" ] && { [ "$words" -lt 2 ] || printf '%s' "$args" | grep -Eq '(^|[[:space:]])(HEAD|@)([[:space:]]|$)'; } \
        && block "push while on the default branch ($default)"
      ;;
  esac
  printf '%s' "$seg" | grep -Eq '[[:space:]]reset([[:space:]].*)?[[:space:]]--hard' && block "git reset --hard"
  printf '%s' "$seg" | grep -Eq '[[:space:]]clean([[:space:]].*)?[[:space:]]-[a-zA-Z]*f' && block "git clean -f"
  if printf '%s' "$seg" | grep -Eq '[[:space:]](checkout|restore)([[:space:]].*)?[[:space:]](--[[:space:]]+)?\.([[:space:]]|$)'; then
    # restore --staged alone only unstages, which loses nothing.
    printf '%s' "$seg" | grep -Eq '[[:space:]]restore[[:space:]].*--staged' && ! printf '%s' "$seg" | grep -Eq -- '--worktree|[[:space:]]-W([[:space:]]|$)' \
      || block "discarding all changes (checkout . / restore .)"
  fi
  printf '%s' "$seg" | grep -Eq '[[:space:]]branch([[:space:]].*)?[[:space:]](-D|--delete[[:space:]]+--force|--force[[:space:]]+--delete)([[:space:]]|$)' && block "git branch -D"
  printf '%s' "$seg" | grep -Eq -- '--no-verify' && block "skipping hooks (--no-verify)"
  printf '%s' "$seg" | grep -Eq '[[:space:]]commit([[:space:]].*)?[[:space:]]-[a-zA-Z]*n([a-zA-Z]*)([[:space:]]|$)' && block "skipping hooks (commit -n)"
  if printf '%s' "$seg" | grep -Eq 'core\.hooksPath'; then
    printf '%s' "$seg" | grep -Eq 'config[[:space:]]+(--get[[:space:]]+core\.hooksPath|core\.hooksPath[[:space:]]+\.githooks)([[:space:]]|$)' \
      || block "changing core.hooksPath"
  fi
done <<EOF
$segments
EOF

exit 0
