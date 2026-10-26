# launchd helper for per-user agents (domain gui/<uid>).
# Usage: lagent <load|unload|reload|status|delete> <label | path/to/file.plist>
#        lagent list [pattern]   # agents in ~/Library/LaunchAgents, loaded or not
# delete runs without a prompt (agent-friendly; the Trash makes it reversible),
# unloads the job if loaded, then puts the plist
# in the Trash (recoverable), never rm: /usr/bin/trash on macOS 15 Sequoia and
# later, a plain move into ~/.Trash before that.
# A bare label resolves to ~/Library/LaunchAgents/<label>.plist.
#
# Gotchas:
# - `plutil -extract … raw` needs macOS 12 Monterey or later.
# - reload waits after bootout because bootout returns before the service is
#   actually gone; a bootstrap right after it is reported to fail with
#   `5: Input/output error` (reported by others, not reproduced here).
# - The Disabled check only reads the plist. If launchd's override database
#   marks the label disabled (`launchctl disable`), bootstrap still fails with
#   launchd's own error; lagent never touches the override database.
# - load on an already-loaded job fails with launchd's error: use reload.
# - status greps the text output of `launchctl print`, which Apple documents
#   as unstable. If it says "not loaded" for a running job, check the raw
#   `launchctl print gui/$UID/<label>` output.
# - Per-user agents only. /Library/LaunchDaemons needs sudo and the system
#   domain, which lagent does not handle.
# - delete leaves any `launchctl disable` entry for the label in launchd's
#   override database; reusing the label later inherits it.
# - Finder's "Put Back" is reported to work only for files Finder itself
#   trashed, so after delete, restore by dragging the plist out of the Trash.
function lagent() {
  local action=$1 target=$2
  local usage="usage: lagent <load|unload|reload|status|delete> <label | file.plist>
       lagent list [pattern]"
  if [[ -z $action ]]; then
    print -u2 $usage
    return 2
  fi
  if [[ $action != (list|load|unload|reload|status|delete) ]]; then
    print -u2 "lagent: unknown action '$action' (list|load|unload|reload|status|delete)"
    return 2
  fi
  if [[ $action == list ]]; then
    _lagent_list "$target"
    return
  fi
  if [[ -z $target ]]; then
    print -u2 $usage
    return 2
  fi

  local plist=$target
  [[ $target == *.plist ]] || plist=~/Library/LaunchAgents/$target.plist
  if [[ ! -f $plist ]]; then
    print -u2 "lagent: no plist at $plist"
    return 1
  fi

  local label
  label=$(plutil -extract Label raw -o - "$plist") || return 1
  local service=gui/$UID/$label

  case $action in
    load)
      plutil -lint -s "$plist" || return 1
      if [[ $(plutil -extract Disabled raw -o - "$plist" 2>/dev/null) == true ]]; then
        print -u2 "lagent: $label has Disabled=true in $plist, set it to false first"
        return 1
      fi
      launchctl bootstrap gui/$UID "$plist"
      ;;
    unload)
      launchctl bootout $service
      ;;
    reload)
      launchctl bootout $service 2>/dev/null
      # bootout returns before the service is fully gone; wait up to ~2s
      local tries=20
      while (( tries-- )) && launchctl print $service &>/dev/null; do
        sleep 0.1
      done
      lagent load "$plist"
      ;;
    status)
      launchctl print $service 2>/dev/null | grep -E '^\s*(state|runs|last exit code) =' \
        || print "$label: not loaded"
      ;;
    delete)
      if launchctl print $service &>/dev/null; then
        if ! launchctl bootout $service; then
          print -u2 "lagent: could not unload $label, plist left in place"
          return 1
        fi
        print "unloaded $label"
      else
        print "$label not loaded, nothing to unload"
      fi
      if [[ -x /usr/bin/trash ]]; then
        if ! /usr/bin/trash "$plist"; then
          print -u2 "lagent: could not move $plist to the Trash"
          return 1
        fi
        print "moved $plist to the Trash"
        return
      fi
      local trashed=~/.Trash/${plist:t}
      [[ -e $trashed ]] && trashed=~/.Trash/${plist:t:r}.$(date +%Y%m%d-%H%M%S).plist
      if ! mv "$plist" "$trashed"; then
        print -u2 "lagent: could not move $plist to $trashed"
        return 1
      fi
      print "moved $plist to $trashed"
      ;;
  esac
}

# Lists every plist in ~/Library/LaunchAgents with whether launchd has it loaded
# and whether the plist sets Disabled=true. Optional pattern filters by label.
function _lagent_list() {
  local pattern=$1 plist label loaded disabled
  local -a plists=(~/Library/LaunchAgents/*.plist(N))
  if (( ! $#plists )); then
    print "no plists in ~/Library/LaunchAgents"
    return
  fi

  for plist in $plists; do
    label=$(plutil -extract Label raw -o - "$plist" 2>/dev/null) || label="${plist:t:r} (no Label key)"
    [[ -z $pattern || $label == *$pattern* ]] || continue
    loaded=-
    launchctl print gui/$UID/$label &>/dev/null && loaded=loaded
    disabled=
    [[ $(plutil -extract Disabled raw -o - "$plist" 2>/dev/null) == true ]] && disabled="  (Disabled=true)"
    printf '%-7s %s%s\n' $loaded $label $disabled
  done
}
