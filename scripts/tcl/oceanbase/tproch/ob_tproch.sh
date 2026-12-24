#!/usr/bin/env bash
set -euo pipefail
# Use a disposable database. This example drops it after the test.
export TMP="$PWD/TMP"
mkdir -p "$TMP"

# A failed virtual user can leave the CLI exit status at zero.
# Check each step before continuing and omit password changes from the output.
check_step() {
    awk -v success="$1" '
        /:ob_(tpch_)?pass / { next }
        { print; fflush() }
        index($0, success) { done = 1 }
        /FINISHED FAILED/ { failed = 1 }
        END { exit (!done || failed) }'
}

echo "BUILD HAMMERDB SCHEMA"
./hammerdbcli auto ./scripts/tcl/oceanbase/tproch/ob_tproch_buildschema.tcl | check_step "SCHEMA COMPLETE"

echo "CHECK HAMMERDB SCHEMA"
./hammerdbcli auto ./scripts/tcl/oceanbase/tproch/ob_tproch_checkschema.tcl | check_step "checked successfully"

echo "RUN HAMMERDB TEST"
./hammerdbcli auto ./scripts/tcl/oceanbase/tproch/ob_tproch_run.tcl | check_step "ALL VIRTUAL USERS COMPLETE"

echo "DROP HAMMERDB SCHEMA"
./hammerdbcli auto ./scripts/tcl/oceanbase/tproch/ob_tproch_deleteschema.tcl | check_step "deleted successfully"

echo "HAMMERDB RESULT"
./hammerdbcli auto ./scripts/tcl/oceanbase/tproch/ob_tproch_result.tcl
