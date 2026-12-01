# Read or set the PCF8563 calendar through the FPGA UART.
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidatePattern('^COM[0-9]+$')]
    [string]$Port,
    [switch]$ReadOnly
)

$ErrorActionPreference = 'Stop'

# BCD puts the decimal tens digit in the high nibble and units in the low nibble.
function ConvertTo-Bcd([int]$Value) {
    return [byte]((([int][Math]::Floor($Value / 10)) -shl 4) -bor ($Value % 10))
}

function ConvertFrom-Bcd([int]$Value) {
    return (($Value -shr 4) * 10) + ($Value -band 15)
}

$serial = [System.IO.Ports.SerialPort]::new($Port, 115200, 'None', 8, 'One')
$serial.ReadTimeout = 2500
$serial.WriteTimeout = 1000

try {
    $serial.Open()
    $serial.DiscardInBuffer()
    if ($ReadOnly) {
        $serial.Write([byte[]]@(0xA6), 0, 1)
    } else {
        # Start the write near a whole second so the RTC and PC begin in phase.
        $nextSecond = (Get-Date).AddSeconds(1)
        $nextSecond = $nextSecond.AddTicks(-($nextSecond.Ticks % [TimeSpan]::TicksPerSecond))
        while ((Get-Date) -lt $nextSecond) {
            Start-Sleep -Milliseconds 2
        }
        $sent = Get-Date
        if ($sent.Year -lt 2000 -or $sent.Year -gt 2099) {
            throw 'This sync script supports PC dates from 2000 through 2099.'
        }
        # Match the RTC register order, from seconds to the two-digit year.
        # DayOfWeek is binary with Sunday as zero. The other fields are BCD.
        [byte[]]$calendar = @(
            (ConvertTo-Bcd $sent.Second), (ConvertTo-Bcd $sent.Minute),
            (ConvertTo-Bcd $sent.Hour), (ConvertTo-Bcd $sent.Day),
            [byte]$sent.DayOfWeek, (ConvertTo-Bcd $sent.Month),
            (ConvertTo-Bcd ($sent.Year - 2000))
        )
        # The FPGA checks the XOR of the seven calendar bytes before writing.
        [byte]$checksum = 0
        foreach ($value in $calendar) {
            $checksum = $checksum -bxor $value
        }
        [byte[]]$message = @(0xA5) + $calendar + @($checksum)
        $serial.Write($message, 0, $message.Length)
    }

    $status = $serial.ReadByte()
    if ($status -eq 0x15) {
        throw 'The FPGA rejected the request or the RTC did not return a valid calendar.'
    }
    if ($status -ne 0x5A) {
        throw ('Unexpected RTC reply 0x{0:X2}.' -f $status)
    }

    # After the success byte, read the same seven registers back. DateTime
    # validates the date, and the weekday check catches inconsistent RTC data.
    $result = for ($index = 0; $index -lt 7; $index++) { $serial.ReadByte() }
    $rtcTime = [datetime]::new(
        (2000 + (ConvertFrom-Bcd $result[6])), (ConvertFrom-Bcd $result[5]),
        (ConvertFrom-Bcd $result[3]), (ConvertFrom-Bcd $result[2]),
        (ConvertFrom-Bcd $result[1]), (ConvertFrom-Bcd $result[0])
    )
    if ([int]$rtcTime.DayOfWeek -ne $result[4]) {
        throw 'RTC readback returned an inconsistent weekday.'
    }
    if (-not $ReadOnly -and [Math]::Abs(($rtcTime - $sent).TotalSeconds) -gt 2) {
        throw ('RTC readback differs from the PC time. RTC {0:yyyy-MM-dd HH:mm:ss}; PC {1:yyyy-MM-dd HH:mm:ss}.' -f $rtcTime, $sent)
    }

    Write-Output ('RTC {0:yyyy-MM-dd HH:mm:ss} ({1})' -f $rtcTime, $Port)
} finally {
    # Release the COM port even if a read times out or validation fails.
    $serial.Dispose()
}
