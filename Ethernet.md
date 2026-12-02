# Gigabit Ethernet on ACG525-V2

The normal build enables the RTL8211F on J2. The FPGA answers ARP for its static IPv4 address and echoes UDP datagrams addressed to its UDP port. It accepts a full-duplex 1 Gb/s negotiated link and IPv4 UDP payloads up to 1,472 bytes. The endpoint holds one packet at a time, so allow each reply to arrive before sending another request.

| Setting | Default |
| --- | --- |
| IPv4 address | `192.168.0.2` |
| UDP port | `5000` |
| Locally administered MAC | `02:00:00:05:25:02` |

Override the `ethernet_demo` parameters to give another board a unique address. [Board top module](top.v)

## Test UDP echo

1. Build with `$bitstream = .\build.ps1` and load it into SRAM using the [programming guide](programming.md#build-and-program-from-powershell).
2. Connect J2 to a gigabit switch or directly to a gigabit PC NIC. On the test interface, use an unused address on the same subnet, such as `192.168.0.10/24`. A directly connected test NIC can leave its gateway blank.
3. Run this PowerShell snippet. It sends one datagram and checks the returned bytes.

```powershell
$udp = [System.Net.Sockets.UdpClient]::new()
$udp.Client.ReceiveTimeout = 2000
try {
    $udp.Connect('192.168.0.2', 5000)
    $sent = [Text.Encoding]::ASCII.GetBytes('ACG525-V2 UDP echo')
    [void]$udp.Send($sent, $sent.Length)
    $peer = [System.Net.IPEndPoint]::new([System.Net.IPAddress]::Any, 0)
    $received = $udp.Receive([ref]$peer)
    if ([BitConverter]::ToString($sent) -ne [BitConverter]::ToString($received)) {
        throw 'UDP echo payload mismatch'
    }
    "UDP echo passed from $peer"
} finally {
    $udp.Dispose()
}
```

## Read link status

On the board's existing 115200 baud, 8N1 serial link, send a single byte `0xA9`. The reply has upper nibble `0xB`. Bits 3:2 report speed (`00` for 10, `01` for 100, `10` for 1,000 Mb/s). Bit 1 is full duplex and bit 0 is link up.

| UART reply | Meaning |
| --- | --- |
| `0xBB` | 1 Gb/s, full duplex, link up |
| `0xB7` | 100 Mb/s, full duplex, link up |
| `0xB3` | 10 Mb/s, full duplex, link up |
| `0xB0` | PHY responded, link down |
| `0xBF` | PHY did not acknowledge MDIO |

The SRAM build returned `0xB0` on the EVM. Simulation covered RGMII ARP and UDP replies, malformed-frame rejection, and link recovery. The on-board UDP test needs a live gigabit link.

## Hardware mapping

All listed signals use LVCMOS25 on FPGA bank 7. The carrier pulls both RXDLY and TXDLY high, so the PHY supplies both RGMII delays. The FPGA uses the PHY's 125 MHz RXC for the packet engine and forwards an edge-aligned TXC through an output DDR cell. Clause 22 MDIO uses the RTL8211F broadcast address on the dedicated PHY bus and enables the packet engine when the link is up at 1 Gb/s full duplex.

| PHY signal | UG324 ball |
| --- | --- |
| RXC, RX_CTL | L5, E1 |
| RXD[3:0] | F5, F6, G1, G3 |
| TXC, TX_CTL | C1, C2 |
| TXD[3:0] | F1, F2, D1, D2 |
| nRESET, MDC, MDIO | G6, D3, E4 |

References include carrier sheets 1–2, core sheets 3–4, and the RTL8211F datasheet sections 6.5, 6.6, 7.4, 8.3.18, and 10.5. [RTL8211F datasheet](https://www.wch.cn/uploads/file/20210908/1631089341753290.pdf) [Pin constraints](acg525_v2.cst) [Timing constraints](acg525_v2.sdc)
