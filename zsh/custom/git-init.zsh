alias ginit='git_init'
# git-init.zsh — Repository initialization with GitHub remote creation
#
# Creates a local git repo + GitHub remote (personal or org) in one command.
# Detects existing repos, handles rollback on abort, supports dry-run.
#
# Flow:
#   1. Snapshot state (.git, README.md, .gitignore) for rollback
#   2. git init (if needed)
#   3. Create README.md (if needed)
#   4. Create .gitignore from GitHub's Node template (if needed, and only beside a package.json)
#   5. If --local: commit and stop
#   6. Check if GitHub repo exists
#      - Exists, empty and of the visibility asked for: used as origin, no prompt
#      - Exists otherwise: prompt to reuse as origin
#      - New: gh repo create (personal or org)
#      An origin that is a file on this Mac (a folder, a bundle) is replaced, no prompt;
#      one on a host that is not this repository is replaced only after a prompt
#   7. Commit + push
#
# Dependencies: git, gh (GitHub CLI, authenticated)
# Provided by oh-my-zsh auto-sourcing $ZSH_CUSTOM/*.zsh
# Uses: git_add_all_commit, git_get_current_branch_name,
#       git_get_remote_url_from_cwd_as_https (from git.zsh), is_installed (from is-installed.zsh)
# Uses: $GREEN, $YELLOW, $RED, $RESET (from colorize.zsh)

# GitHub's Node.gitignore, kept byte for byte in this repository: github/gitignore's Node.gitignore
# at commit 8c427eb2060f0249cd285c8c357bfecd8d10ff56 (2026-11-07), blob 9ff2f29468b104cb0f4c8b00380413f4c7d71ea3.
# Refresh it by hand (mkignore fetches the current one), then compare `git hash-object` with the blob.
typeset -g _GIT_INIT_NODE_GITIGNORE="${${(%):-%x}:A:h:h:h}/git/templates/Node.gitignore"

# A Node project's .gitignore, written before the first commit so node_modules/ and dist/ never
# reach it: CI has none of the owner's global git excludes. A folder with no package.json gets none.
function git_create_gitignore_if_not_exists() {
  if [[ -f ".gitignore" ]]; then
    printf "\n%b\n" "$YELLOW"".gitignore already exists, skipping creation$RESET"
    return 0
  fi

  if [[ ! -f "package.json" ]]; then
    printf "\n%b\n" "$YELLOW""No package.json: no Node .gitignore written$RESET"
    return 0
  fi

  command cp "$_GIT_INIT_NODE_GITIGNORE" .gitignore || {
    printf "\n%b\n" "$RED""Failed to copy $_GIT_INIT_NODE_GITIGNORE$RESET"
    return 1
  }

  printf "%b\n" "$GREEN""Created .gitignore from GitHub's Node template$RESET"
  return 0
}

function git_create_readme_if_not_exists() {
  if [[ -f "README.md" || -f "readme.md" ]]; then
    printf "\n%b\n" "$YELLOW""README.md already exists, skipping creation$RESET"
    return 0
  fi

  local repo_name="${${PWD:t}%%.*}"

  local title="${(C)${repo_name}}"

  title="${title//-/ }"
  title="${title//_/ }"

  printf "# %s\n" "$title" > README.md

  printf "%b\n" "$GREEN""Created README.md with title: $title$RESET"
  return 0
}

function git_init() {
  local flag_help flag_local flag_desc flag_public flag_private flag_org flag_dry_run
  local usage=(
    "git_init [-h|--help] [-l|--local] [-d|--desc <description>] [--public|--private] [-o|--org <org>] [--dry-run]"
    ""
    "  -h, --help                 Show this help message"
    "  -l, --local               Initialize local repository only"
    "  -d, --desc                Repository description"
    "     --public               Create public repository"
    "     --private              Create private repository (default)"
    "  -o, --org                 GitHub organization (creates repo under org instead of personal)"
    "     --dry-run              Show what would be done without making any changes"
    ""
    "Examples:"
    "  ginit                              # private, personal"
    "  ginit --public                     # public, personal"
    "  ginit -o my-org                    # private, org"
    "  ginit --public -o my-org           # public, org"
    "  ginit -o my-org -d \"Cool project\"  # private, org, with description"
    "  ginit -l                           # local only, no remote"
    "  ginit --dry-run -o my-org          # preview what would happen"
  )

  zmodload zsh/zutil
  zparseopts -D -F -K -E -- \
    {h,-help}=flag_help \
    {l,-local}=flag_local \
    {d,-desc}:=flag_desc \
    {o,-org}:=flag_org \
    -public=flag_public \
    -private=flag_private \
    -dry-run=flag_dry_run || return 1

  [[ -n "$flag_help" ]] && { print -l $usage; return 0; }

  if [[ -n "$flag_public" && -n "$flag_private" ]]; then
    printf "\n%b\n" "$RED""Cannot use both --public and --private$RESET"
    return 1
  fi

  local dry_run=false
  [[ -n "$flag_dry_run" ]] && dry_run=true

  local repo_visibility="private"
  [[ -n "$flag_public" ]] && repo_visibility="public"

  local repo_description="${flag_desc[-1]:-}"
  local org_name="${flag_org[-1]:-}"
  local commit_message="chore: project initialization"

  # $'…' makes real newlines: in "…" a \n stays two characters, and git took the whole line as the
  # subject ("chore: initial commit\n\n<description>").
  [[ -n "$repo_description" ]] && commit_message=$'chore: initial commit\n\n'"$repo_description"

  if [[ "$dry_run" == true ]]; then
    printf "\n%b\n" "$YELLOW""=== DRY RUN — no changes will be made ===$RESET"
  fi

  # --- Snapshot pre-existing state for rollback ---
  local had_git=false
  local had_readme=false
  local had_gitignore=false

  [[ -d ".git" ]] && had_git=true
  [[ -f "README.md" || -f "readme.md" ]] && had_readme=true
  [[ -f ".gitignore" ]] && had_gitignore=true

  # --- Local init ---
  if git rev-parse --git-dir > /dev/null 2>&1; then
    printf "\n%b\n" "$GREEN""Repository already initialized!$RESET"
  else
    _git_init_run "$dry_run" "Would run: git init" \
      git init || { printf "\n%b\n" "$RED""Failed to initialize git repository$RESET"; return 1; }
  fi

  if [[ "$had_readme" == false ]]; then
    _git_init_run "$dry_run" "Would create: README.md" \
      git_create_readme_if_not_exists
  else
    printf "\n%b\n" "$GREEN""README.md already exists$RESET"
  fi

  if [[ "$had_gitignore" == false ]]; then
    _git_init_run "$dry_run" "Would create: .gitignore (GitHub's Node template, beside a package.json)" \
      git_create_gitignore_if_not_exists || { _git_init_rollback "$had_git" "$had_readme" "$had_gitignore"; return 1; }
  fi

  # --- Local-only mode ---
  if [[ -n "$flag_local" ]]; then
    # `command`: an interactive shell aliases ls to eza, whose -A prints nothing here.
    if [[ -n "$(command ls -A | command grep -v '^.git$')" || "$had_readme" == false ]]; then
      _git_init_run "$dry_run" "Would commit: \"$commit_message\"" \
        git_add_all_commit "$commit_message"
    fi
    if [[ "$dry_run" == true ]]; then
      printf "\n%b\n" "$YELLOW""=== DRY RUN complete ===$RESET"
    else
      printf "\n%b\n" "$GREEN""Local repository initialized successfully!$RESET"
    fi
    return 0
  fi

  # --- Remote creation ---
  is_installed gh "GitHub CLI (gh) is required for remote repository creation" || return 1

  local repo_name="${PWD:t}"
  local repo_owner

  if [[ -n "$org_name" ]]; then
    repo_owner="$org_name"
  else
    repo_owner="$(gh api user --jq '.login' 2>/dev/null)"
    if [[ -z "$repo_owner" ]]; then
      printf "\n%b\n" "$RED""Failed to get GitHub username. Are you authenticated with gh?$RESET"
      [[ "$dry_run" == false ]] && _git_init_rollback "$had_git" "$had_readme" "$had_gitignore"
      return 1
    fi
  fi

  local full_repo="$repo_owner/$repo_name"
  local repo_exists=false
  local repo_facts

  # "<is empty> <visibility>", such as "true PRIVATE"
  if repo_facts="$(gh repo view "$full_repo" --json isEmpty,visibility --jq '"\(.isEmpty) \(.visibility)"' 2>/dev/null)"; then
    repo_exists=true
  fi

  # An empty repository holds nothing to mix with; one of another visibility is asked about, so a
  # private project never lands in a public repository
  local is_reused=false
  [[ "$repo_facts" == "true ${(U)repo_visibility}" ]] && is_reused=true

  local file_origin="$(git remote get-url origin 2>/dev/null)"
  _git_init_is_file_remote "$file_origin" || file_origin=""

  # --- Existing repo: prompt to reuse or abort ---
  if [[ "$repo_exists" == true ]]; then
    printf "\n%b\n" "$YELLOW""Repository '$full_repo' already exists on GitHub.$RESET"

    local remote_url="git@github.com:$full_repo.git"

    if [[ "$dry_run" == true ]]; then
      if git remote get-url origin >/dev/null 2>&1; then
        local existing_origin="$(git remote get-url origin)"
        if [[ "$existing_origin" == "$remote_url" || "$existing_origin" == "https://github.com/$full_repo.git" || "$existing_origin" == "https://github.com/$full_repo" ]]; then
          printf "\n%b\n" "$YELLOW""[dry-run] Remote origin already points to '$full_repo' — no change needed$RESET"
        elif [[ -n "$file_origin" ]]; then
          printf "\n%b\n" "$YELLOW""[dry-run] Would replace origin '$file_origin', a file, by '$remote_url'$RESET"
        else
          printf "\n%b\n" "$YELLOW""[dry-run] Would prompt to overwrite origin '$existing_origin' → '$remote_url'$RESET"
        fi
      else
        [[ "$is_reused" == false ]] && printf "\n%b\n" "$YELLOW""[dry-run] Would prompt to use existing repo$RESET"
        printf "\n%b\n" "$YELLOW""[dry-run] Would add remote origin: $remote_url$RESET"
      fi
    else
      if [[ "$is_reused" == true ]]; then
        printf "%b\n" "$GREEN""It is empty: using it as remote origin$RESET"
      else
        printf "%b" "$YELLOW""Use it as remote origin? [y/N] $RESET"
        read -q && is_reused=true
        printf "\n"
      fi

      if [[ "$is_reused" == true ]]; then

        # Handle origin: already correct / conflicts / missing
        if git remote get-url origin >/dev/null 2>&1; then
          local existing_origin="$(git remote get-url origin)"
          if [[ "$existing_origin" == "$remote_url" || "$existing_origin" == "https://github.com/$full_repo.git" || "$existing_origin" == "https://github.com/$full_repo" ]]; then
            printf "\n%b\n" "$GREEN""Remote origin already points to '$full_repo'$RESET"
          elif [[ -n "$file_origin" ]]; then
            git remote set-url origin "$remote_url"
            printf "\n%b\n" "$GREEN""Replaced remote origin '$file_origin', a file, by '$remote_url'$RESET"
          else
            printf "\n%b\n" "$YELLOW""Remote origin exists but points to '$existing_origin'$RESET"
            printf "%b" "$YELLOW""Overwrite with '$remote_url'? [y/N] $RESET"

            if read -q; then
              printf "\n"
              git remote set-url origin "$remote_url"
              printf "\n%b\n" "$GREEN""Updated remote origin to '$remote_url'$RESET"
            else
              printf "\n"
              printf "\n%b\n" "$RED""Aborted.$RESET"
              _git_init_rollback "$had_git" "$had_readme" "$had_gitignore"
              return 1
            fi
          fi
        else
          git remote add origin "$remote_url"
          printf "\n%b\n" "$GREEN""Added remote origin '$remote_url'$RESET"
        fi
      else
        printf "\n%b\n" "$RED""Aborted.$RESET"
        _git_init_rollback "$had_git" "$had_readme" "$had_gitignore"
        return 1
      fi
    fi

  # --- New repo: create on GitHub ---
  else
    local gh_args=(--source=. --"$repo_visibility" --remote=origin)
    [[ -n "$repo_description" ]] && gh_args+=(--description="$repo_description")
    [[ -n "$org_name" ]] && gh_args+=(--push "$full_repo")

    if [[ "$dry_run" == true ]]; then
      printf "\n%b\n" "$YELLOW""[dry-run] Would create GitHub repository: $full_repo ($repo_visibility)$RESET"
      [[ -n "$repo_description" ]] && printf "%b\n" "$YELLOW""[dry-run]   description: $repo_description$RESET"
      [[ -n "$file_origin" ]] && printf "%b\n" "$YELLOW""[dry-run]   in place of origin '$file_origin', a file$RESET"
    else
      printf "\n%b\n" "$GREEN""Creating remote repository...$RESET"

      # gh refuses to add an origin where there is one; the file is put back when gh fails
      [[ -n "$file_origin" ]] && git remote remove origin

      if ! gh repo create "${gh_args[@]}"; then
        [[ -n "$file_origin" ]] && ! git remote get-url origin >/dev/null 2>&1 && git remote add origin "$file_origin"
        printf "\n%b\n" "$RED""Failed to create GitHub repository$RESET"
        _git_init_rollback "$had_git" "$had_readme" "$had_gitignore"
        return 1
      fi
    fi
  fi

  # --- Commit + push ---
  # `command`: an interactive shell aliases ls to eza, whose -A prints nothing here.
  if [[ -n "$(command ls -A | command grep -v '^.git$')" || "$had_readme" == false ]]; then
    _git_init_run "$dry_run" "Would commit: \"$commit_message\"" \
      git_add_all_commit "$commit_message"

    # Skip push for new org repos (--push already handled it)
    if [[ -z "$org_name" || "$repo_exists" == true ]]; then
      _git_init_run "$dry_run" "Would push to origin/main" \
        git push -u origin main || {
          [[ "$dry_run" == false ]] && printf "\n%b\n" "$RED""Failed to push to remote repository$RESET"
          return 1
        }
    fi
  else
    printf "\n%b\n" "$YELLOW""Directory is empty, skipping initial commit$RESET"
  fi

  # --- Done ---
  if [[ "$dry_run" == true ]]; then
    printf "\n%b\n" "$YELLOW""=== DRY RUN complete — no changes were made ===$RESET"
  else
    printf "\n%b\n" "$GREEN""Repository initialized successfully!$RESET"
    printf "\n%b\n" "$GREEN""Current branch: $YELLOW$(git_get_current_branch_name)$RESET"
    printf "%b\n" "$GREEN""Remote URL: $YELLOW$(git_get_remote_url_from_cwd_as_https)$RESET"
  fi
}

# Whether a remote's address is a file on this Mac, as git reads one: file://, or a path with no
# host before its first slash (git@github.com:… and https://… name a host).
# Usage: _git_init_is_file_remote <address>
function _git_init_is_file_remote() {
  local address="$1"

  [[ -z "$address" ]] && return 1
  [[ "$address" == file://* ]] && return 0
  [[ "$address" == *://* || "${address%%/*}" == *:* ]] && return 1
  return 0
}

# Runs a command or prints dry-run description.
# Usage: _git_init_run <dry_run> <description> <command...>
function _git_init_run() {
  local dry_run="$1"; shift
  local description="$1"; shift

  if [[ "$dry_run" == true ]]; then
    printf "\n%b\n" "$YELLOW""[dry-run] $description$RESET"
    return 0
  fi
  "$@"
}

# Reverts artifacts created by git_init on abort.
# Only removes what the script created (checks pre-existing state).
# Usage: _git_init_rollback <had_git> <had_readme> <had_gitignore>
function _git_init_rollback() {
  local had_git="$1"
  local had_readme="$2"
  local had_gitignore="$3"

  if [[ "$had_gitignore" == false && -f ".gitignore" ]]; then
    rm -f ".gitignore"
    printf "%b\n" "$YELLOW""Removed created .gitignore$RESET"
  fi

  if [[ "$had_readme" == false && -f "README.md" ]]; then
    rm -f "README.md"
    printf "%b\n" "$YELLOW""Removed created README.md$RESET"
  fi

  if [[ "$had_git" == false && -d ".git" ]]; then
    rm -rf ".git"
    printf "%b\n" "$YELLOW""Removed created .git directory$RESET"
  fi
}
