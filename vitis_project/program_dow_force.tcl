# Force-stop A53 then dow ELF. Assumes PL bit already programmed or not needed.
set script_dir [file dirname [file normalize [info script]]]
set ok_flag [file join $script_dir .program_jtag.ok]
catch {file delete -force $ok_flag}
set elf [file join $script_dir imgproc_baremetal Debug imgproc_baremetal.elf]
set bit [file join $script_dir zynq_imgproc_platform hw imgproc_top_ov5640.bit]
set psu [file join $script_dir zynq_imgproc_platform hw psu_init.tcl]

proc step {msg} {
    puts [format {%s %s} [clock format [clock seconds] -format {%H:%M:%S}] $msg]
    flush stdout
}
proc jtag_set_name {needle} {
    foreach line [split [string trim [targets]] \n] {
        if {[string match *$needle* $line]} {
            if {[regexp {^\s*(\d+)\s+} $line -> id]} {
                targets -set $id
                step "target $id <= $line"
                return 1
            }
        }
    }
    return 0
}

set ::HW_SERVER_URL "TCP:127.0.0.1:10245"
catch {disconnect}
after 2000
if {[info exists env(XSCT_HW_URL)] && $env(XSCT_HW_URL) ne ""} {
    connect -url $env(XSCT_HW_URL)
} else {
    connect -url $::HW_SERVER_URL
}
step "INFO: targets:\n[targets]"

# Prefer clean PSU path if available; else skip to A53 stop+dow
if {[jtag_set_name "PSU"]} {
    configparams force-mem-accesses 1
    source $psu
    step "INFO: psu_init..."
    if {[catch {psu_init} err]} { step "WARN: psu_init: $err" } else { step "INFO: psu_init done" }
    catch {psu_ps_pl_isolation_removal}
    catch {psu_ps_pl_reset_config}
    configparams force-mem-accesses 0
    if {[jtag_set_name "PL"]} {
        step "INFO: fpga $bit"
        if {[catch {fpga -file $bit} e]} { step "WARN: fpga: $e" } else { step "INFO: fpga OK" }
    }
}

if {![jtag_set_name "Cortex-A53 #0"]} {
    puts "ERROR: A53 not found"
    exit 1
}

# Hard stop sequence for "Running" / stuck cores
catch {stop -timeout 5000}
after 300
catch {mwr -force 0xffff0000 0x14000000}
after 100
catch {rst -processor -clear-registers}
after 3000
catch {stop -timeout 20000}
after 500
catch {mwr -force 0xffff0000 0x14000000}

configparams force-mem-accesses 1
if {[catch {dow -clear $elf} err]} {
    step "WARN: dow retry: $err"
    catch {stop -timeout 20000}
    catch {rst -processor -clear-registers}
    after 3000
    catch {stop -timeout 20000}
    if {[catch {dow -clear $elf} err2]} {
        puts "ERROR: dow: $err2"
        exit 1
    }
}
configparams force-mem-accesses 0
step "INFO: dow OK"
con
set f [open $ok_flag w]
puts $f ok
close $f
step "OK program force-dow"
exit 0
