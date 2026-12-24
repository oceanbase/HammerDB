# OceanBase schema, driver, counter and metrics dialogs.
package require oceanbaseconfig
package require oceanbasecommon

proc configobtpcc {option} {obopt::show_options tpcc $option}
proc configobtpch {option} {obopt::show_options tpch $option}
proc countobopts {bm} {obopt::show_options [expr {$bm eq "TPC-C" ? "tpcc" : "tpch"}] counter}

namespace eval obopt {
    variable options_context
    variable option_widgets

    # Schema scripts share the same editor, virtual user setup and client.
    proc start_schema {workload action timeout {users 1}} {
        global maxvuser suppo ntimes _ED
        set maxvuser $users
        set suppo 1
        set ntimes 1
        ed_edit_clear
        set _ED(packagekeyname) "OceanBase $workload $action"
        if {[catch {load_virtual} message]} {
            puts "Failed to create threads for schema $action: $message"
            return false
        }
        .ed_mainFrame.mainwin.textFrame.left.text fastinsert end "#!/usr/local/bin/tclsh9.0
#LOAD LIBRARIES AND MODULES
package require oceanbasecommon
oceanbasecommon::load_client
oceanbasecommon::configure $timeout
"
        return true
    }

    proc option_fields {group option} {
        if {$option eq "counter"} {
            return {{tc_refresh_rate {Refresh Rate (secs)} entry} {tc_log_to_temp {Log Output to Temp} boolean}
                {tc_unique_log_name {Use Unique Log Name} boolean} {tc_log_timestamps {Log Timestamps} boolean}}
        }
        if {$group eq "tpcc"} {
            set schema {{ob_count_ware {Warehouses} warehouse} {ob_num_vu {Virtual Users to Build Schema} spin}
                {ob_history_pk {History Primary Key} boolean}
                {ob_distributed_schema {Distributed schema} boolean} {ob_partition_count {Partition count} entry}}
            set driver {{ob_driver {Driver Script} driver} {ob_total_iterations {Total Transactions per User} entry}
                {ob_raiseerror {Exit on OceanBase Error} boolean} {ob_keyandthink {Keying and Thinking Time} boolean}
                {ob_prepared {Prepare Statements} boolean} {ob_no_stored_procs {No Stored Procedures} boolean}
                {ob_rampup {Minutes of Rampup Time} entry} {ob_duration {Minutes for Test Duration} entry}
                {ob_allwarehouse {Use All Warehouses} boolean} {ob_timeprofile {Time Profile} boolean}
                {ob_async_scale {Asynchronous Scaling} boolean} {ob_async_client {Asynch Clients per Virtual User} entry}
                {ob_async_delay {Asynch Client Login Delay (ms)} entry} {ob_async_verbose {Asynchronous Verbose} boolean}
                {ob_connect_pool {Cluster Connect Pool} boolean}}
        } else {
            set schema {{ob_scale_fact {Scale Factor} scale}
                {ob_num_tpch_threads {Virtual Users to Build Schema} spin}
                {ob_tpch_optimized_schema {Distributed schema} boolean} {ob_tpch_partition_count {Partition count} entry}}
            set driver {{ob_total_querysets {Total Query Sets per User} entry} {ob_raise_query_error {Exit on OceanBase Error} boolean}
                {ob_verbose {Verbose Output} boolean} {ob_refresh_on {Refresh Function} boolean}
                {ob_update_sets {Number of Update Sets} entry} {ob_trickle_refresh {Trickle Refresh Delay (ms)} entry}
                {ob_refresh_verbose {Refresh Verbose} boolean} {ob_cloud_query {Cloud Analytic Queries} boolean}}
        }
        switch $option {
            build {return $schema}
            drive {return $driver}
            all {return [concat $schema $driver]}
            default {error "Unknown OceanBase options: $option"}
        }
    }

    proc option_row {frame row section key label kind} {
        variable options
        variable option_widgets
        ttk::label $frame.l$row -text "$label :"
        set widget $frame.e$row
        set valuevar ::obopt::options($section,$key)
        switch $kind {
            boolean {ttk::checkbutton $widget -variable $valuevar -onvalue true -offvalue false -command [list ::obopt::option_changed $key]}
            flag {ttk::checkbutton $widget -variable $valuevar -onvalue 1 -offvalue 0 -command [list ::obopt::option_changed $key]}
            driver {
                ttk::frame $widget
                foreach {value text} {test {Test Driver Script} timed {Timed Driver Script}} {
                    ttk::radiobutton $widget.$value -text $text -value $value -variable $valuevar -command [list ::obopt::option_changed $key]
                    pack $widget.$value -anchor w
                }
            }
            sslmode {
                ttk::frame $widget
                foreach {value text} {false {SSL One-Way} true {SSL Two-Way}} {
                    ttk::radiobutton $widget.$value -text $text -value $value -variable $valuevar -command [list ::obopt::option_changed $key]
                    pack $widget.$value -side left -padx 2
                }
            }
            scale {ttk::combobox $widget -textvariable $valuevar -values {1 10 30 100 300 1000 3000 10000 30000 100000} -width 28}
            warehouse {ttk::spinbox $widget -textvariable $valuevar -values [get_warehouse_list_for_spinbox] -width 28}
            spin {ttk::spinbox $widget -textvariable $valuevar -from 1 -to 512 -width 28}
            mode {ttk::combobox $widget -textvariable $valuevar -values {mysql} -state readonly -width 28}
            default {
                ttk::entry $widget -textvariable $valuevar -width 30
                if {$kind eq "password"} {$widget configure -show *}
            }
        }
        grid $frame.l$row -row $row -column 0 -sticky e -padx 5 -pady 3
        grid $widget -row $row -column 1 -sticky ew -padx 5 -pady 3
        set option_widgets($key) $widget
    }

    proc option_enabled {key enabled} {
        variable option_widgets
        if {![info exists option_widgets($key)]} {return}
        set widget $option_widgets($key)
        if {$enabled} {$widget state !disabled} else {$widget state disabled}
        foreach child [winfo children $widget] {
            if {$enabled} {$child state !disabled} else {$child state disabled}
        }
    }

    proc option_changed {key} {
        variable options
        variable options_context
        set group [lindex $options_context 0]
        if {$group eq "tpcc"} {
            switch $key {
                ob_driver {
                    if {$options(tpcc,ob_driver) eq "test"} {
                        set options(tpcc,ob_async_scale) false
                        set options(tpcc,ob_async_verbose) false
                        set options(tpcc,ob_timeprofile) false
                        set options(tpcc,ob_allwarehouse) false
                    }
                }
                ob_async_scale {if {$options(tpcc,ob_async_scale) eq "true"} {set options(tpcc,ob_keyandthink) true}}
                ob_keyandthink {if {$options(tpcc,ob_keyandthink) eq "false"} {set options(tpcc,ob_async_scale) false}}
                ob_connect_pool {
                    if {$options(tpcc,ob_connect_pool) eq "true"} {
                        set options(tpcc,ob_prepared) true
                        set options(tpcc,ob_no_stored_procs) false
                    }
                }
                ob_prepared {if {$options(tpcc,ob_prepared) eq "true"} {set options(tpcc,ob_no_stored_procs) false}}
                ob_no_stored_procs {if {$options(tpcc,ob_no_stored_procs) eq "true"} {set options(tpcc,ob_prepared) false}}
            }
        }
        update_option_states
    }

    proc update_option_states {} {
        variable options
        variable options_context
        lassign $options_context group option
        set ssl [expr {$options(connection,ob_ssl) eq "true"}]
        foreach key {ob_ssl_two_way ob_ssl_linux_capath ob_ssl_windows_capath ob_ssl_ca ob_ssl_cipher} {option_enabled $key $ssl}
        foreach key {ob_ssl_cert ob_ssl_key} {option_enabled $key [expr {$ssl && $options(connection,ob_ssl_two_way) eq "true"}]}
        if {$option eq "counter"} {
            foreach key {tc_unique_log_name tc_log_timestamps} {option_enabled $key $options(counter,tc_log_to_temp)}
        } elseif {$group eq "tpcc"} {
            set timed [expr {$options(tpcc,ob_driver) eq "timed"}]
            foreach key {ob_rampup ob_duration ob_allwarehouse ob_timeprofile ob_async_scale} {option_enabled $key $timed}
            foreach key {ob_async_client ob_async_delay ob_async_verbose} {option_enabled $key [expr {$timed && $options(tpcc,ob_async_scale) eq "true"}]}
            option_enabled ob_keyandthink [expr {$options(tpcc,ob_async_scale) ne "true"}]
            option_enabled ob_prepared [expr {$options(tpcc,ob_connect_pool) ne "true" && $options(tpcc,ob_no_stored_procs) ne "true"}]
            option_enabled ob_no_stored_procs [expr {$options(tpcc,ob_connect_pool) ne "true" && $options(tpcc,ob_prepared) ne "true"}]
            option_enabled ob_partition_count [expr {$options(tpcc,ob_distributed_schema) eq "true"}]
        } else {
            foreach key {ob_update_sets ob_trickle_refresh ob_refresh_verbose} {option_enabled $key [expr {$options(tpch,ob_refresh_on) eq "true"}]}
            option_enabled ob_tpch_partition_count [expr {$options(tpch,ob_tpch_optimized_schema) eq "true"}]
        }
    }

    proc show_options {group option} {
        global configoceanbase genericdict
        variable options
        variable options_context
        variable option_widgets
        set normalized [::oceanbaseconfig::normalize $configoceanbase]
        catch {destroy .oboptions}
        array unset options
        array unset option_widgets
        set options_context [list $group $option]
        dict for {section values} $normalized {
            dict for {key value} $values {
                if {$key in {ob_pass ob_tpch_pass}} {set value [::oceanbasecommon::decode_password $value]}
                set options($section,$key) $value
            }
        }
        if {$option eq "counter"} {
            dict for {key value} [dict get $genericdict transaction_counter] {set options(counter,$key) $value}
        }
        ttk::toplevel .oboptions
        wm transient .oboptions .ed_mainFrame
        set workload [expr {$group eq "tpcc" ? "TPROC-C" : "TPROC-H"}]
        set caption [dict get {all Schema build Build drive Driver counter {Transaction Counter}} $option]
        wm title .oboptions "OceanBase $workload $caption Options"
        ttk::frame .oboptions.mode -padding 8
        option_row .oboptions.mode 1 connection ob_compatibility_mode {Tenant Mode} mode
        grid columnconfigure .oboptions.mode 1 -weight 1
        pack .oboptions.mode -fill x -padx 5
        ttk::notebook .oboptions.tabs
        ttk::frame .oboptions.tabs.connection -padding 8
        ttk::frame .oboptions.tabs.settings -padding 8
        .oboptions.tabs add .oboptions.tabs.connection -text Connection
        .oboptions.tabs add .oboptions.tabs.settings -text Settings
        pack .oboptions.tabs -fill both -expand 1 -padx 5 -pady 5
        set frame .oboptions.tabs.connection
        set fields {{ob_host {OceanBase Host} entry} {ob_port {OceanBase Port} entry}
            {ob_ssl {SSL} boolean} {ob_ssl_two_way {SSL Mode} sslmode}}
        set capath [expr {$::tcl_platform(platform) eq "windows" ? "ob_ssl_windows_capath" : "ob_ssl_linux_capath"}]
        lappend fields [list $capath {SSL CApath} entry]
        set fields [concat $fields {{ob_ssl_ca {SSL CA} entry} {ob_ssl_cert {SSL Cert} entry} {ob_ssl_key {SSL Key} entry}
            {ob_ssl_cipher {SSL Cipher} entry} {ob_tenant {Tenant Name} entry} {ob_cluster {Cluster Name} entry}
            {ob_query_timeout {Query Timeout (secs)} entry}}]
        set row 0
        foreach field $fields {lassign $field key label kind; option_row $frame [incr row] connection $key $label $kind}
        foreach {key label kind} [expr {$group eq "tpcc" ?
            {ob_user {OceanBase User} entry ob_pass {OceanBase User Password} password ob_dbase {TPROC-C OceanBase Database} entry} :
            {ob_tpch_user {OceanBase User} entry ob_tpch_pass {OceanBase User Password} password ob_tpch_dbase {TPROC-H OceanBase Database} entry}}] {
            if {$option eq "counter" && $kind eq "entry" && [string match *dbase $key]} {continue}
            option_row $frame [incr row] $group $key $label $kind
        }
        grid columnconfigure $frame 1 -weight 1
        # Match native MySQL: size the settings frame to its controls rather
        # than placing every dialog in a fixed-height scrolling canvas.
        set parent .oboptions.tabs.settings
        ttk::frame $parent.fields -padding 4
        pack $parent.fields -fill both -expand 1
        set frame $parent.fields
        set row 0
        foreach field [option_fields $group $option] {
            lassign $field key label kind
            set section $group
            if {$option eq "counter"} {
                set section counter
                if {$kind eq "boolean"} {set kind flag}
            }
            option_row $frame [incr row] $section $key $label $kind
        }
        if {$group eq "tpcc" && $option in {all drive}} {
            ttk::label $frame.poolhelp -text "Pool endpoints: config/connectpool/obcpool.xml" -wraplength 440
            grid $frame.poolhelp -row [incr row] -column 0 -columnspan 2 -sticky w -padx 5 -pady 5
        }
        grid columnconfigure $frame 1 -weight 1
        ttk::frame .oboptions.buttons
        ttk::button .oboptions.buttons.cancel -text Cancel -command {destroy .oboptions}
        ttk::button .oboptions.buttons.ok -text OK -command ::obopt::save_options
        pack .oboptions.buttons.cancel .oboptions.buttons.ok -side right -padx 5 -pady 5
        pack .oboptions.buttons -fill x
        update_option_states
        if {$option eq "drive" || $option eq "counter"} {.oboptions.tabs select .oboptions.tabs.settings}
        wm geometry .oboptions +50+50
    }


    proc save_options {} {
        global configoceanbase
        variable options
        variable options_context
        set updated [::oceanbaseconfig::normalize $configoceanbase]
        foreach entry [array names options] {
            lassign [split $entry ,] group key
            if {$group eq "counter"} {continue}
            set value $options($entry)
            if {$key in {ob_pass ob_tpch_pass}} {set value [quotemeta $value]}
            dict set updated $group $key $value
        }
        if {[catch {::oceanbaseconfig::validate $updated} message]} {
            tk_messageBox -parent .oboptions -icon error -message $message
            return
        }
        if {[catch {::oceanbasecommon::ssl_options $updated} message]} {
            tk_messageBox -parent .oboptions -icon error -message $message
            return
        }
        if {[info exists options_context] && [lindex $options_context 1] eq "counter"} {
            set interval $options(counter,tc_refresh_rate)
            if {![string is integer -strict $interval] || $interval < 1 || $interval >= 60} {
                tk_messageBox -parent .oboptions -icon error -message "Refresh rate must be more than 0 secs and less than 60 secs"
                return
            }
        }
        set counter_settings {}
        if {[info exists options_context] && [lindex $options_context 1] eq "counter"} {
            foreach key {tc_refresh_rate tc_log_to_temp tc_unique_log_name tc_log_timestamps} {
                set value $options(counter,$key)
                if {$key in {tc_unique_log_name tc_log_timestamps} && !$options(counter,tc_log_to_temp)} {set value 0}
                dict set counter_settings $key $value
            }
        }
        if {[catch {::oceanbaseconfig::save $updated $counter_settings} message]} {
            tk_messageBox -parent .oboptions -icon error -message "Cannot save OceanBase options: $message"
            return
        }
        set configoceanbase $updated
        if {[info exists options_context] && [lindex $options_context 1] eq "counter"} {
            global genericdict
            dict for {key value} $counter_settings {
                dict set genericdict transaction_counter $key $value
            }
        }
        destroy .oboptions
        if {[info exists options_context] && [lindex $options_context 1] eq "drive"} {
            if {[lindex $options_context 0] eq "tpcc"} {loadtpcc} else {loadtpch}
        }
    }

}

# Reuse the existing host CPU agent controls. Database metrics use the selected
# OceanBase workload's connection, including tenant routing and TLS settings.
proc metobopts {} {
    global cpu_only
    if {![info exists cpu_only]} {set cpu_only false}
    set ::obopt::metrics_cpu_only $cpu_only
    metgenopts
    wm title .metric {OceanBase Metrics Options}
    .metric.f1.h2 configure -text {OceanBase Metrics}
    ttk::label .metric.f1.ash -text {ASH uses the current OceanBase workload connection and credentials.} -wraplength 360
    grid .metric.f1.ash -row 1 -column 0 -columnspan 2 -sticky w -pady 5
    ttk::label .metric.f1.cpu_label -text {CPU Metrics Only :}
    ttk::checkbutton .metric.f1.cpu_only -variable ::obopt::metrics_cpu_only -onvalue true -offvalue false
    grid .metric.f1.cpu_label -row 2 -column 0 -sticky e
    grid .metric.f1.cpu_only -row 2 -column 1 -sticky w
    ttk::label .metric.f1.agent_label -text {The agent settings below apply to host CPU metrics.}
    grid .metric.f1.agent_label -row 3 -column 0 -columnspan 2 -sticky w -pady 5
    .metric.b5 configure -command [list ::obopt::accept_metrics_options [.metric.b5 cget -command]]
    .metric.f1.e3 configure -command [list ::obopt::accept_metrics_options [.metric.f1.e3 cget -command]]
    update idletasks
}

proc obopt::accept_metrics_options {agent_command} {
    set ::cpu_only $::obopt::metrics_cpu_only
    uplevel #0 $agent_command
}
