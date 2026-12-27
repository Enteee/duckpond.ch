#!/usr/bin/env bash
set -exuo pipefail

if [[ $EUID -ne 0 ]]; then
   echo "This script must be run as root"
   exit 1
fi

DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" &> /dev/null && pwd )"

# shellcheck source=./lib.sh
source "${DIR}/lib.sh"

#
# Main
#
# Containers paused by this run. Global (not a `main` local) so the EXIT trap
# can always see it, whatever point we bail out from.
containers_to_pause=()

main(){
  # Everything that only touches the repository runs unpaused. Only
  # create_backup reads the live volumes and therefore needs the stack frozen
  # to get a consistent view of them; init_repo, check_repo, prune_repo,
  # create_backup_list and chown_backup never look at them. This matters a lot
  # more than it sounds: `borg check --verify-data` re-hashes the whole
  # repository, so leaving it inside the pause window froze mail and the
  # tailnet for about ten minutes per run.
  init_repo

  read -r -a containers_to_pause <<< "$(get_all_other_unpaused_containers)"

  # Always unpause, even if a step below fails. Without this, `set -e` aborts
  # between pause_containers and unpause_containers and leaves the whole stack
  # paused indefinitely -- e.g. a stale borg lock makes create_backup exit 2,
  # and every later run then fails the same way with the containers still
  # paused.
  trap 'unpause_containers "${containers_to_pause[@]}"' EXIT INT TERM

  pause_containers "${containers_to_pause[@]}"
  create_backup
  unpause_containers "${containers_to_pause[@]}"

  # Emptied rather than untrapped, so the trap stays armed for the rest of the
  # run and simply has nothing left to do: unpause_containers returns early on
  # an empty list, and unpausing a container twice is an error.
  containers_to_pause=()

  check_repo
  prune_repo
  create_backup_list
  chown_backup
}
main
