#!/usr/bin/env zsh
set -euo pipefail

source "${0:h}/workon.zsh"

[[ -z "${WORKON_HOOKS_INSTALLED:-}" ]] || {
  echo "expected sourcing workon outside a cockpit not to install visual hooks" >&2
  exit 1
}

hook_check="$(
  WORKON_ROOT=/tmp/root zsh -f -c '
    source "$1"
    print -r -- "${WORKON_HOOKS_INSTALLED:-missing}"
    print -r -- "${chpwd_functions[(r)workon_refresh_visuals]:-missing}"
    print -r -- "${precmd_functions[(r)workon_refresh_visuals]:-missing}"
  ' zsh "${0:h}/workon.zsh"
)"
expected_hook_check=$'1\nworkon_refresh_visuals\nworkon_refresh_visuals'
[[ "$hook_check" == "$expected_hook_check" ]] || {
  echo "expected sourcing workon inside a cockpit to install visual hooks" >&2
  exit 1
}

tmpdir="$(mktemp -d /private/tmp/workon-test.XXXXXX)"
cd "$tmpdir"
git init --quiet
git config user.email test@example.com
git config user.name Test
git config commit.gpgsign false
printf initial > file.txt
git add file.txt
git commit --quiet -m initial
git branch feature-one
git branch feature/path
git remote add origin git@github.com:ValenceSecurity/platform-monorepo.git

repo_name="$(workon__repo_name "$tmpdir")"
[[ "$repo_name" == "platform-monorepo" ]] || {
  echo "expected GitHub platform remote to resolve as platform-monorepo, got $repo_name" >&2
  exit 1
}

(
  mkdir -p scripts
  cat > scripts/sync-worktree-env.sh <<'SH'
#!/bin/sh
echo "setting up"
pwd >> setup-runs
SH
  chmod +x scripts/sync-worktree-env.sh
  workon__sync_iterm_profiles() { :; }
  workon__open_iterm() { print -r -- "$1"; }
  for repo in platform platform-monorepo unrelated; do
    git remote set-url origin "$tmpdir/$repo.git"
    git branch "setup-$repo"
    opened="$(workon "setup-$repo")"
    [[ "$opened" == "$tmpdir/.worktrees/setup-$repo" ]]
    [[ "$(workon "setup-$repo")" == "$opened" ]]
    if [[ "$repo" == unrelated ]]; then
      [[ ! -e "$opened/setup-runs" ]]
    else
      [[ "$(cat "$opened/setup-runs")" == "$opened" ]]
    fi
  done
  git remote set-url origin git@github.com:ValenceSecurity/platform-monorepo.git
  rm scripts/sync-worktree-env.sh
)

expected="$tmpdir/.worktrees/feature-one"
planned="$(workon__resolve_worktree feature-one)"
[[ "$planned" == "$expected" ]] || {
  echo "expected planned worktree $expected, got $planned" >&2
  exit 1
}

created="$(workon__ensure_worktree feature-one)"
[[ "$created" == "$expected" ]] || {
  echo "expected created worktree $expected, got $created" >&2
  exit 1
}

[[ -d "$expected" ]] || {
  echo "expected worktree directory to exist" >&2
  exit 1
}

grep -qxF ".worktrees/" "$(git rev-parse --git-path info/exclude)" || {
  echo "expected .worktrees/ to be added to git exclude" >&2
  exit 1
}

discovered="$(workon__worktree_for_branch feature-one)"
[[ "$discovered" == "$expected" ]] || {
  echo "expected discovered worktree $expected, got $discovered" >&2
  exit 1
}

git init --bare --quiet "$tmpdir/published.git"
git remote set-url origin "$tmpdir/published.git"
git --git-dir="$tmpdir/published.git" fetch --quiet "$tmpdir" HEAD:refs/heads/team/review
(
  workon__sync_iterm_profiles() { :; }
  workon__open_iterm() { print -r -- "$1"; }
  workon --dry-run team/review >/dev/null
  ! git show-ref --verify --quiet refs/heads/team/review || exit 1
  [[ ! -e "$tmpdir/.worktrees/team-review" ]]
  if workon unpublished >/dev/null 2>&1; then
    echo "unexpectedly opened an unpublished branch" >&2
    exit 1
  fi
  [[ ! -e "$tmpdir/.worktrees/unpublished" ]]
  opened="$(workon team/review)"
  [[ "$(git -C "$opened" symbolic-ref --short HEAD)" == team/review ]]
  [[ "$(git -C "$opened" rev-parse --abbrev-ref '@{u}')" == origin/team/review ]]
  git remote set-url origin "$tmpdir/offline"
  [[ "$(workon team/review)" == "$opened" ]]
)
git remote set-url origin "$tmpdir/published.git"
if workon__resolve_worktree missing 2>/dev/null; then
  echo "missing branch unexpectedly resolved" >&2
  exit 1
fi

path_expected="$tmpdir/.worktrees/feature-path"
path_created="$(workon__ensure_worktree feature/path)"
[[ "$path_created" == "$path_expected" ]] || {
  echo "expected slash branch worktree $path_expected, got $path_created" >&2
  exit 1
}

WORKON_ITERM_DYNAMIC_PROFILE_PATH="$tmpdir/workon-generated.json"
WORKON_ITERM_PROFILE_REGISTRY="$tmpdir/workon-registry.tsv"
workon__sync_iterm_profiles "$tmpdir" "repo"
plutil -p "$WORKON_ITERM_DYNAMIC_PROFILE_PATH" >/dev/null
grep -q "\"Name\": \"workon: repo | feature-one\"" "$WORKON_ITERM_DYNAMIC_PROFILE_PATH" || {
  echo "expected generated iTerm profiles to include feature-one" >&2
  exit 1
}
grep -q "\"Name\": \"workon: repo | feature/path\"" "$WORKON_ITERM_DYNAMIC_PROFILE_PATH" || {
  echo "expected generated iTerm profiles to include feature/path" >&2
  exit 1
}
grep -q "\"$path_expected\"" "$WORKON_ITERM_DYNAMIC_PROFILE_PATH" || {
  echo "expected generated iTerm profiles to bind the exact worktree path" >&2
  exit 1
}
grep -q "\"$path_expected/\\*\"" "$WORKON_ITERM_DYNAMIC_PROFILE_PATH" || {
  echo "expected generated iTerm profiles to bind worktree subdirectories" >&2
  exit 1
}
if grep -q '"/\\*/.worktrees/\\*"' "$WORKON_ITERM_DYNAMIC_PROFILE_PATH"; then
  echo "expected generated iTerm profiles not to use broad worktree globs" >&2
  exit 1
fi

watched_profile_dir="$tmpdir/DynamicProfiles"
mkdir -p "$watched_profile_dir"
WORKON_ITERM_DYNAMIC_PROFILE_PATH="$watched_profile_dir/workon-worktree.json"
WORKON_ITERM_PROFILE_REGISTRY="$tmpdir/cache/iterm-worktrees.tsv"
TMPDIR="$tmpdir/tmp"
mkdir -p "$TMPDIR"
workon__sync_iterm_profiles "$tmpdir" "repo"
invalid_watched_files="$(find "$watched_profile_dir" -type f ! -name '*.json' -print)"
[[ -z "$invalid_watched_files" ]] || {
  echo "expected only JSON files in iTerm DynamicProfiles directory, got $invalid_watched_files" >&2
  exit 1
}
watched_tmp_files="$(find "$watched_profile_dir" -type f -name 'workon-profiles.*' -print)"
[[ -z "$watched_tmp_files" ]] || {
  echo "expected temporary profile files not to be created in DynamicProfiles, got $watched_tmp_files" >&2
  exit 1
}
[[ -f "$tmpdir/cache/iterm-worktrees.tsv" ]] || {
  echo "expected profile registry to live outside DynamicProfiles" >&2
  exit 1
}

cd "$tmpdir"
co feature/path >/tmp/workon-co-output.txt
[[ "$PWD" == "$path_expected" ]] || {
  echo "expected co to cd to existing worktree, got $PWD" >&2
  exit 1
}
grep -q "skipped git checkout" /tmp/workon-co-output.txt || {
  echo "expected co to say it skipped checkout" >&2
  exit 1
}

cd "$tmpdir"
git branch plain
co plain >/tmp/workon-co-checkout-output.txt
[[ "$(git symbolic-ref --quiet --short HEAD)" == "plain" ]] || {
  echo "expected co to checkout local branch when no other worktree exists" >&2
  exit 1
}

layout="$(workon__layout_rows personal-agent-work | wc -l | tr -d ' ')"
[[ "$layout" == "5" ]] || {
  echo "expected personal-agent-work layout to have 5 panes, got $layout" >&2
  exit 1
}

platform_layout="$(workon__layout_rows platform)"
echo "$platform_layout" | grep -qxF "dev server|." || {
  echo "expected platform dev server to start at repo root" >&2
  exit 1
}
echo "$platform_layout" | grep -qxF "ui scratch|packages/ui" || {
  echo "expected platform ui scratch to start in packages/ui" >&2
  exit 1
}
platform_monorepo_layout="$(workon__layout_rows platform-monorepo)"
echo "$platform_monorepo_layout" | grep -qxF "dev server|." || {
  echo "expected platform-monorepo dev server to start at repo root" >&2
  exit 1
}
echo "$platform_monorepo_layout" | grep -qxF "ui scratch|packages/ui" || {
  echo "expected platform-monorepo ui scratch to start in packages/ui" >&2
  exit 1
}

rm -f /tmp/workon-injection-marker
mkdir -p "/tmp/some path"
activation_dir="$(mktemp -d /private/tmp/workon-activate-test.XXXXXX)"
script="$(workon__write_pane_script "$activation_dir" 1 "/tmp/some path" "repo" "feature/quote;touch /tmp/workon-injection-marker" "git" "/tmp/root")"
sed '$d' "$script" > /tmp/workon-pane-no-exec.zsh
WORKON_HOME="${0:h}" TERM_PROGRAM= zsh -f /tmp/workon-pane-no-exec.zsh
[[ ! -e /tmp/workon-injection-marker ]] || {
  echo "expected shell command quoting to prevent command injection" >&2
  exit 1
}
command="$(workon__shell_command "$script")"
[[ "$command" == zsh\ -lc\ *source*"$script"* ]] || {
  echo "expected iTerm startup command to source the pane bootstrap script" >&2
  exit 1
}
probe_script="$activation_dir/probe with space.zsh"
print -r -- 'print -r -- workon-ready' > "$probe_script"
probe_command="$(workon__shell_command "$probe_script")"
[[ "$(eval "$probe_command")" == "workon-ready" ]] || {
  echo "expected the startup command to source paths with spaces" >&2
  exit 1
}

mise() {
  if [[ "$*" == "trust --show -C /trusted source" ]]; then
    print "/trusted source: trusted"
    return 0
  fi
  print "$4: untrusted"
}
trusted_paths="$(workon__mise_trusted_config_paths "/trusted source" "/trusted worktree")"
[[ "$trusted_paths" == "/trusted source:/trusted worktree" ]] || {
  echo "expected trusted source repo to produce scoped trusted config paths, got $trusted_paths" >&2
  exit 1
}
untrusted_paths="$(workon__mise_trusted_config_paths "/untrusted source" "/untrusted worktree")"
[[ -z "$untrusted_paths" ]] || {
  echo "expected untrusted source repo not to produce scoped trusted config paths" >&2
  exit 1
}
trusted_script="$(workon__write_pane_script "$activation_dir" 2 "/tmp/some path" "repo" "branch" "git" "/tmp/root" "$trusted_paths")"
grep -q "export MISE_TRUSTED_CONFIG_PATHS=" "$trusted_script" || {
  echo "expected pane script to export scoped mise trusted paths when provided" >&2
  exit 1
}
trusted_line="$(grep -n "export MISE_TRUSTED_CONFIG_PATHS=" "$trusted_script" | cut -d: -f1)"
cd_line="$(grep -n "^cd " "$trusted_script" | cut -d: -f1)"
(( trusted_line < cd_line )) || {
  echo "expected pane script to export mise trust before cd triggers mise hooks" >&2
  exit 1
}
grep -q "unset WORKON_HOOKS_INSTALLED" "$trusted_script" || {
  echo "expected pane script to let the final login shell reinstall visual hooks" >&2
  exit 1
}
if grep -q "workon_refresh_visuals\\|workon__schedule_visual_refresh\\|source .*workon.zsh" "$trusted_script"; then
  echo "expected pane script to leave visual refresh to the final login shell" >&2
  exit 1
fi
unfunction mise

osascript() { cat > /tmp/workon-generated.applescript }
workon__open_iterm "$tmpdir" "feature/path" "personal-agent-work"
grep -q "«event Itrmnwwn»" /tmp/workon-generated.applescript || {
  echo "expected generated AppleScript to use raw iTerm create-window event" >&2
  exit 1
}
grep -q "set newWindow to «property Crwn»" /tmp/workon-generated.applescript || {
  echo "expected generated AppleScript to use current-window fallback after creation" >&2
  exit 1
}
grep -q "«event Itrmsvdp»" /tmp/workon-generated.applescript || {
  echo "expected generated AppleScript to use raw iTerm vertical split event" >&2
  exit 1
}
grep -q "«event Itrmshdp»" /tmp/workon-generated.applescript || {
  echo "expected generated AppleScript to use raw iTerm horizontal split event" >&2
  exit 1
}
if grep -q "«event Itrmsntx»" /tmp/workon-generated.applescript; then
  echo "expected pane setup to run as a startup command, not as early terminal input" >&2
  exit 1
fi
if grep -q $'\033' /tmp/workon-generated.applescript || grep -q $'\007' /tmp/workon-generated.applescript; then
  echo "expected generated AppleScript not to contain raw terminal control bytes" >&2
  exit 1
fi
if grep -q "WORKON_ROOT\\|printf '\\\\\\\\033" /tmp/workon-generated.applescript; then
  echo "expected generated AppleScript to source short pane scripts instead of embedding setup commands" >&2
  exit 1
fi
grep -q "source .*pane-1.zsh" /tmp/workon-generated.applescript || {
  echo "expected generated AppleScript to source a pane bootstrap script" >&2
  exit 1
}
grep -q "set bottomLeftSession to «event Itrmsvdp» baseSession" /tmp/workon-generated.applescript || {
  echo "expected five-pane layout to create a bottom row from the base session" >&2
  exit 1
}
grep -q "set topRightSession to «event Itrmshdp» baseSession" /tmp/workon-generated.applescript || {
  echo "expected five-pane layout to split the top row into two panes" >&2
  exit 1
}
grep -q "set bottomMiddleSession to «event Itrmshdp» bottomLeftSession" /tmp/workon-generated.applescript || {
  echo "expected five-pane layout to split the bottom row into three panes" >&2
  exit 1
}
grep -q 'set name of topRightSession to "premise scratch"' /tmp/workon-generated.applescript || {
  echo "expected Personal Workbench top-right pane to be a scratch pane" >&2
  exit 1
}
grep -q 'set name of bottomLeftSession to "premise dev"' /tmp/workon-generated.applescript || {
  echo "expected Personal Workbench bottom-left pane to be a dev pane" >&2
  exit 1
}
grep -q 'set name of bottomMiddleSession to "presence coach dev"' /tmp/workon-generated.applescript || {
  echo "expected Personal Workbench bottom-middle pane to be the other dev pane" >&2
  exit 1
}
workon__open_iterm "$tmpdir" "feature/path" "platform"
grep -q 'set name of topRightSession to "ui scratch"' /tmp/workon-generated.applescript || {
  echo "expected platform top-right pane to be UI scratch" >&2
  exit 1
}
grep -q 'set name of bottomLeftSession to "dev server"' /tmp/workon-generated.applescript || {
  echo "expected platform bottom-left pane to be dev server" >&2
  exit 1
}
grep -q 'set name of bottomMiddleSession to "storybook"' /tmp/workon-generated.applescript || {
  echo "expected platform bottom-middle pane to be Storybook" >&2
  exit 1
}
grep -q 'set name of bottomRightSession to "tsapi scratch"' /tmp/workon-generated.applescript || {
  echo "expected platform bottom-right pane to be TS API scratch" >&2
  exit 1
}
startup_command_count="$(grep -c "«class Nwcm»" /tmp/workon-generated.applescript)"
[[ "$startup_command_count" == "5" ]] || {
  echo "expected each iTerm pane to receive its setup command at session creation" >&2
  exit 1
}
osacompile -o /tmp/workon-generated.scpt /tmp/workon-generated.applescript

workon__open_iterm "$tmpdir" "feature/path" "other-repo"
startup_command_count="$(grep -c "«class Nwcm»" /tmp/workon-generated.applescript)"
[[ "$startup_command_count" == "2" ]] || {
  echo "expected both generic-layout panes to receive startup commands" >&2
  exit 1
}
if grep -q "«event Itrmsntx»" /tmp/workon-generated.applescript; then
  echo "expected generic-layout pane setup not to send early terminal input" >&2
  exit 1
fi
osacompile -o /tmp/workon-generated.scpt /tmp/workon-generated.applescript

# git-branch-tree derives the branch tree from history, so a stack nests even when other
# branches were committed to in between.
tree_dir="$(mktemp -d /private/tmp/branch-tree-test.XXXXXX)"
cd "$tree_dir"
git init --quiet --initial-branch=master
git config user.email test@example.com
git config user.name Test
git config commit.gpgsign false
git commit --quiet --allow-empty -m trunk

git checkout --quiet -b lower
git commit --quiet --allow-empty -m lower

git checkout --quiet -b upper
git commit --quiet --allow-empty -m upper

git checkout --quiet master
git checkout --quiet -b unrelated
git commit --quiet --allow-empty -m unrelated

current_marker="$("${0:h}/../yadm/bin/git-branch-tree" | grep -E "\sunrelated$" | cut -f2)"
[[ "$current_marker" == "*   unrelated" ]] || {
  echo "expected the checked out branch to be marked with '*', got '$current_marker'" >&2
  exit 1
}

git checkout --quiet master

tree_output="$("${0:h}/../yadm/bin/git-branch-tree" | cut -f1 | tr '\n' ' ')"
[[ "$tree_output" == "master lower upper unrelated " ]] || {
  echo "expected branch tree order 'master lower upper unrelated', got '$tree_output'" >&2
  exit 1
}

upper_label="$("${0:h}/../yadm/bin/git-branch-tree" | grep -E "\supper$" | cut -f2)"
[[ "$upper_label" == "      upper" ]] || {
  echo "expected 'upper' nested two levels under master, got '$upper_label'" >&2
  exit 1
}

unrelated_label="$("${0:h}/../yadm/bin/git-branch-tree" | grep -E "\sunrelated$" | cut -f2)"
[[ "$unrelated_label" == "    unrelated" ]] || {
  echo "expected 'unrelated' directly under master, got '$unrelated_label'" >&2
  exit 1
}

cd /
rm -rf "$tree_dir"

print "workon tests passed"
