# OceanBase MySQL tenant session settings and transaction counters.
namespace eval oceanbasecommon {
    variable query_timeout 0

    proc load_client {} {
        if {[catch {package require obmysqltcl 0.1} message options]} {
            return -options $options "OceanBase driver could not load: $message. Use a Linux HammerDB build containing obmysqltcl, install OceanBase Connector/C (libobclient), and add its library directory to LD_LIBRARY_PATH."
        }
    }

    proc configure {timeout} {
        variable query_timeout
        if {![string is integer -strict $timeout] || $timeout < 0} {
            error "Query timeout must be a non-negative number of seconds"
        }
        set query_timeout $timeout
    }

    proc configure_session {handle} {
        variable query_timeout
        if {$query_timeout > 0} {
            obmysql::exec $handle "SET SESSION ob_query_timeout = [expr {wide($query_timeout) * 1000000}]"
        }
    }

    proc username {user tenant cluster} {
        foreach part [list $user $tenant $cluster] {
            if {[regexp {[@#:\s]} $part]} {error "Use separate user, tenant and cluster fields without @, #, : or whitespace"}
        }
        if {$user eq ""} {error "OceanBase user is required"}
        if {$cluster ne ""} {
            if {$tenant eq ""} {error "OceanBase tenant is required with a cluster"}
            return "$user@$tenant#$cluster"
        }
        # OB Cloud endpoints already identify the tenant, so a bare user is valid.
        if {$tenant eq ""} {return $user}
        return "$user@$tenant"
    }

    proc decode_password {value} {
        # diset/GUI store quotemeta escapes. Decode only that alphabet, leaving
        # literal backslashes (for example in a password containing \n) alone.
        if {[info exists ::quote_passwords] && !$::quote_passwords} {return $value}
        return [regsub -all {\\([][#$;{}])} $value {\1}]
    }

    # Connector/C treats localhost as a Unix socket. OceanBase uses TCP.
    proc tcp_host {host} {
        if {[string equal -nocase $host localhost]} {return 127.0.0.1}
        return $host
    }

    proc connect {host port ssl_options user password {db {}}} {
        set handle [obmysqlconnect -host [tcp_host $host] -port $port {*}$ssl_options -user $user -password $password]
        try {
            configure_session $handle
            if {$db ne ""} {obmysqluse $handle $db}
            obmysql::autocommit $handle 0
            return $handle
        } on error {message options} {
            catch {obmysqlclose $handle}
            return -options $options $message
        }
    }

    proc version {handle} {
        lassign [lindex [obmysql::sel $handle "SELECT VERSION(), @@version_comment" -list] 0] version comment
        return "DBVersion:$version VersionComment:$comment"
    }

    # Keep rows intact for verbose output and row counts. For TPROC-H Q15
    # only the SELECT is timed, and the view is removed even if it fails.
    proc timed_query {handle sql raiseerror {uses_view false}} {
        try {
            if {$uses_view} {
                lassign [split $sql ";"] create_view sql drop_view
                obmysql::exec $handle $create_view
            }
            try {
                set start [clock clicks -millisec]
                set rows [obmysql::sel $handle $sql -list]
                set seconds [expr {([clock clicks -millisec] - $start) / 1000.0}]
            } finally {
                if {$uses_view} {obmysql::exec $handle $drop_view}
            }
            return [list $seconds $rows]
        } on error {message options} {
            if {$raiseerror} {return -options $options "Query error: $message"}
            puts "Query error: $message"
            return [list 0 {}]
        }
    }

    # The first virtual user creates the schema and monitors the loaders.
    # Worker status is indexed by virtual user position, starting at 2.
    proc loader_role {position total} {
        if {$position != 1} {
            puts "Worker Thread"
            return worker
        }
        puts "Monitor Thread"
        tsv::set common thrdlst [linsert [lrepeat $total idle] 0 monitor]
        tsv::set application load "WAIT"
        return monitor
    }

    proc create_database {handle db} {
        puts "CHECKING DATABASE $db"
        obmysqlexec $handle "CREATE DATABASE IF NOT EXISTS `$db` CHARACTER SET latin1 COLLATE latin1_swedish_ci"
        obmysqluse $handle $db
        if {[llength [obmysql::sel $handle "SHOW TABLES" -flatlist]]} {
            error "Database $db is not empty. Specify a new or empty database."
        }
        obmysqlexec $handle "SET FOREIGN_KEY_CHECKS = 0"
    }

    proc drop_schema {workload host port ssl_options user password db} {
        set handle [connect $host $port $ssl_options $user $password]
        try {
            obmysqlexec $handle "DROP DATABASE `$db`"
            puts "$db $workload Schema has been deleted successfully."
        } finally {
            obmysqlclose $handle
        }
    }

    proc check_tables {handle workload db tables} {
        puts "Check tables and indices"
        set existing [obmysql::sel $handle "SHOW TABLES" -flatlist]
        dict for {table expected} $tables {
            if {[lsearch -exact -nocase $existing $table] < 0} {
                error "$workload Schema check failed, missing table $table in $db"
            }
            # The TPROC-C history primary key is optional.
            if {$table ne "history" && ![llength [obmysql::sel $handle "SHOW INDEX FROM $table" -list]]} {
                error "$workload Schema check failed, no index on $table in $db"
            }
            set count [obmysql::sel $handle "SELECT COUNT(*) FROM $table" -flatlist]
            if {$count < $expected} {
                error "$workload Schema check failed, $table in $db has $count rows, expected at least $expected"
            }
            dict set counts $table $count
        }
        return $counts
    }

    proc ssl_options {configuration} {
        set c [dict get $configuration connection]
        if {[dict get $c ob_ssl] ne "true"} {return {-ssl false}}
        set result {-ssl true}
        set key [expr {$::tcl_platform(platform) eq "windows" ? "ob_ssl_windows_capath" : "ob_ssl_linux_capath"}]
        set path [dict get $c $key]
        set ca [dict get $c ob_ssl_ca]
        set two_way [expr {[dict get $c ob_ssl_two_way] eq "true"}]
        if {$ca ne ""} {
            set file [file join $path $ca]
            if {![file readable $file]} {error "SSL CA file is not readable: $file"}
            lappend result -sslca $file
        } elseif {$path ne ""} {
            if {![file isdirectory $path]} {error "SSL CApath is not a directory: $path"}
            lappend result -sslcapath $path
        }
        if {$two_way} {
            foreach {field flag} {ob_ssl_cert -sslcert ob_ssl_key -sslkey} {
                set file [file join $path [dict get $c $field]]
                if {![file isfile $file] || ![file readable $file]} {error "SSL client file is not readable: $file"}
                lappend result $flag $file
            }
        }
        if {[dict get $c ob_ssl_cipher] ne "server"} {lappend result -sslcipher [dict get $c ob_ssl_cipher]}
        return $result
    }

    proc pool_connection {configuration} {
        foreach key {ob_pass ob_tenant ob_cluster} {
            if {![dict exists $configuration $key]} {dict set configuration $key {}}
        }
        foreach key {ob_host ob_port ob_user ob_dbase ob_ssl_options} {
            if {![dict exists $configuration $key]} {error "OceanBase connect pool is missing $key"}
        }
        set port [dict get $configuration ob_port]
        if {![string is integer -strict $port] || $port < 1 || $port > 65535} {error "Invalid OceanBase connect pool port"}
        set user [username [dict get $configuration ob_user] [dict get $configuration ob_tenant] [dict get $configuration ob_cluster]]
        set ssl [dict get $configuration ob_ssl_options]
        dict size $ssl
        return [connect [dict get $configuration ob_host] $port $ssl $user [dict get $configuration ob_pass] [dict get $configuration ob_dbase]]
    }

    proc counter_sql {} {
        # A MySQL tenant sees its own server statistics. Aggregate across its OBServers.
        return {SELECT NAME, SUM(VALUE) FROM oceanbase.GV$SYSSTAT
                WHERE NAME IN ('trans commit count', 'trans rollback count') GROUP BY NAME}
    }

    proc transaction_count {handle} {
        return [parse_transaction_count [obmysql::sel $handle [counter_sql] -list]]
    }

    proc parse_transaction_count {rows} {
        set counters [dict create]
        foreach row $rows {
            if {[llength $row] != 2} {error "Unexpected OceanBase transaction counter row"}
            lassign $row name value
            if {![string is entier -strict $value] || $value < 0} {
                error "Invalid OceanBase transaction counter: $name"
            }
            dict set counters [string tolower $name] $value
        }
        set names {{trans commit count} {trans rollback count}}
        set total 0
        foreach name $names {
            if {![dict exists $counters $name]} {error "OceanBase transaction counter unavailable: $name"}
            incr total [dict get $counters $name]
        }
        return $total
    }
}
package provide oceanbasecommon 1.0
