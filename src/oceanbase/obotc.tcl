# OceanBase transaction and query counters use the selected workload's tenant.
proc tcount_ob {bm interval masterthread} {
    global tc_threadID configoceanbase
    if {$bm eq "TPC-C"} {
        setlocaltpccvars [oceanbaseconfig::workload $configoceanbase tpcc]
        set credentials [list $ob_user $ob_pass]
    } else {
        setlocaltpchvars [oceanbaseconfig::workload $configoceanbase tpch]
        set credentials [list $ob_tpch_user $ob_tpch_pass]
    }
    set tc_threadID [thread::create {
        proc read_more {MASTER host port ssl_options user password interval bm query_timeout} {
            set counter_reads 0
            set old 0
            set iconflag 0
            if {$interval <= 0} {set interval 10}
            set gcol "#0066CC"
            set tcdata {}
            set timedata {}
            set mplier [expr {($bm eq "TPC-C" ? 60.0 : 3600.0) / $interval}]
            if {[catch {
                package require tcountcommon
                namespace import tcountcommon::*
                package require oceanbasecommon
                oceanbasecommon::load_client
                oceanbasecommon::configure $query_timeout
                set handle [oceanbasecommon::connect $host $port $ssl_options $user $password]
                obmysql::autocommit $handle 1
            } message]} {
                tsv::set application tc_errmsg $message
                thread::send $MASTER show_tc_errmsg
                thread::release
                return
            }
            while {![tsv::get application timeout]} {
                if {[catch {
                    if {$bm eq "TPC-C"} {
                        set new [oceanbasecommon::transaction_count $handle]
                    } else {
                        set sql {SELECT SUM(VALUE) FROM oceanbase.GV$SYSSTAT WHERE NAME = 'sql select count'}
                        set new [lindex [obmysql::sel $handle $sql -list] 0 0]
                        if {![string is entier -strict $new]} {error "OceanBase SQL select counter unavailable"}
                        # Exclude this counter's own SELECT requests.
                        incr counter_reads
                        incr new -$counter_reads
                    }
                } message]} {
                    tsv::set application tc_errmsg $message
                    thread::send $MASTER show_tc_errmsg
                    break
                }
                set tstamp [ clock format [ clock seconds ] -format %H:%M:%S ]
                set tcsize [ llength $tcdata ]
                if { $tcsize eq 0 } {
                    set newtick 1
                    lappend tcdata $newtick 0
                    lappend timedata $newtick $tstamp
                    if { [ catch {thread::send -async $MASTER {::showLCD 0 }}] } { break }
                } else {
                    if { $tcsize >= 40 } {
                        set tcdata [ downshift $tcdata ]
                        set timedata [ downshift $timedata ]
                        set newtick 20
                    } else {
                        set newtick [ expr {$tcsize / 2 + 1} ]
                        if { $newtick eq 2 } {
                            set tcdata [ lreplace $tcdata 0 1 1 [expr {round(abs($new - $old) * $mplier)}] ]
                        }
                    }
                    lappend tcdata $newtick [expr {round(abs($new - $old) * $mplier)}]
                    lappend timedata $newtick $tstamp
                    if { ![ isdiff $tcdata ] } {
                        set tcdata [ lreplace $tcdata 1 1 0 ]
                    }
                    set transval [expr {round(abs($new - $old) * $mplier)}]
                    if {[catch {thread::send -async $MASTER [list ::showLCD $transval]}]} {break}
                }
                if { $tcsize >= 2 } {
                    if { $iconflag eq 0 } {
                        if { [ catch [ subst {thread::send -async $MASTER { .ed_mainFrame.tc.g delete "all" }} ] ] } { break }
                        set iconflag 1
                    }
                    if { [ zeroes $tcdata ] eq 0 } {
                        # Keep a baseline through idle periods. Clearing the
                        # samples loses the first activity burst after idle.
                        set tcdata [list 1 0]
                        set timedata [list 1 $tstamp]
                        if { [ catch {thread::send -async $MASTER { tce destroy }}]} { break }
                    } else {
                        if { [ catch [ subst {thread::send -async $MASTER { tce data d1 -colour $gcol -points 0 -lines 1 -coords {$tcdata} -time {$timedata} }} ] ] } { break }
                    }
                }
                set old $new
                set pauseval $interval
                for {set pausecount $pauseval} {$pausecount > 0} {incr pausecount -1} {
                    if { [ tsv::get application timeout ] } { break } else { after 1000 }
                }
            }
            catch {obmysqlclose $handle}
            # The CLI may already have exited after tcstop. Always release the worker.
            catch {thread::send -async $MASTER post_kill_transcount_cleanup}
            thread::release
        }
        thread::wait
    }]
    thread::send $tc_threadID [list set ::auto_path $::auto_path]
    thread::send $tc_threadID [list ::tcl::tm::path add {*}[::tcl::tm::path list]]
    thread::send -async $tc_threadID [list read_more $masterthread $ob_host $ob_port $ob_ssl_options \
        {*}$credentials $interval $bm $ob_query_timeout]
}
