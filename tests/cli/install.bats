#!/usr/bin/env bats
#
# install.sh: the prokfinder command in the PATH (link or container wrapper), the block of the shell configuration file
# and the uninstall. Everything happens in the temporary HOME of the test.

setup() {
    load ../helpers/common
    pf_test_setup
    export SHELL=/bin/bash
    echo "# my bashrc" > "${HOME}/.bashrc"
}

@test "install.sh -h shows the options" {
    run bash "${PF_ROOT}/install.sh" -h
    assert_success
    assert_output_contains "--add-to-path"
    assert_output_contains "--container <engine>"
    assert_output_contains "--uninstall"
}

@test "install.sh: unknown option and missing value are command-line errors" {
    run bash "${PF_ROOT}/install.sh" --nope
    assert_failure 1
    assert_output_contains "Unknown option: --nope"
    run bash "${PF_ROOT}/install.sh" --prefix
    assert_failure 1
    assert_output_contains "--prefix needs a folder."
}

@test "install.sh creates the link and prokfinder -h works from another folder, through the link" {
    run bash "${PF_ROOT}/install.sh"
    assert_success
    [[ -L "${HOME}/.local/bin/prokfinder" ]]
    mkdir -p elsewhere
    cd elsewhere
    run "${HOME}/.local/bin/prokfinder" -h
    assert_success
    assert_output_contains "Usage: prokfinder <sub-command> [options]"
}

@test "install.sh --add-to-path twice writes one block, and --uninstall removes the link and the block" {
    run env PATH=/usr/bin:/bin bash "${PF_ROOT}/install.sh" --add-to-path
    assert_success
    run env PATH=/usr/bin:/bin bash "${PF_ROOT}/install.sh" --add-to-path
    assert_success
    assert_output_contains "already has the prokfinder block"
    run grep -c '>>> prokfinder PATH >>>' "${HOME}/.bashrc"
    assert_output_equals "1"
    # a new shell finds the command
    run env -i HOME="${HOME}" PATH=/usr/bin:/bin bash -c 'source ~/.bashrc; command -v prokfinder'
    assert_output_equals "${HOME}/.local/bin/prokfinder"
    run bash "${PF_ROOT}/install.sh" --uninstall
    assert_success
    [[ ! -e "${HOME}/.local/bin/prokfinder" ]]
    run cat "${HOME}/.bashrc"
    assert_output_equals "# my bashrc"
    [[ -f "${HOME}/.bashrc.bak-prokfinder" ]]
}

@test "install.sh never overwrites or removes a prokfinder that it did not create" {
    mkdir -p "${HOME}/.local/bin"
    echo "not ours" > "${HOME}/.local/bin/prokfinder"
    run bash "${PF_ROOT}/install.sh"
    assert_failure 1
    assert_output_contains "was not created by this install.sh"
    run bash "${PF_ROOT}/install.sh" --uninstall
    assert_success
    assert_output_contains "not removed"
    run cat "${HOME}/.local/bin/prokfinder"
    assert_output_equals "not ours"
}

@test "install.sh --container writes a wrapper of the container script, and the link replaces it again" {
    run bash "${PF_ROOT}/install.sh" --container docker --image my/image:1
    assert_success
    run cat "${HOME}/.local/bin/prokfinder"
    assert_output_contains "# prokfinder-container-wrapper"
    assert_output_contains "docker/prokfinder-docker.sh --image my/image:1"
    run bash "${PF_ROOT}/install.sh" --container singularity --image "${HOME}/x.sif"
    assert_success
    run cat "${HOME}/.local/bin/prokfinder"
    assert_output_contains "docker/prokfinder-singularity.sh --engine singularity --image ${HOME}/x.sif"
    run bash "${PF_ROOT}/install.sh"
    assert_success
    [[ -L "${HOME}/.local/bin/prokfinder" ]]
    run bash "${PF_ROOT}/install.sh" --container podman
    assert_failure 1
    assert_output_contains "Invalid --container engine"
}
