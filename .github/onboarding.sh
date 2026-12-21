# Sourced by scripts/setup from the selected release.
protection_status() {
  local rules admin result
  if rules=$(effective_rules main) && has_protections "$rules"; then say existing; return; fi
  if ! result=$(gh api 'repos/{owner}/{repo}/rulesets' --silent 2>&1); then
    case "$result" in
      *"Upgrade to"*|*"make this repository public"*) say plan ;;
      *"HTTP 403"*) say permission ;;
      *) say unknown ;;
    esac
    return
  fi
  admin=$(settings_api 'repos/{owner}/{repo}' --jq .permissions.admin) || admin=unknown
  case "$admin" in true) say available ;; false) say permission ;; *) say unknown ;; esac
}

choose_project() {
  local visibility status code choices
  local args=()
  [ "$direct" != yes ] || args=(setup)
  repo=$(settings_api 'repos/{owner}/{repo}' --jq .full_name) &&
    [[ "$repo" =~ ^[A-Za-z0-9-]+/[A-Za-z0-9_.-]+$ ]] || die "Cannot identify the repository. Check origin and gh auth status."
  visibility=$(settings_api 'repos/{owner}/{repo}' --jq .visibility) || die "Cannot read repository visibility."
  status=$(protection_status)
  project_config=$(HARNESS_BRANCH="$branch" HARNESS_REPOSITORY="$repo" HARNESS_VISIBILITY="$visibility" HARNESS_PROTECTION="$status" \
    node "$template_dir/.github/harness.cjs" "${args[@]}") || {
    code=$?
    [ "$code" != 130 ] || exit 130
    die "Could not read the setup choices. Nothing was installed."
  }
  [ -n "$project_config" ] || exit 0
  choices=$(printf '%s' "$project_config" | node -e '
    const cfg=require(process.argv[1]).validate(JSON.parse(require("node:fs").readFileSync(0,"utf8")))
    console.log([cfg.commitHook,cfg.protectMain,cfg.dependabot].map(v=>v?"yes":"no").join(" "))
  ' "$template_dir/.github/harness-settings.cjs") || die "Invalid project settings."
  read -r pre_commit required_checks dependabot <<< "$choices"
  name=${repo##*/}
  description=""
  auto_merge=no one_way_doors=none language=other wizard=yes assume_yes=true
  initialize_main
}

scripted_project() {
  project_config=$(node -e '
    const {defaults,validate} = require(process.argv[1])
    const cfg = defaults()
    const [hook,protect,alerts,skills] = process.argv.slice(2)
    cfg.commitHook = hook === "yes"
    cfg.protectMain = protect === "yes"
    cfg.dependabot = alerts === "yes"
    cfg.autoMerge = false
    for (const skill of Object.keys(cfg.skills)) cfg.skills[skill] = skills.split(",").includes(skill)
    console.log(JSON.stringify(validate(cfg)))
  ' "$template_dir/.github/harness-settings.cjs" "$pre_commit" "$required_checks" "$dependabot" "$skills") ||
    die "Invalid project settings. Nothing was installed."
  initialize_main
}

initialize_main() {
  if [ "$branch" != main ]; then
    require_empty_clone
    git symbolic-ref HEAD refs/heads/main || die "Cannot initialize main in the empty clone."
    branch=main
  fi
}

# Work only in the private release copy. Include moved skills in the manifest.
prepare_project() {
  local index="$template_dir/.git/release-files"
  printf '%s\n' "$project_config" > .github/harness-config.json &&
    render_push > .githooks/pre-push &&
    node .github/distribution.cjs "$index" "$release" "$(cat .github/harness-version)" "$template_repo" || die "Cannot prepare the project package."
}

render_push() {
  cat <<'HOOK'
#!/usr/bin/env bash
while read -r local_ref local_sha remote_ref remote_sha; do
  if [ "$remote_ref" = refs/heads/main ]; then
    echo "Open a pull request from dev to main instead of pushing directly." >&2
    exit 1
  fi
done
HOOK
}

enable_protection() {
  case "$1" in
    main)
      [ "$(settings_api 'repos/{owner}/{repo}' --jq .default_branch)" = main ] || die "Confirm main is the GitHub default branch."
      required_checks=yes
      set_required_checks "${2:-}" ;;
    dependabot)
      dependabot=yes
      set_dependabot
      [ "$(dependabot_state)" = on ] || die "Cannot confirm Dependabot. Check GitHub settings." ;;
    *) die "Choose main or dependabot." ;;
  esac
}

start_dev() {
  local sha=$1 remote local_tip
  require_destination
  [ "$(git rev-parse HEAD)" = "$sha" ] && [ -z "$(git status --porcelain)" ] ||
    die "The checkout changed. Preserve your work and inspect dev before continuing."
  local_tip=$(git rev-parse -q --verify refs/heads/dev)
  [ -z "$local_tip" ] || [ "$local_tip" = "$sha" ] || die "Local dev has diverged. Resolve it without resetting existing work."
  remote=$(git ls-remote origin refs/heads/dev) || die "Cannot read origin/dev."
  if [ -z "$remote" ]; then
    git push -q --force-with-lease=refs/heads/dev: origin "$sha:refs/heads/dev" ||
      die "Cannot create dev. Check access or an existing dev branch."
  fi
  [ "$(git ls-remote origin refs/heads/dev)" = "$sha"$'\t'refs/heads/dev ] &&
    git fetch -q origin refs/heads/dev:refs/remotes/origin/dev &&
    [ "$(git rev-parse origin/dev)" = "$sha" ] || die "Remote dev differs. Inspect the branch before continuing."
  if [ -z "$local_tip" ]; then git branch dev "$sha" || die "Cannot create local dev."; fi
  git checkout -q dev && git branch --set-upstream-to=origin/dev dev >/dev/null &&
    [ "$(git rev-parse HEAD)" = "$sha" ] || die "Check out dev and set its upstream to origin/dev."
  say "Review the project hooks in /hooks before trusting a new agent."
  say "Ready to work on dev"
}

complete_project() {
  local sha=$1 refused=no
  recovery="After resolving the problem, run bash .harness/scripts/setup --resume."
  git config core.hooksPath .harness/hooks || die "Cannot enable project hooks."
  if [ "$(git config --local --get harness.checked)" != "$sha" ]; then
    first_check "$sha"
    git config --local harness.checked "$sha" || die "Cannot record first Check."
  fi
  if [ "$required_checks" = yes ]; then
    if [ "$wizard" = yes ]; then
      (enable_protection main) || say "Protection unverified. Inspect GitHub rules and run harness doctor."
    elif ! enable_protection main defer-refusal; then
      refused=yes
      git config --local harness.protectionPending yes || die "Cannot record pending branch protection."
    elif [ "$(git config --local --get harness.protectionPending)" = yes ]; then
      git config --local --unset harness.protectionPending || die "Cannot clear pending branch protection."
    fi
  else
    say "GitHub protection unchanged. Check the rules for main before accepting changes."
  fi
  verify
  start_dev "$sha"
  recovery=""
  [ "$refused" = no ] || die "Protection incomplete. Resolve the ruleset problem and run bash .harness/scripts/setup --resume before accepting changes."
}

installed_command() {
  local sha
  require_destination
  case "${1:-}" in
    --protection-status) protection_status ;;
    --enable-protection) enable_protection "${2:-}" ;;
    --verify|--resume)
      mode=verify
      project_config=$(cat .github/harness-config.json) || die "Restore the project settings."
      release=$(saved_choice release)
      [ "$(saved_choice source)" = "$template_repo" ] && [ -n "$release" ] || die "Check the recorded release."
      pre_commit=yes dependabot=no required_checks=no
      node -e 'require("./.harness/lib/harness-settings.cjs").load()' || die "Invalid settings."
      if [ "$1" = --verify ]; then verify; return; fi
      sha=$(git config --local --get harness.initial) || die "This clone has no setup to resume."
      [ "$(git rev-parse HEAD)" = "$sha" ] && [ "$(git ls-remote origin refs/heads/main)" = "$sha"$'\t'refs/heads/main ] &&
        [ "$(git remote get-url origin | git hash-object --stdin)" = "$(git config --local --get harness.destination)" ] &&
        [ -z "$(git status --porcelain)" ] || die "The project has changed since setup. Inspect main and dev before continuing."
      if [ "$branch" = dev ]; then
        if [ "$(git config --local --get harness.protectionPending)" = yes ]; then
          required_checks=yes
          labels="$labels one-way-door two-way-door"
          complete_project "$sha"
        else
          start_dev "$sha"
        fi
        return
      fi
      [ "$branch" = main ] || die "Return to main before resuming."
      git fetch -q origin main && git branch --set-upstream-to=origin/main main >/dev/null &&
        git remote set-head origin main || die "Cannot restore tracking for main."
      required_checks=$(node -p 'require("./.github/harness-config.json").protectMain?"yes":"no"')
      labels="$labels one-way-door two-way-door"
      complete_project "$sha" ;;
    "") node .github/harness.cjs ;;
  esac
}
