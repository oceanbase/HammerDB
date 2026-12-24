set tmpdir $::env(TMP)

puts "SETTING CONFIGURATION"
dbset db ob
dbset bm TPC-H

diset connection ob_host 127.0.0.1
diset connection ob_port 2881
diset connection ob_tenant hammerdb
diset connection ob_cluster {}
diset connection ob_query_timeout 600

diset tpch ob_scale_fact 1
diset tpch ob_tpch_user root
diset tpch ob_tpch_pass {}
diset tpch ob_tpch_dbase tpch
diset tpch ob_total_querysets 1
diset tpch ob_raise_query_error true
diset tpch ob_refresh_on false
diset tpch ob_cloud_query false

loadscript
puts "TEST STARTED"
vuset vu 1
vucreate
set jobid [vurun]
vudestroy
puts "TEST COMPLETE"
set of [open [file join $tmpdir ob_tproch] w]
puts $of $jobid
close $of
