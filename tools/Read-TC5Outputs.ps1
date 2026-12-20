# Run after starting TC5 with TCP outputs enabled. No COM port access.
param([ValidateRange(1,600)][int]$Seconds=60)
$ErrorActionPreference = 'Stop'
$client = [Net.Sockets.TcpClient]::new()
try {
    $client.Connect('127.0.0.1',8000)
    $stream = $client.GetStream()
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $buffer = [byte[]]::new(4096)
    $pending = ''
    $shots = @(0,0)
    $ammo = @(-1,-1)
    $spent = @(0,0)
    $tc5 = $false
    while ($timer.Elapsed.TotalSeconds -lt $Seconds) {
        if (-not $client.Client.Poll(100000,[Net.Sockets.SelectMode]::SelectRead)) { continue }
        $count = $stream.Read($buffer,0,$buffer.Length)
        if (!$count) { break }
        $pending += [Text.Encoding]::ASCII.GetString($buffer,0,$count)
        if ($pending.Length -gt 8192) { throw 'Unexpected output format.' }
        $lines = $pending.Split([char]13)
        $pending = $lines[-1]
        for ($i=0; $i -lt $lines.Count-1; $i++) {
            $line = $lines[$i].Trim()
            if ($line -eq 'mame_start = tc5') { $tc5 = $true; Write-Output 'Connected to TC5.'; continue }
            if (!$tc5 -or $line -notmatch '^P([12])_(CtmRecoil|Ammo|Reload) = ([0-9]{1,4})$') { continue }
            $player = [int]$Matches[1] - 1
            $value = [int]$Matches[3]
            if ($Matches[2] -eq 'CtmRecoil' -and $value -eq 1) { $shots[$player]++ }
            if ($Matches[2] -eq 'Ammo') {
                if ($ammo[$player] -eq $value + 1) { $spent[$player]++ }
                $ammo[$player] = $value
            }
            '{0,6} ms  {1}' -f $timer.ElapsedMilliseconds,$line
        }
    }
    if (!$tc5) { throw 'No TC5 start message. Check the TCP setting and Logs\latest-run.log.' }
    foreach ($p in 0,1) {
        if ($ammo[$p] -ge 0) { 'P{0}   Single-round ammo drops = {1}   Recoil pulses = {2}' -f ($p+1),$spent[$p],$shots[$p] }
    }
} finally { $client.Dispose() }
