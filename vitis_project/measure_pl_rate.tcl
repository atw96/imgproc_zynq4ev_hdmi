# N6: 5s PL register rate — raw_pixel_cnt vs eth_tx_frame_cnt (no bitstream rebuild)
# Usage: xsct measure_pl_rate.tcl
catch {disconnect}
after 500
if {[info exists env(XSCT_HW_URL)]} { connect -url $env(XSCT_HW_URL) } else { connect }
foreach line [split [targets] \n] {
  if {[string match *"Cortex-A53 #0"* $line]} {
    regexp {^\s*(\d+)} $line -> id
    targets -set $id
    break
  }
}
configparams force-mem-accesses 1

proc rd {off} {
  return [mrd -value -force [format 0xA000%04X $off]]
}

set t0 [clock milliseconds]
set eth0 [rd 0x204]
set raw0 [rd 0x210]
set clahe0 [rd 0x214]
puts [format "T0 eth=0x%08X raw=%u clahe=%u" $eth0 $raw0 $clahe0]

after 5000

set t1 [clock milliseconds]
set eth1 [rd 0x204]
set raw1 [rd 0x210]
set clahe1 [rd 0x214]
set dt_ms [expr {$t1 - $t0}]
set dt [expr {$dt_ms / 1000.0}]

set eth_frm0 [expr {$eth0 & 0xFFFF}]
set eth_frm1 [expr {$eth1 & 0xFFFF}]
set d_eth [expr {($eth_frm1 - $eth_frm0) & 0xFFFF}]
set d_raw [expr {($raw1 - $raw0) & 0xFFFFFFFF}]
set d_clahe [expr {($clahe1 - $clahe0) & 0xFFFFFFFF}]

set raw_rate [expr {$d_raw / $dt}]
set eth_pix_equiv [expr {$d_eth * 1920.0 * 1080.0 / $dt}]
set ratio [expr {$eth_pix_equiv > 0 ? ($raw_rate / $eth_pix_equiv) : -1}]

puts [format "T1 eth=0x%08X raw=%u clahe=%u dt_ms=%d" $eth1 $raw1 $clahe1 $dt_ms]
puts [format "N6 d_eth_frames=%u d_raw=%u d_clahe=%u" $d_eth $d_raw $d_clahe]
puts [format "N6 raw_rate=%.0f px/s eth_equiv=%.0f px/s ratio_raw_over_eth=%.2f" \
      $raw_rate $eth_pix_equiv $ratio]

configparams force-mem-accesses 0
disconnect
exit 0
