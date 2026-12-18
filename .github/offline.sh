# Source with the suite's private temporary directory before starting any fixtures.
# A drive colon splits a stub directory into two PATH entries.
if [[ "$1" != /* || "$1" == *:* ]]; then
  echo "offline: use a POSIX TMPDIR without colons (for example /tmp)." >&2
  return 1
fi
for name in "${!GIT_@}"; do unset "$name"; done
unset GITHUB_TOKEN GH_ENTERPRISE_TOKEN GITHUB_ENTERPRISE_TOKEN GH_HOST BASH_ENV
export GH_CONFIG_DIR="$1/gh-config" GH_TOKEN=dummy GH_PROMPT_DISABLED=1
mkdir "$GH_CONFIG_DIR" || return 1
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL="$1/gitconfig"
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=credential.helper GIT_CONFIG_VALUE_0=
export GIT_TERMINAL_PROMPT=0 GIT_ASKPASS=false GIT_ALLOW_PROTOCOL=file

# Check in the directory and PATH used by the suite.
offline_tools() {
  local dir=$1 tool expected
  shift
  for tool; do
    expected="$dir/$tool"
    if [[ ! -f "$expected" || ! -s "$expected" || ! -x "$expected" || "$(command -v "$tool")" != "$expected" ]]; then
      echo "offline: expected $tool at $expected. Put the executable stub first on PATH." >&2
      return 1
    fi
  done
}
