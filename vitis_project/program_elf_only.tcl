# Minimal: connect 11000, stop A53 hard, dow ELF only (PL already programmed).
# Hot-safe: if A53 Running/Suspended, rst -system once before halt/dow
# (same prefix policy as program_jtag.tcl; never rst -processor before fpga).
set script_dir [file dirname [file normalize [info script]]]
set ok_flag [file join $script_dir .program_jtag.ok]
catch {file delete -force $ok_flag}
set elf [file join $script_dir imgproc_baremetal Debug imgproc_baremetal.elf]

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

catch {disconnect}
after 1500
connect -url TCP:127.0.0.1:12000
step "INFO: targets:\n[targets]"

set need_sysrst 0
foreach line [split [string trim [targets]] \n] {
    if {[string match "*Cortex-A53 #0*" $line]} {
        if {[string match "*Running*" $line] ||
            [string match "*Suspended*" $line]} {
            set need_sysrst 1
            break
        }
    }
}
if {$need_sysrst} {
    step "INFO: elf-only: A53 Running/Suspended -> rst -system"
    if {[jtag_set_name "PSU"] || [jtag_set_name "PS TAP"]} {
        catch {mwr -force 0xffff0000 0x14000000}
        catch {rst -system}
        after 3000
    }
}

if {![jtag_set_name "Cortex-A53 #0"]} {
    puts "ERROR: A53 not found"
    exit 1
}
catch {stop -timeout 5000}
after 200
catch {mwr -force 0xffff0000 0x14000000}
catch {rst -processor -clear-registers}
after 2500
catch {stop -timeout 15000}
after 500
catch {mwr -force 0xffff0000 0x14000000}
configparams force-mem-accesses 1
if {[catch {dow -clear $elf} err]} {
    step "WARN: $err"
    catch {stop -timeout 15000}
    after 1000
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
step "OK elf-only"
exit 0
