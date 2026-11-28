#!/bin/bash
# =============================================================================
# 21-setup-variants.test.sh: system tests for first runs of
# impact-workstation-setup with other values and other starting states
#
# Purpose
#   Each test starts from a machine without settings and checks one variant:
#   every option with a value of its own (group name, group number, model
#   folder, port range, access mode); a group that exists already; a system
#   group, an account name and a used group number, which are refused; a
#   storage root that exists already and is left as it is; a run without a
#   running SSH server; a run from the unpacked folder.
#
# Who runs it
#   tests/workstation/run-tests.sh system   (root, disposable system only)
#
# Usage
#   sudo env IMPACT_TEST_DISPOSABLE=yes bash tests/workstation/run-tests.sh system --filter 21-setup
#
# What it changes on the system
#   The installed commands, test groups, /etc/impact, /srv/impact,
#   /srv/impact-test, the SSH rules file, the storage roots below
#   /mnt/disk_a and /mnt/disk_b.
#
# How to undo
#   The file removes everything it created (suite_teardown).
# =============================================================================

# Reading help: the bash constructs used here are explained at the top of
# ../lib/testlib.sh ("Reading help") and where they are first used.

# The lines for the checking tool "shellcheck" stand before the first command
# of the file and therefore count for the whole file.
# shellcheck disable=SC2016
# Reason for SC2016 (no expansion in single quotes): many texts in this file
# are test data, or lines of small scripts that a test writes. They must stay
# exactly as written.
# shellcheck source-path=SCRIPTDIR
# shellcheck source=../lib/testlib.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/../lib/testlib.sh"

SETUP=/usr/local/bin/impact-workstation-setup
CONF=/etc/impact/impact.conf
RULES=/etc/ssh/sshd_config.d/60-impact.conf

# suite_setup
#   Runs once before the tests of this file: prepares the disposable
#   system as the tests need it.
suite_setup() {
    sys_clean_slate
    sys_storage_up
    sys_install
    sys_admin_create
    sys_register_group research-team
}

# suite_teardown
#   Runs once after the tests of this file: removes everything that the
#   file created, so the next file starts on a clean system.
suite_teardown() {
    rm -rf /srv/impact-test
    sys_clean_slate
}

# setup runs before every test of this file: back to a machine without
# settings, groups, rules and storage content.
setup() {
    rm -f "$RULES"
    rm -rf /etc/impact /srv/impact /srv/impact-test
    local group
    for group in "$SYS_GROUP" research-team; do
        if getent group "$group" >/dev/null; then
            groupdel "$group"
        fi
    done
    find /mnt/disk_a /mnt/disk_b -mindepth 1 -maxdepth 1 -exec rm -rf -- {} +
}

# conf_value KEY
#   Prints the value of KEY in the settings file.
conf_value() {
    sed -n -e "s/^$1=//p" "$CONF"
}

# Every option with its own value.
test_every_option_with_its_own_value() {
    mkdir -p /srv/impact-test
    run_cmd sys_as_admin "$SETUP" \
        --shared-roots "$SYS_ROOT_A" --admin-contact 'Zoë Example, room 1.01' --deputy-contact 'Bob Example' \
        --shared-group research-team --gid 23456 --model-dir /srv/impact-test/models \
        --repo-base '/srv/impact-test/repos/%u' --access-mode direct --min-free-gb 0 \
        --port-min 9000 --port-max=9003 --known-direct-containers 'data_preparation_*,other-?' \
        --min-gui-version 2.2.0
    assert_status 0
    assert_eq 'research-team:x:23456:' "$(getent group research-team)"
    assert_fails getent group "$SYS_GROUP"
    assert_eq '1' "$(conf_value IMPACT_CONF_VERSION)"
    assert_eq '2.2.0' "$(conf_value MIN_GUI_VERSION)"
    assert_eq 'direct' "$(conf_value ACCESS_MODE)"
    assert_eq '/srv/impact-test/repos/%u' "$(conf_value REPO_BASE)"
    assert_eq '/srv/impact-test/models' "$(conf_value MODEL_DIR)"
    assert_eq 'research-team' "$(conf_value SHARED_GROUP)"
    assert_eq "$SYS_ROOT_A" "$(conf_value SHARED_ROOTS)"
    assert_eq '0' "$(conf_value MIN_FREE_GB)"
    assert_eq '9000' "$(conf_value PORT_MIN)"
    assert_eq '9003' "$(conf_value PORT_MAX)"
    assert_eq 'data_preparation_*,other-?' "$(conf_value KNOWN_DIRECT_CONTAINERS)"
    assert_eq 'Zoë Example, room 1.01' "$(conf_value ADMIN_CONTACT)"
    assert_eq 'Bob Example' "$(conf_value DEPUTY_CONTACT)"
    assert_file_facts /srv/impact-test/models 2750 root research-team
    assert_file_facts "$SYS_ROOT_A" 2750 root research-team
    assert_missing "$SYS_ROOT_B"
    assert_file_contains "$RULES" 'Match Group research-team'
    assert_file_contains "$RULES" '    PermitOpen 127.0.0.1:9000 127.0.0.1:9001 127.0.0.1:9002 127.0.0.1:9003'
    assert_file_not_contains "$RULES" '127.0.0.1:8787'
    # The settings file reads back as valid, and a second run has nothing
    # to do.
    load_library
    assert_success impact_conf_load
    run_cmd sys_as_admin "$SETUP"
    assert_status 0
    assert_output_contains 'Nothing to do'
    # The contact text can be removed again with an empty value.
    run_cmd sys_as_admin "$SETUP" --deputy-contact ''
    assert_status 0
    assert_eq '' "$(conf_value DEPUTY_CONTACT)"
    assert_eq 'Zoë Example, room 1.01' "$(conf_value ADMIN_CONTACT)"
}

# Existing group is used as it is.
test_existing_group_is_used_as_it_is() {
    groupadd --gid 34567 "$SYS_GROUP"
    sys_setup
    assert_output_contains "The group 'impact' exists (number 34567)."
    assert_output_not_contains "Create the group"
    assert_eq 'impact:x:34567:' "$(getent group "$SYS_GROUP")"
    assert_file_facts /srv/impact/models 2750 root "$SYS_GROUP"
    # The matching number is accepted; another one is a conflict.
    setup
    groupadd --gid 34567 "$SYS_GROUP"
    sys_setup --gid 34567
    setup
    groupadd --gid 34567 "$SYS_GROUP"
    snapshot_unchanged_by --content /etc/impact /srv /etc/ssh/sshd_config.d /mnt/disk_a /mnt/disk_b -- \
        sys_as_admin "$SETUP" --shared-roots "$SYS_ROOT_A" --admin-contact "$SYS_ADMIN_CONTACT" --gid 34568
    assert_status 4
}

# System group is never used.
test_system_group_is_never_used() {
    groupadd --system "$SYS_GROUP"
    local gid
    gid="$(getent group "$SYS_GROUP" | cut -d: -f3)"
    snapshot_unchanged_by --content /etc/impact /srv /etc/ssh/sshd_config.d /mnt/disk_a /mnt/disk_b -- \
        sys_as_admin "$SETUP" --shared-roots "$SYS_ROOT_A" --admin-contact "$SYS_ADMIN_CONTACT"
    assert_status 4
    assert_output_contains "exists with the number $gid"
    assert_output_contains 'a system group is never used as the shared group'
    assert_missing "$CONF"
    assert_missing "$RULES"
}

# Account name and used number are refused.
test_account_name_and_used_number_are_refused() {
    local before="$TEST_TMP/before" after="$TEST_TMP/after" admin_gid
    snapshot_take "$before" --content /etc/impact /srv /etc/ssh/sshd_config.d /mnt/disk_a /mnt/disk_b
    # The name of an account: its group is that account's personal group.
    run_cmd sys_as_admin "$SETUP" --shared-roots "$SYS_ROOT_A" --admin-contact "$SYS_ADMIN_CONTACT" --shared-group "$SYS_ADMIN"
    assert_status 4
    assert_output_contains "also the name of an account"
    run_cmd sys_as_admin "$SETUP" --shared-roots "$SYS_ROOT_A" --admin-contact "$SYS_ADMIN_CONTACT" --shared-group root
    assert_status 4
    # A group number that another group has.
    admin_gid="$(id -g "$SYS_ADMIN")"
    if ((admin_gid >= 1000 && admin_gid <= 60000)); then
        run_cmd sys_as_admin "$SETUP" --shared-roots "$SYS_ROOT_A" --admin-contact "$SYS_ADMIN_CONTACT" --gid "$admin_gid"
        assert_status 4
        assert_output_contains "The group number $admin_gid is in use by the group '$SYS_ADMIN'"
    fi
    snapshot_take "$after" --content /etc/impact /srv /etc/ssh/sshd_config.d /mnt/disk_a /mnt/disk_b
    snapshot_assert_same "$before" "$after" "a refused call changed the system"
    assert_fails getent group "$SYS_GROUP"
}

# Existing storage root is left as it is.
test_existing_storage_root_is_left_as_it_is() {
    # A root with content that belongs to another account, as on a machine
    # that is already in use.
    mkdir -p "$SYS_ROOT_A/Example/outputs"
    printf 'result\n' >"$SYS_ROOT_A/Example/outputs/file.csv"
    chown -R "$SYS_ADMIN:$SYS_ADMIN" "$SYS_ROOT_A"
    chmod 755 "$SYS_ROOT_A" "$SYS_ROOT_A/Example"
    chmod 700 "$SYS_ROOT_A/Example/outputs"
    # The run creates the group, so the comparison looks at the folder only.
    snapshot_take "$TEST_TMP/before" --content --no-accounts "$SYS_ROOT_A"
    sys_setup
    snapshot_take "$TEST_TMP/after" --content --no-accounts "$SYS_ROOT_A"
    snapshot_assert_same "$TEST_TMP/before" "$TEST_TMP/after" "setup changed an existing storage root"
    assert_output_contains "The storage root $SYS_ROOT_A exists. It is left as it is."
    assert_output_contains "Test that $SYS_ROOT_A accepts access control lists"
    assert_output_not_contains "Create the storage root $SYS_ROOT_A"
    assert_file_facts "$SYS_ROOT_B" 2750 root "$SYS_GROUP"
}

# Root that members cannot enter gives a warning.
test_root_that_members_cannot_enter_gives_a_warning() {
    mkdir -p "$SYS_ROOT_A"
    chown root:root "$SYS_ROOT_A"
    chmod 700 "$SYS_ROOT_A"
    sys_setup
    assert_output_contains "WARNING: Members of 'impact' cannot enter $SYS_ROOT_A"
    assert_output_contains "sudo chgrp impact $SYS_ROOT_A"
    assert_file_facts "$SYS_ROOT_A" 700 root root
}

# Storage root behind a symbolic link gives a warning.
test_storage_root_behind_a_symbolic_link_gives_a_warning() {
    mkdir -p /mnt/disk_a/real-shared
    ln -s /mnt/disk_a/real-shared /mnt/disk_a/link-to-shared
    run_cmd sys_as_admin "$SETUP" --shared-roots /mnt/disk_a/link-to-shared --admin-contact "$SYS_ADMIN_CONTACT"
    assert_status 0
    assert_output_contains 'is a symbolic link or contains one; its real place is /mnt/disk_a/real-shared'
    # The storage check works with the real place.
    load_library
    assert_success impact_conf_load
    mkdir /mnt/disk_a/real-shared/Example
    assert_success impact_storage_check_target /mnt/disk_a/link-to-shared/Example
    assert_eq '/mnt/disk_a/real-shared/Example' "$IMPACT_STORAGE_PATH"
    assert_eq '/mnt/disk_a/real-shared' "$IMPACT_STORAGE_ROOT"
    assert_eq '/mnt/disk_a/real-shared' "$(impact_storage_real_root /mnt/disk_a/link-to-shared)"
    assert_fails impact_storage_real_root /mnt/disk_a/real-shared
}

# Run without a running ssh server.
test_run_without_a_running_ssh_server() {
    if sys_ssh_answers; then
        skip "an SSH server runs on this machine"
    fi
    # Without the folder /run/sshd the self-test of sshd cannot run; the
    # command creates the folder for it.
    rm -rf /run/sshd
    sys_setup
    assert_output_contains 'Create the folder /run/sshd'
    assert_output_contains 'WARNING: No running SSH server was found on this machine.'
    assert_output_not_contains 'The SSH server answers new connections.'
    assert_exists "$RULES"
    assert_success /usr/sbin/sshd -t
    # In a dry run the folder is not created.
    setup
    rm -rf /run/sshd
    run_cmd sys_as_admin "$SETUP" --dry-run --shared-roots "$SYS_ROOT_A" --admin-contact "$SYS_ADMIN_CONTACT"
    assert_status 0
    assert_missing /run/sshd
    mkdir -p /run/sshd
}

# Run from the unpacked folder.
test_run_from_the_unpacked_folder() {
    # The first look at a machine happens before the installation: the
    # command must work from the unpacked folder as well.
    run_cmd sys_as_admin "$WORKSTATION_DIR/bin/impact-workstation-setup" --dry-run \
        --shared-roots "$SYS_ROOT_A" --admin-contact "$SYS_ADMIN_CONTACT"
    assert_status 0
    assert_output_contains '[dry run] Write /etc/impact/github_known_hosts'
    run_cmd bash "$WORKSTATION_DIR/bin/impact-workstation-setup" --help
    assert_status 0
}

# Link at the place of the rules file is refused before any change.
test_link_at_the_place_of_the_rules_file_is_refused_before_any_change() {
    # A symbolic link where the rules file belongs was made by hand. The
    # command could not put it back after a failed check, so it must stop
    # before it changes anything.
    : >"$TEST_TMP/rules-elsewhere"
    ln -s "$TEST_TMP/rules-elsewhere" "$RULES"
    snapshot_unchanged_by --content /etc/impact /srv /etc/ssh/sshd_config.d /mnt/disk_a /mnt/disk_b -- \
        sys_as_admin "$SETUP" --shared-roots "$SYS_ROOT_A" --admin-contact "$SYS_ADMIN_CONTACT"
    assert_status 4
    assert_output_contains 'exists and is no plain file'
    assert_eq "$TEST_TMP/rules-elsewhere" "$(readlink "$RULES")" "the link is still there"
    assert_eq 0 "$(wc -c <"$TEST_TMP/rules-elsewhere")" "nothing was written through the link"
    assert_fails getent group "$SYS_GROUP"
    # The removal refuses it as well.
    run_cmd sys_as_admin "$SETUP" --remove-ssh-rules
    assert_status 4
    assert_exists "$RULES"
    rm -f "$RULES"
}

# Existing folders with other rights are corrected.
test_existing_folders_with_other_rights_are_corrected() {
    mkdir -p /srv/impact/models/Existing-Model /etc/impact
    chmod 755 /srv/impact/models
    chmod 700 /etc/impact
    : >/srv/impact/models/Existing-Model/keep-me
    sys_setup
    assert_output_contains 'Correct the folder /srv/impact/models'
    assert_output_contains 'Correct the folder /etc/impact'
    assert_file_facts /srv/impact/models 2750 root "$SYS_GROUP"
    assert_file_facts /etc/impact 755 root root
    # The content of the folder is not touched.
    assert_file_facts /srv/impact/models/Existing-Model 755 root root
    assert_exists /srv/impact/models/Existing-Model/keep-me
}

# A storage root that refuses access control lists (ACLs) is refused: the
# shared group rules depend on them. A stand-in setfacl that always fails
# plays such a file system. /usr/local/bin comes first in the fixed PATH of
# the commands, so the stand-in is used.
test_storage_root_without_acls_is_refused() {
    printf '#!/bin/sh\n# impact-test stand-in\necho "setfacl: Operation not supported" >&2\nexit 1\n' >/usr/local/bin/setfacl
    chmod 755 /usr/local/bin/setfacl
    run_cmd sys_as_admin "$SETUP" --shared-roots "$SYS_ROOT_A" --admin-contact "$SYS_ADMIN_CONTACT"
    rm -f /usr/local/bin/setfacl
    assert_status 1
    assert_output_contains "The storage root $SYS_ROOT_A does not accept access control lists."
    assert_missing "$CONF"
    assert_missing "$RULES"
    # The probe folder was removed again.
    assert_eq '' "$(find "$SYS_ROOT_A" -mindepth 1 -name '.impact-acl-test.*' 2>/dev/null)"
}

# The "How to undo" lines of a first run, followed from top to bottom as
# printed, remove everything the run created: the SSH rules come first and
# the group comes last, after the folders that use it. Only the folders of
# the administrator files stay (they hold the log of the run). The folder
# /srv/impact, which the run created above MODEL_DIR, goes too: the state
# afterwards equals the state before the run (a snapshot of the accounts,
# the groups and the touched folders). (Before, /srv/impact stayed.)
test_undo_lines_of_the_first_run_work_in_the_printed_order() {
    local line
    local -a commands=()
    snapshot_take "$TEST_TMP/before" --content /etc/impact /etc/ssh/sshd_config.d /srv /mnt/disk_a /mnt/disk_b
    run_cmd sys_as_admin "$SETUP" --shared-roots "$SYS_ROOT_A,$SYS_ROOT_B" --admin-contact "$SYS_ADMIN_CONTACT"
    assert_status 0
    printf '%s\n' "$RUN_OUTPUT" >"$TEST_TMP/first-run-output"
    mapfile -t commands < <(sed -n -e '/^How to undo:$/,/^[^ ]/p' "$TEST_TMP/first-run-output" |
        sed -n -e 's/^  - [^:]*: \(sudo .*\)$/\1/p')
    assert_contains "${commands[0]}" '--remove-ssh-rules' "first undo line"
    assert_contains "${commands[${#commands[@]} - 1]}" 'groupdel impact' "last undo line"
    assert_contains "$(printf '%s\n' "${commands[@]}")" 'sudo rmdir /srv/impact/models'$'\n''sudo rmdir /srv/impact'$'\n'
    assert_contains "$(printf '%s\n' "${commands[@]}")" 'sudo rmdir /etc/impact'
    assert_output_contains 'and the missing folders above it: /srv/impact (owner root, group root, mode 755)'
    for line in "${commands[@]}"; do
        run_cmd runuser -u "$SYS_ADMIN" -- bash -c "cd / && $line"
        if [[ "$RUN_STATUS" != 0 ]]; then
            fail "the undo line '$line' failed: $RUN_OUTPUT"
        fi
    done
    assert_missing "$RULES"
    assert_missing /etc/impact
    assert_missing /srv/impact/models
    assert_missing "$SYS_ROOT_A"
    assert_missing "$SYS_ROOT_B"
    assert_missing /srv/impact
    assert_fails getent group "$SYS_GROUP"
    snapshot_take "$TEST_TMP/after" --content /etc/impact /etc/ssh/sshd_config.d /srv /mnt/disk_a /mnt/disk_b
    snapshot_assert_same "$TEST_TMP/before" "$TEST_TMP/after" "the state after every undo line of the first run"
}

# A later run that corrects the rights of an existing MODEL_DIR prints an
# undo line that sets the previous mode exactly, also without the setgid
# bit: "chmod 00755" (GNU chmod keeps the setgid bit of a folder under
# "chmod 755"). Followed as printed, the folder is root:root 755 again.
# (Before, the line was "chmod 755" and left the folder at 2755.)
test_the_undo_line_of_a_corrected_folder_clears_the_setgid_bit() {
    mkdir -p /srv/impact/models
    chown root:root /srv/impact/models
    chmod 755 /srv/impact/models
    run_cmd sys_as_admin "$SETUP" --shared-roots "$SYS_ROOT_A" --admin-contact "$SYS_ADMIN_CONTACT"
    assert_status 0
    assert_file_facts /srv/impact/models 2750 root "$SYS_GROUP"
    local line
    line="$(sed -n -e 's/^  - Set the previous owner, group and mode of \/srv\/impact\/models again: \(sudo .*\)$/\1/p' <<<"$RUN_OUTPUT")"
    assert_eq 'sudo chown root:root /srv/impact/models && sudo chmod 00755 /srv/impact/models' "$line" "the printed undo line"
    run_cmd runuser -u "$SYS_ADMIN" -- bash -c "cd / && $line"
    assert_status 0
    assert_file_facts /srv/impact/models 755 root root
}

# GitHub's host keys and the undo lines of a later run. (1) The file is
# missing before a run that changes a setting: the line that removes it
# comes after the line that sets the previous values again (that line
# writes the file again), so followed from top to bottom the file is gone
# again, as before the run. (2) An older file with other content: the run
# keeps it in /opt/impact/admin and its undo line puts it back, also after
# the settings line; it never deletes it. (Before, the line "sudo rm" came
# first in both cases, so the file stayed in case 1, and in case 2 it
# deleted a file that the run had not created.)
test_the_undo_lines_for_githubs_host_keys_restore_the_state_before() {
    local hosts=/etc/impact/github_known_hosts line
    local -a commands=()
    run_cmd sys_as_admin "$SETUP" --shared-roots "$SYS_ROOT_A" --admin-contact "$SYS_ADMIN_CONTACT"
    assert_status 0
    # Case 1: no file before the run.
    rm -f -- "$hosts"
    run_cmd sys_as_admin "$SETUP" --port-max 8810
    assert_status 0
    mapfile -t commands < <(sed -n -e '/^How to undo:$/,/^[^ ]/p' <<<"$RUN_OUTPUT" | sed -n -e 's/^  - [^:]*: \(sudo .*\)$/\1/p')
    assert_eq 'sudo impact-workstation-setup --port-max 8830' "${commands[0]}" "first undo line"
    assert_eq "sudo rm $hosts" "${commands[1]}" "second undo line"
    assert_output_contains "  - Then remove GitHub's host keys (there was no such file before this run): sudo rm $hosts"
    for line in "${commands[@]}"; do
        run_cmd runuser -u "$SYS_ADMIN" -- bash -c "cd / && $line"
        assert_status 0
    done
    assert_missing "$hosts"
    assert_eq 8830 "$(conf_value PORT_MAX)"
    # Case 2: an older file with other content.
    printf '%s\n' '# an older list of host keys' >"$hosts"
    chmod 640 -- "$hosts"
    cp -p -- "$hosts" "$TEST_TMP/older-hosts"
    run_cmd sys_as_admin "$SETUP" --port-max 8810
    assert_status 0
    assert_success cmp -s "$WORKSTATION_DIR/etc/github_known_hosts" "$hosts"
    mapfile -t commands < <(sed -n -e '/^How to undo:$/,/^[^ ]/p' <<<"$RUN_OUTPUT" | sed -n -e 's/^  - [^:]*: \(sudo .*\)$/\1/p')
    assert_eq 'sudo impact-workstation-setup --port-max 8830' "${commands[0]}" "first undo line"
    assert_matches "${commands[1]}" "^sudo cp -p /opt/impact/admin/github_known_hosts\\.before-[0-9]{8}T[0-9]{6}Z $hosts\$"
    assert_output_not_contains "sudo rm $hosts"
    for line in "${commands[@]}"; do
        run_cmd runuser -u "$SYS_ADMIN" -- bash -c "cd / && $line"
        assert_status 0
    done
    assert_success cmp -s "$TEST_TMP/older-hosts" "$hosts"
    assert_file_facts "$hosts" 640 root root
    rm -f /opt/impact/admin/github_known_hosts.before-*
}
