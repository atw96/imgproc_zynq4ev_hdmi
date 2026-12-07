from pathlib import Path
import re

p = Path(__file__).resolve().parent / "imgproc_baremetal/src/eth_stream.c"
t = p.read_text(encoding="utf-8")
t = re.sub(
    r"/\* Motorcomm.*?\*/\n#define ETH_DST_IP_STR\s+\"10\.0\.0\.100\"\n#define ETH_PC_MAC.*?\n",
    '/* Motorcomm direct: subnet broadcast avoids ARP timing */\n#define ETH_DST_IP_STR   "10.0.0.255"\n',
    t,
    count=1,
    flags=re.S,
)
t = re.sub(r"\nstatic void eth_arp_static_pc\(void\)\n\{.*?\n\}\n", "\n", t, flags=re.S)
t = t.replace("\teth_arp_static_pc();\n", "")
p.write_text(t, encoding="utf-8")
print("patched", p)
