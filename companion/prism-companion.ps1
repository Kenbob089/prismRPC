# Prism Companion: shows the presence saved by the Prism app on your Discord profile.
# Needs Windows PowerShell (built in) and the Discord desktop app. Keep the window open.
param(
    [string]$Bridge = "https://prism-bridge.kenbob.workers.dev",
    [string]$Key = "",
    [int]$Interval = 15
)

$ErrorActionPreference = "Stop"
$ClientId = "1585052465496195116"
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

# The key is remembered after the first run.
$keyFile = Join-Path ([Environment]::GetFolderPath("ApplicationData")) "prism-companion.key"
if (-not $Key -and (Test-Path $keyFile)) { $Key = (Get-Content $keyFile -Raw).Trim() }
if (-not $Key) { $Key = (Read-Host "Paste your COMPANION_KEY").Trim() }
Set-Content -Path $keyFile -Value $Key

function Read-Exact($pipe, [int]$count) {
    $buffer = New-Object byte[] $count
    $offset = 0
    while ($offset -lt $count) {
        $read = $pipe.Read($buffer, $offset, $count - $offset)
        if ($read -le 0) { throw "Discord closed the connection." }
        $offset += $read
    }
    return ,$buffer
}

function Send-Frame($pipe, [int]$op, $body) {
    $data = [Text.Encoding]::UTF8.GetBytes(($body | ConvertTo-Json -Depth 8 -Compress))
    $frame = New-Object IO.MemoryStream
    $frame.Write([BitConverter]::GetBytes($op), 0, 4)
    $frame.Write([BitConverter]::GetBytes([int]$data.Length), 0, 4)
    $frame.Write($data, 0, $data.Length)
    $bytes = $frame.ToArray()
    $pipe.Write($bytes, 0, $bytes.Length)
    $pipe.Flush()
}

function Receive-Frame($pipe) {
    $header = Read-Exact $pipe 8
    $op = [BitConverter]::ToInt32($header, 0)
    $length = [BitConverter]::ToInt32($header, 4)
    $body = $null
    if ($length -gt 0) { $body = [Text.Encoding]::UTF8.GetString((Read-Exact $pipe $length)) | ConvertFrom-Json }
    if ($op -eq 2) { throw "Discord refused the connection: $($body.message)" }
    return @{ op = $op; body = $body }
}

function Connect-Discord {
    foreach ($i in 0..9) {
        $pipe = New-Object IO.Pipes.NamedPipeClientStream(".", "discord-ipc-$i", [IO.Pipes.PipeDirection]::InOut)
        try { $pipe.Connect(500) } catch { $pipe.Dispose(); continue }
        Send-Frame $pipe 0 @{ v = 1; client_id = $ClientId }
        $null = Receive-Frame $pipe
        return $pipe
    }
    throw "Discord desktop is not running."
}

function ConvertTo-Activity($p) {
    $types = @{ Playing = 0; Listening = 2; Watching = 3; Competing = 5 }
    $activity = @{ name = "$($p.title)"; type = $types["$($p.activityType)"] }
    # Discord rejects text shorter than 2 characters.
    if ("$($p.details)".Length -ge 2) { $activity.details = "$($p.details)" }
    if ("$($p.state)".Length -ge 2) { $activity.state = "$($p.state)" }

    $times = @{}
    if ($p.startTimestamp) { $times.start = [long]$p.startTimestamp * 1000 }
    if ($p.endTimestamp) { $times.end = [long]$p.endTimestamp * 1000 }
    if ($times.Count) { $activity.timestamps = $times }

    $assets = @{}
    if ($p.largeImage) { $assets.large_image = "$($p.largeImage)" }
    if ("$($p.largeImageText)".Length -ge 2) { $assets.large_text = "$($p.largeImageText)" }
    if ($p.smallImage) { $assets.small_image = "$($p.smallImage)" }
    if ("$($p.smallImageText)".Length -ge 2) { $assets.small_text = "$($p.smallImageText)" }
    if ($assets.Count) { $activity.assets = $assets }

    if ($p.partyCurrent -and $p.partyMax) {
        $activity.party = @{ id = "prism-party"; size = @([int]$p.partyCurrent, [int]$p.partyMax) }
    }
    $buttons = @($p.buttons | Where-Object { $_ } | ForEach-Object { @{ label = "$($_.label)"; url = "$($_.url)" } })
    if ($buttons.Count) { $activity.buttons = $buttons }
    return $activity
}

# "Clear presence" in the app saves this idle record.
function Test-Idle($p) {
    return ($p.title -eq "Prism" -and $p.state -eq "Idle" -and -not $p.details -and -not $p.largeImage -and -not $p.startTimestamp)
}

function Set-Activity($pipe, $activity) {
    $arguments = @{ pid = $PID }
    if ($activity) { $arguments.activity = $activity }
    $nonce = [guid]::NewGuid().ToString()
    Send-Frame $pipe 1 @{ cmd = "SET_ACTIVITY"; args = $arguments; nonce = $nonce }
    do { $reply = Receive-Frame $pipe } until ($reply.body.nonce -eq $nonce)
    return $reply.body
}

$pipe = $null
$lastSent = ""
Write-Host "Prism Companion is running. Close this window to stop."

while ($true) {
    try {
        if (-not $pipe) {
            $pipe = Connect-Discord
            $lastSent = ""
            Write-Host "Connected to Discord."
        } else {
            # Notices a restarted Discord even when nothing has changed.
            Send-Frame $pipe 3 @{}
            $null = Receive-Frame $pipe
        }

        $p = Invoke-RestMethod -Uri "$Bridge/presence/companion" -Headers @{ Authorization = "Bearer $Key" } -TimeoutSec 15

        if ("$($p.updatedAt)" -ne $lastSent) {
            if (Test-Idle $p) {
                $null = Set-Activity $pipe $null
                Write-Host "Presence cleared."
            } else {
                $activity = ConvertTo-Activity $p
                $reply = Set-Activity $pipe $activity
                if ($reply.evt -eq "ERROR") {
                    Write-Host "Discord rejected it ($($reply.data.message)). Retrying without the custom name."
                    $activity.Remove("name")
                    $reply = Set-Activity $pipe $activity
                }
                if ($reply.evt -eq "ERROR") {
                    Write-Host "Discord rejected the presence: $($reply.data.message)"
                } else {
                    Write-Host "Now showing: $($p.title) (Discord name: $($reply.data.name))"
                }
            }
            $lastSent = "$($p.updatedAt)"
        }
    } catch {
        $status = 0
        if ($_.Exception.Response) { $status = [int]$_.Exception.Response.StatusCode }
        if ($status -eq 401) {
            Write-Host "The key was not accepted. Check COMPANION_KEY, then run again."
            Remove-Item $keyFile -ErrorAction SilentlyContinue
            break
        } elseif ($status -eq 404) {
            Write-Host "Nothing saved yet. Tap Sync Presence in Prism."
        } else {
            Write-Host "Waiting: $($_.Exception.Message)"
            if ($pipe) { $pipe.Dispose(); $pipe = $null }
        }
    }
    Start-Sleep -Seconds $Interval
}
