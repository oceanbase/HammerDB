import os
tmpdir = os.environ["TMP"]

print("SETTING CONFIGURATION")
dbset('db', 'ob')
dbset('bm', 'TPC-C')

diset('connection', 'ob_host', '127.0.0.1')
diset('connection', 'ob_port', '2881')
diset('connection', 'ob_tenant', 'hammerdb')
diset('connection', 'ob_cluster', '{}')

diset('tpcc', 'ob_count_ware', '1')
diset('tpcc', 'ob_user', 'root')
diset('tpcc', 'ob_pass', '{}')
diset('tpcc', 'ob_dbase', 'tpcc')
diset('tpcc', 'ob_driver', 'timed')
diset('tpcc', 'ob_raiseerror', 'true')
diset('tpcc', 'ob_rampup', '0')
diset('tpcc', 'ob_duration', '1')
diset('tpcc', 'ob_allwarehouse', 'true')
diset('tpcc', 'ob_timeprofile', 'true')

loadscript()
print("TEST STARTED")
vuset('vu', '2')
vucreate()
tcstart()
tcstatus()
jobid = tclpy.eval('vurun')
vudestroy()
tcstop()
print("TEST COMPLETE")
with open(os.path.join(tmpdir, "ob_tprocc"), "w") as output:
    output.write(jobid)
exit()
