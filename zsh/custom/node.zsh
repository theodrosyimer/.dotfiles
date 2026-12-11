alias nodevu="node_version_updater"
alias nodelts="node_lts_version"
alias nodelast="node_latest_version"
alias nvmrclts="nodelts_to_nvmrc"

# corepack, pnpm and npq are installed per Node version (fnm gives each version its own
# global dir), so this must run while the *target* version is the active one. Installing
# it against the old version and then uninstalling that version leaves you with no pnpm.
function _node_install_global_tooling() {
  command npm i -g corepack@latest || {
    printf "%b\n" "$RED""Failed to install corepack$RESET" >&2; return 1
  }
  corepack enable || {
    printf "%b\n" "$RED""Failed to enable corepack$RESET" >&2; return 1
  }
  corepack enable npm || {
    printf "%b\n" "$RED""Failed to enable the corepack npm shim$RESET" >&2; return 1
  }
  corepack install -g pnpm@latest || {
    printf "%b\n" "$RED""Failed to install pnpm$RESET" >&2; return 1
  }
  command npm i -g npq || {
    printf "%b\n" "$RED""Failed to install npq$RESET" >&2; return 1
  }
}

# `p`, `pi`, `pa`, ... all expand to `NPQ_PKG_MGR=pnpm npq-hero` (see aliases.zsh), and
# npq-hero spawns the package manager through /bin/sh - so both binaries must be on PATH
# for those aliases to work. Aliases are not expanded inside a function, so `command -v`
# checks the real binaries here.
function _node_verify_tooling() {
  # NOTE: do not name this `status` - that is a read-only special parameter in zsh.
  local exit_code=0

  if command -v pnpm >/dev/null 2>&1; then
    printf "%b\n" "$GREEN""pnpm $(command pnpm -v) ready on node $(command node -v)$RESET"
  else
    printf "%b\n" "$RED""pnpm is NOT on PATH for $(command node -v) - run: corepack install -g pnpm@latest$RESET" >&2
    exit_code=1
  fi

  if ! command -v npq-hero >/dev/null 2>&1; then
    printf "%b\n" "$RED""npq-hero is NOT on PATH - the p/pnpm/npm aliases will fail. Run: npm i -g npq$RESET" >&2
    exit_code=1
  fi

  return $exit_code
}

function _node_error() {
  printf "%b\n" "$RED$1$RESET" >&2
  return 1
}

# nodejs.org/dist/index.json lists prereleases (e.g. v27.0.0-alpha.0.1.0) and sorts them
# first, so `fnm ls-remote --latest` returns an alpha. LTS lines also carry a codename
# ("v26.13.1 (Lithium)"), so strip that before matching. Keeps plain vX.Y.Z only.
# `--sort` defaults to asc, so the caller takes the last line.
function _node_stable_remote_versions() {
  fnm ls-remote | sed -nE 's/^(v[0-9]+\.[0-9]+\.[0-9]+)( \(.+\))?$/\1/p'
}

# `fnm use` refuses to run without `fnm env`, and no shell runs it any more: the shims in
# ~/.local/bin (node-shims/fnm-exec) pick the version per command. So each update runs in a
# subshell with its own `fnm env`, which keeps the switch out of the calling shell, and the
# trap deletes the multishell link `fnm env` creates (see fnm-purge-multishells.zsh).
function _node_with_fnm_env() (
  eval "$(fnm env --shell zsh)" || { _node_error "fnm env failed"; return 1; }
  trap 'rm -f "$FNM_MULTISHELL_PATH"' EXIT
  "$@"
)

# Folders searched for the Node version files fnm reads (.nvmrc, .node-version), and the list
# of versions kept installed only because one of those files still names them.
node_version_files_roots=($HOME/dev)
node_kept_versions_list=$HOME/.local/state/node-version-updater/kept

## Whether a project under $node_version_files_roots names the version, whole (26.14.0) or by
## its major or major.minor (26, 26.14), which fnm resolves to an installed match.
function _node_version_in_use() {
  local version=${1#v} file value
  for file in ${(f)"$(fd -H -t f -E node_modules -E .git '^(\.nvmrc|\.node-version)$' $node_version_files_roots 2>/dev/null)"}; do
    value=${"$(<$file)"//[[:space:]]/}
    value=${value#v}
    [[ -n "$value" ]] || continue
    [[ "$version" == "$value" || "$version" == "$value".* ]] && return 0
  done
  return 1
}

## Uninstalls a version the updater replaced, unless a project still names it: fnm exec, through
## which node and pnpm run, installs nothing, and stops on a version it lacks. A kept version is
## listed in $node_kept_versions_list, and uninstalled by a later run once nothing names it.
function _node_uninstall_unless_used() {
  local version=$1
  if _node_version_in_use "$version"; then
    printf "%b\n" "$YELLOW""Keeping $version installed: a project's .nvmrc still names it$RESET"
    mkdir -p "${node_kept_versions_list:h}"
    { [[ -r "$node_kept_versions_list" ]] && cat "$node_kept_versions_list"; print -r -- "$version"; } | sort -u >"$node_kept_versions_list.new"
    mv "$node_kept_versions_list.new" "$node_kept_versions_list"
    return 0
  fi
  printf "%b\n" "$YELLOW""Uninstalling $RESET$version"
  fnm uninstall "$version" 2>/dev/null || true
}

## Uninstalls each kept version no project names any more, unless an alias (lts, latest,
## default) points at it.
function _node_uninstall_kept_unused() {
  [[ -r "$node_kept_versions_list" ]] || return 0
  local version aliased
  local -a still_kept
  aliased=$(fnm list)
  for version in ${(f)"$(<$node_kept_versions_list)"}; do
    [[ -n "$version" ]] || continue
    if _node_version_in_use "$version" || print -r -- "$aliased" | grep -qE "${version}[[:space:]].*(lts|latest|default)"; then
      still_kept+=("$version")
      continue
    fi
    printf "%b\n" "$YELLOW""No project names $version any more, uninstalling it$RESET"
    fnm uninstall "$version" 2>/dev/null || true
  done
  print -rl -- $still_kept >"$node_kept_versions_list"
}

function _node_update_lts() {
  printf "%b\n\n" "$BLUE""Processing LTS version update...$RESET"

  local versions=("${(f)$(fnm list-remote --lts)}")
  local latest_lts_version=${(s: :)versions[-1]% *}
  local previous_lts_version=$(fnm list | grep "lts" | awk '{print $2}')

  printf "%b\n" "$CYAN""Latest LTS version: $RESET$latest_lts_version"

  if [[ "$previous_lts_version" == "$latest_lts_version" ]]; then
    printf "%b\n" "$GREEN""Latest LTS version $latest_lts_version is already installed$RESET"
    return 0
  fi

  # Install LTS version if not already installed
  if ! fnm list | grep -q "$latest_lts_version"; then
    printf "%b\n" "$YELLOW""Installing LTS version: $RESET$latest_lts_version"
    fnm install "$latest_lts_version" || { _node_error "Failed to install LTS version $latest_lts_version"; return 1; }
  else
    printf "%b\n" "$GREEN""LTS version $latest_lts_version already installed$RESET"
  fi

  # Update LTS alias
  fnm alias "$latest_lts_version" "lts"
  printf "%b\n" "$GREEN""Aliased 'lts' to $RESET$latest_lts_version"

  # Switch before installing the tooling so it lands on the new version.
  fnm use "$latest_lts_version" || { _node_error "Failed to switch to LTS version $latest_lts_version"; return 1; }
  _node_install_global_tooling || { _node_error "Failed to install global tooling on $latest_lts_version"; return 1; }
  # Verify while the new version is the active one. A failure keeps the previous LTS.
  _node_verify_tooling || return 1

  # Uninstall previous aliased "lts" version - safe now that it is not the active one
  printf "\n%b\n" "$YELLOW""Previous LTS version: $RESET$previous_lts_version"
  if [[ -n "$previous_lts_version" ]]; then
    # `fnm uninstall` drops every alias pointing at the version, `default` included, and
    # the shims fall back to `default` - losing it leaves new shells with no node at all.
    # Unlike the latest path, this one never sets `default`, so re-point it first.
    local default_version=$(fnm default 2>/dev/null)
    if [[ "${default_version#v}" == "${previous_lts_version#v}" ]]; then
      printf "%b\n" "$YELLOW""'default' points at $previous_lts_version, re-pointing to $RESET$latest_lts_version"
      fnm default "$latest_lts_version" || { _node_error "Failed to re-point 'default' to $latest_lts_version"; return 1; }
    fi

    printf "%b\n" "$YELLOW""Previous LTS version: $RESET$previous_lts_version"
    _node_uninstall_unless_used "$previous_lts_version"
  fi
}

function _node_update_latest() {
  printf "%b\n\n" "$BLUE""Processing latest version update...$RESET"

  local previous_latest_version=$(fnm list | grep "latest" | awk '{print $2}')
  local node_latest_version=$(_node_stable_remote_versions | tail -1)
  [[ -n "$node_latest_version" ]] || { _node_error "Could not resolve a stable latest version"; return 1; }
  printf "%b\n" "$CYAN""Latest version: $RESET$node_latest_version"

  if [[ "$previous_latest_version" == "$node_latest_version" ]]; then
    printf "%b\n" "$GREEN""Latest version $node_latest_version is already installed$RESET"
    return 0
  fi

  # Install latest version if not already installed
  if ! fnm list | grep -q "$node_latest_version"; then
    printf "%b\n" "$YELLOW""Installing latest version: $RESET$node_latest_version"
    fnm install "$node_latest_version" || { _node_error "Failed to install latest version $node_latest_version"; return 1; }
  else
    printf "%b\n" "$GREEN""Latest version $node_latest_version already installed$RESET"
  fi

  # Update latest alias
  fnm alias "$node_latest_version" "latest"
  printf "%b\n" "$GREEN""Aliased 'latest' to $RESET$node_latest_version"

  # Switch before installing the tooling, so corepack/pnpm/npq land on the new version
  # instead of on the old one we are about to uninstall.
  fnm use "$node_latest_version" || { _node_error "Failed to switch to latest version $node_latest_version"; return 1; }
  fnm default "$node_latest_version"
  printf "%b\n" "$GREEN""Switched to latest version: $RESET$node_latest_version"

  _node_install_global_tooling || { _node_error "Failed to install global tooling on $node_latest_version"; return 1; }

  # Uninstall previous aliased "latest" version - safe now that it is not the active one
  if [[ -n "$previous_latest_version" ]]; then
    printf "%b\n" "$YELLOW""Previous latest version: $RESET$previous_latest_version"
    _node_uninstall_unless_used "$previous_latest_version"
  fi

  _node_verify_tooling || return 1
}

function node_version_updater() {
  local flag_help flag_lts flag_latest
  local usage=(
    "node_version_updater [-h|--help] [--lts] [--latest]"
    "  -h, --help     Show this help message"
    "     --lts       Update to latest LTS version (default)"
    "     --latest    Update to latest version"
  )

  zmodload zsh/zutil
  zparseopts -D -F -K -E -- \
    {h,-help}=flag_help \
    -lts=flag_lts \
    -latest=flag_latest || return 1

  [[ -n "$flag_help" ]] && { print -l $usage; return 0; }

  # If no flags specified, default to LTS
  if [[ -z "$flag_lts" && -z "$flag_latest" ]]; then
    flag_lts=true
  fi

  # Each update is its own function, so an up-to-date LTS returns from its own update
  # only and `--lts --latest` still reaches the latest one.
  if [[ -n "$flag_lts" ]]; then
    _node_with_fnm_env _node_update_lts || return 1
  fi

  if [[ -n "$flag_latest" ]]; then
    _node_with_fnm_env _node_update_latest || return 1
  fi

  # A version kept for a project that has since moved on goes now
  _node_uninstall_kept_unused
}

function node_latest_version() {
  local node_latest_version=$(_node_stable_remote_versions | tail -1)
  printf '%s' ${node_latest_version}
}

function node_lts_version() {
  local versions=("${(f)$(fnm list-remote --lts)}")
  local latest_lts_version=${(s: :)versions[-1]% *}
  printf '%s' ${latest_lts_version}
}

function fnm_remove() {
  if [[ $#@ -eq 0 ]]; then
    printf '%s\n' 'You need to enter one or more node versions'
    return 1
  fi

	for file in "$@[@]"; do
    fnm uninstall $file
  done
}

function nodelts_to_nvmrc() {
  local node_lts_version=$(node_lts_version)
  local node_lts_version_without_v=$(echo ${node_lts_version:1})
  echo $node_lts_version_without_v > "${1:-$PWD}/.nvmrc"
}

function nclean() {
  rm -rf node_modules
  npm cache clean --force
  npm ci
}

function pclean() {
  rm -rf node_modules
  npm cache clean --force
  pnpm install --frozen-lockfile
}
