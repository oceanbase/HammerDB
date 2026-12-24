puts "SETTING CONFIGURATION"
dbset db ob
dbset bm TPC-C

diset connection ob_host 127.0.0.1
diset connection ob_port 2881
diset connection ob_tenant hammerdb
diset connection ob_cluster {}

diset tpcc ob_count_ware 1
diset tpcc ob_num_vu 1
diset tpcc ob_distributed_schema false
diset tpcc ob_user root
diset tpcc ob_pass {}
diset tpcc ob_dbase tpcc

puts "SCHEMA BUILD STARTED"
buildschema
puts "SCHEMA BUILD COMPLETED"
