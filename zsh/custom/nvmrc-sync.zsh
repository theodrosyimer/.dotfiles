# Root folders nvmrc_sync searches for .nvmrc and package.json files, node_modules excluded.
nvmrc_sync_roots=($HOME/dev/projects/oss $HOME/dev/projects/personal)

# The .nvmrc files that follow `latest` rather than `lts`, one path per line. A file's own
# version cannot tell this once both share a major: 26 is both from its LTS promotion until
# 27 ships, and a file on 26 must then still move to 27.
nvmrc_sync_latest_list=$HOME/.local/state/nvmrc-sync/latest

## Point every .nvmrc under $nvmrc_sync_roots (or the folders given) at the current
## fnm versions: a file on the latest major, or listed in $nvmrc_sync_latest_list, gets
## `latest`, every other file gets `lts`. A file keeps its `v` prefix, or its lack of one.
## Then gives a project with a package.json and no .nvmrc one on `lts`.
## Prints one line per file it changes or creates, and nothing for files already current.
function nvmrc_sync() {
  local lts=$(node_lts_version) latest=$(node_latest_version)
  [[ -n "$lts" && -n "$latest" ]] || { _node_error "nvmrc_sync: could not read the Node versions from fnm"; return 1; }

  local lts_major=${${lts#v}%%.*} latest_major=${${latest#v}%%.*}
  local -a listed followers files
  [[ -r "$nvmrc_sync_latest_list" ]] && listed=("${(@f)$(<$nvmrc_sync_latest_list)}")
  local -a roots=("$@")
  (( $#roots )) || roots=($nvmrc_sync_roots)
  files=("${(@f)$(fd -H -t f -E node_modules -g .nvmrc $roots)}")

  # Keep the listed files outside the folders searched this time
  local entry
  for entry in ${listed:#}; do
    [[ -f "$entry" ]] && (( ! ${files[(Ie)$entry]} )) && followers+=("$entry")
  done

  local file current major target
  for file in ${files:#}; do
    # A read-only file is not a project of yours: the Go module cache (go/pkg/mod) keeps
    # third-party code read-only, .nvmrc files included.
    [[ -w "$file" ]] || continue
    current=${"$(<$file)"//[[:space:]]/}
    major=${${current#v}%%.*}
    target=$lts
    if (( ${listed[(Ie)$file]} )) || [[ "$major" == "$latest_major" && "$major" != "$lts_major" ]]; then
      target=$latest
      followers+=("$file")
    fi
    [[ "$current" == v* ]] || target=${target#v}

    [[ "$current" == "$target" ]] && continue
    print -r -- "$target" >"$file"
    printf '%s: %s -> %s\n' "$file" "${current:-(empty)}" "$target"
  done

  mkdir -p "${nvmrc_sync_latest_list:h}"
  print -rl -- $followers >"$nvmrc_sync_latest_list"

  _nvmrc_create_missing "$lts" $roots
}

## Give each project under the folders given an .nvmrc on `lts` (no `v`, as nodelts_to_nvmrc
## writes it) when it has a package.json and no .nvmrc in its folder or any folder above.
## Only the top-most package.json of a tree gets one: a monorepo's packages and a project's
## test fixtures share the root's .nvmrc, since fnm searches up the tree (node-shims/fnm-exec).
## fd skips gitignored folders, so a build output's package.json never counts, and a
## read-only folder is skipped too.
function _nvmrc_create_missing() {
  local lts=${1#v}
  shift
  local -a manifests=("${(@f)$(fd -H -t f -E node_modules -E .git -g package.json "$@")}")
  local -a dirs=(${${manifests:#}:h})

  local dir parent
  for dir in $dirs; do
    # Read-only folders are not projects of yours, as in nvmrc_sync
    [[ -w "$dir" ]] || continue
    parent=$dir
    while true; do
      [[ -f "$parent/.nvmrc" ]] && continue 2
      [[ "$parent" != "$dir" ]] && (( ${dirs[(Ie)$parent]} )) && continue 2
      [[ "$parent" == / ]] && break
      parent=${parent:h}
    done
    print -r -- "$lts" >"$dir/.nvmrc"
    printf '%s: (none) -> %s\n' "$dir/.nvmrc" "$lts"
  done
}
