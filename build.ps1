# Build in a temporary directory. Supplying the vendor's clock adapter enables DDR3.
[CmdletBinding()]
param([string]$Ddr3PllAdapter)

$ErrorActionPreference = 'Stop'
$gowin = (Get-Command gw_sh.exe -CommandType Application).Source
$ide = Split-Path (Split-Path $gowin -Parent) -Parent
$pllInit = Join-Path $ide 'ipcore/PLL_ADV/data/PLLA/pll_init.v'
if (-not (Test-Path -LiteralPath $pllInit -PathType Leaf)) {
    throw "Gowin PLL startup source not found at $pllInit"
}
$adapter = if ($Ddr3PllAdapter) {
    if (-not (Test-Path -LiteralPath $Ddr3PllAdapter -PathType Leaf)) {
        throw "Gowin DDR3 PLL adapter not found at $Ddr3PllAdapter"
    }
    (Resolve-Path -LiteralPath $Ddr3PllAdapter).Path
} else {
    ''
}
$build = Join-Path ([System.IO.Path]::GetTempPath()) ("acg525-" + [guid]::NewGuid())
New-Item -ItemType Directory -Path $build | Out-Null

$oldPllInit = $env:ACG525_PLL_INIT_SOURCE
$oldAdapter = $env:ACG525_DDR3_ADAPTER
$env:ACG525_PLL_INIT_SOURCE = $pllInit
$env:ACG525_DDR3_ADAPTER = $adapter
Push-Location $build
try {
    # Send tool output to the host so the script result is just the bitstream path.
    & $gowin (Join-Path $PSScriptRoot 'build.tcl') | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "Gowin build failed in $build" }
} finally {
    Pop-Location
    $env:ACG525_PLL_INIT_SOURCE = $oldPllInit
    $env:ACG525_DDR3_ADAPTER = $oldAdapter
}
(Get-Item -LiteralPath (Join-Path $build 'acg525/impl/pnr/acg525_clock.fs')).FullName
