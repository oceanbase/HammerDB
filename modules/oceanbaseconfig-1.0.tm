# OceanBase defaults are applied after XML or SQLite loading. The shared XML
# parser deliberately retains its existing handling of empty elements.
namespace eval oceanbaseconfig {
    proc merge_registry {saved defaults} {
        # Preserve saved categories, add new ones and migrate the old OB binding.
        set defaults [regsub -all {(TP)(RO)(C-[CH])} $defaults {\1\3}]
        set missing {}
        dict for {name values} $defaults {
            if {![dict exists $saved $name]} {
                dict set missing $name $values
            }
        }
        set binding_update {}
        if {[dict exists $saved oceanbase library] &&
            [dict get $saved oceanbase library] eq "mysqltcl" &&
            [dict exists $defaults oceanbase library] &&
            [dict get $defaults oceanbase library] eq "obmysqltcl"} {
            foreach key {library commands} {
                if {[dict exists $defaults oceanbase $key]} {
                    dict set binding_update $key [dict get $defaults oceanbase $key]
                }
            }
        }
        if {[dict size $missing] || [dict size $binding_update]} {
            package require sqlite3
            sqlite3 ::oceanbaseconfig::registrydb [CheckSQLiteDB database]
            try {
                registrydb timeout 30000
                registrydb transaction {
                    dict for {name values} $missing {
                        if {![regexp {^[a-z][a-z0-9_]*$} $name]} {error "Invalid database category: $name"}
                        registrydb eval "CREATE TABLE IF NOT EXISTS ${name}(key TEXT, val TEXT)"
                        dict for {key value} $values {
                            registrydb eval "INSERT INTO ${name}(key,val) VALUES(\$key,\$value)"
                        }
                    }
                    dict for {key value} $binding_update {
                        registrydb eval {DELETE FROM oceanbase WHERE key=$key}
                        registrydb eval {INSERT INTO oceanbase(key,val) VALUES($key,$value)}
                    }
                }
            } finally {
                registrydb close
            }
        }
        dict for {key value} $binding_update {dict set saved oceanbase $key $value}
        return [dict merge $saved $missing]
    }

    proc save {configuration {counter {}}} {
        set configuration [normalize $configuration]
        package require sqlite3
        sqlite3 ::oceanbaseconfig::savedb [CheckSQLiteDB oceanbase]
        try {
            savedb timeout 30000
            if {[dict size $counter]} {
                set generic_file [CheckSQLiteDB generic]
                savedb eval {ATTACH DATABASE $generic_file AS generic_config}
            }
            savedb transaction {
                dict for {group values} $configuration {
                    if {$group ni {connection tpcc tpch}} {error "Unknown OceanBase configuration group: $group"}
                    savedb eval "CREATE TABLE IF NOT EXISTS ${group}(key TEXT, val TEXT)"
                    savedb eval "DELETE FROM ${group}"
                    dict for {key value} $values {
                        savedb eval "INSERT INTO ${group}(key,val) VALUES(\$key,\$value)"
                    }
                }
                dict for {key value} $counter {
                    if {$key ni {tc_refresh_rate tc_log_to_temp tc_unique_log_name tc_log_timestamps} || ![string is integer -strict $value]} {
                        error "Invalid transaction counter option: $key"
                    }
                    savedb eval {UPDATE generic_config.transaction_counter SET val=$value WHERE key=$key}
                    if {[savedb changes] == 0} {savedb eval {INSERT INTO generic_config.transaction_counter(key,val) VALUES($key,$value)}}
                }
            }
        } finally {
            savedb close
        }
    }

    proc initialize {database configuration} {
        if {$database eq "mysql"} {return [remove_legacy_mysql_options $configuration]}
        if {$database ne "oceanbase"} {return $configuration}
        set normalized [normalize $configuration]
        if {$normalized ne $configuration} {
            # Persist additions and removals together so XML, GUI and CLI see
            # the same configuration after the next SQLite-backed startup.
            save $normalized
        }
        return $normalized
    }

    proc remove_legacy_mysql_options {configuration} {
        set removed {}
        foreach {group key} {
            connection mysql_oceanbase_port
            tpch mysql_ob_tenant_name
            tpch mysql_tpch_obcompat
            tpch mysql_ob_partition_num
        } {
            if {[dict exists $configuration $group $key]} {
                dict unset configuration $group $key
                lappend removed $group $key
            }
        }
        if {[llength $removed]} {
            package require sqlite3
            sqlite3 ::oceanbaseconfig::legacydb [CheckSQLiteDB mysql]
            try {
                legacydb timeout 30000
                legacydb transaction {
                    foreach {group key} $removed {
                        if {[legacydb onecolumn {SELECT count(*) FROM sqlite_master WHERE type='table' AND name=$group}]} {
                            legacydb eval "DELETE FROM ${group} WHERE key=\$key"
                        }
                    }
                }
            } finally {
                legacydb close
            }
        }
        return $configuration
    }

    proc check_mode {config} {
        if {[dict exists $config connection ob_compatibility_mode] &&
            ![string equal -nocase [dict get $config connection ob_compatibility_mode] mysql]} {
            error "OceanBase currently supports only MySQL-compatible tenants"
        }
    }

    proc boolean_option {key} {
        expr {$key in {ob_ssl ob_ssl_two_way ob_distributed_schema
            ob_prepared ob_no_stored_procs ob_raiseerror ob_keyandthink
            ob_allwarehouse ob_timeprofile ob_tpch_optimized_schema
            ob_raise_query_error ob_verbose ob_refresh_on ob_refresh_verbose
            ob_history_pk ob_async_scale ob_async_verbose ob_connect_pool ob_cloud_query}}
    }

    proc validate {config} {
        package require oceanbasecommon
        check_mode $config
        set config [normalize $config]
        foreach {group key minimum maximum} {
            connection ob_port 1 65535
            connection ob_query_timeout 1 86400
            tpcc ob_partition_count 1 8192
            tpch ob_tpch_partition_count 1 8192
            tpcc ob_async_client 1 2147483647
            tpcc ob_async_delay 0 2147483647
            tpcc ob_count_ware 1 100000
            tpcc ob_num_vu 1 512
            tpcc ob_total_iterations 1 2147483647
            tpcc ob_rampup 0 2147483647
            tpcc ob_duration 1 2147483647
            tpch ob_num_tpch_threads 1 512
            tpch ob_total_querysets 1 2147483647
            tpch ob_update_sets 1 2147483647
            tpch ob_trickle_refresh 0 2147483647
        } {
            if {[dict exists $config $group $key]} {
                set value [dict get $config $group $key]
                if {![string is integer -strict $value] || $value < $minimum || $value > $maximum} {
                    error "$key must be an integer from $minimum to $maximum"
                }
            }
        }
        dict for {group values} $config {
            dict for {key value} $values {
                if {[boolean_option $key] && $value ni {true false}} {error "$key must be true or false"}
            }
        }
        if {[dict exists $config tpcc ob_driver] && [dict get $config tpcc ob_driver] ni {test timed}} {error "Driver must be test or timed"}
        if {[dict exists $config tpch ob_scale_fact] && [dict get $config tpch ob_scale_fact] ni {1 10 30 100 300 1000 3000 10000 30000 100000}} {
            error "Unsupported TPROC-H scale factor"
        }
        set tenant [dict get $config connection ob_tenant]
        set cluster [dict get $config connection ob_cluster]
        foreach {group prefix} {tpcc ob_ tpch ob_tpch_} {
            ::oceanbasecommon::username [dict get $config $group ${prefix}user] $tenant $cluster
            set db [dict get $config $group ${prefix}dbase]
            if {$db eq "" || [regexp {[`\x00]} $db]} {error "Invalid OceanBase database name"}
        }
        if {[dict get $config tpcc ob_connect_pool]} {
            if {[dict get $config tpcc ob_no_stored_procs]} {error "Cluster Connect Pool requires stored procedures"}
            dict set config tpcc ob_prepared true
        }
        if {[dict get $config tpcc ob_async_scale]} {dict set config tpcc ob_keyandthink true}
        return $config
    }

    # Return a copy for the current workload. Persist the user and routing fields separately.
    proc workload {config group} {
        set config [validate $config]
        set prefix [expr {$group eq "tpcc" ? "ob_" : "ob_tpch_"}]
        set user [dict get $config $group ${prefix}user]
        set tenant [dict get $config connection ob_tenant]
        set cluster [dict get $config connection ob_cluster]
        dict set config $group ${prefix}user [::oceanbasecommon::username $user $tenant $cluster]
        dict set config $group ${prefix}pass [::oceanbasecommon::decode_password [dict get $config $group ${prefix}pass]]
        dict set config connection ob_ssl_options [::oceanbasecommon::ssl_options $config]
        return $config
    }

    proc normalize {configuration} {
        foreach {group key} {
            connection ob_socket
            tpcc ob_partition
            tpcc ob_storage_engine
            tpch ob_tpch_storage_engine
        } {
            if {[dict exists $configuration $group $key]} {dict unset configuration $group $key}
        }
        set defaults {connection {ob_compatibility_mode mysql ob_cluster {}}}
        set mode mysql
        if {[dict exists $configuration connection ob_compatibility_mode]} {
            set mode [string tolower [dict get $configuration connection ob_compatibility_mode]]
        }
        if {$mode eq "mysql"} {
            dict set defaults tpcc ob_pass ""
            dict set defaults tpcc ob_distributed_schema false
            dict set defaults tpcc ob_partition_count 24
            foreach {key value} {ob_history_pk false ob_async_scale false ob_async_client 10 ob_async_verbose false ob_async_delay 1000 ob_connect_pool false} {
                dict set defaults tpcc $key $value
            }
            dict set defaults tpch ob_tpch_pass ""
            dict set defaults tpch ob_tpch_optimized_schema false
            dict set defaults tpch ob_tpch_partition_count 24
            dict set defaults tpch ob_cloud_query false
        }
        dict for {group values} $defaults {
            dict for {key value} $values {
                if {![dict exists $configuration $group $key]} {
                    dict set configuration $group $key $value
                }
            }
        }
        return $configuration
    }
}
package provide oceanbaseconfig 1.0
