# Hosted workflow references

GitHub reads active workflows from the root `.github/workflows/` directory. The candidate stores the workflow definitions here to satisfy the five scheduled delivery lanes' requirement that the default branch have no active workflows.

The live integration inbox is `agent/mp3-native-integration-delivery`. It retains its reviewed workflow definitions and receives the existing lane requests under `ios/automation/requests/`. Its controller pins both workflow files on the inbox branch. A cutover of the default branch needs no edit to the schedule targets or inbox workflow files.

`ios-build.yml` records the hosted candidate checks. For verification of a new commit, run `bash ios/scripts/verify-local-release.sh --smoke` from a clean checkout. `mp3-shelf-delivery.yml` is a reference copy of the inbox workflow.
