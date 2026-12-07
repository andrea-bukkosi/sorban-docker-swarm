[CmdletBinding()]
param(
    [string]$BaseUrl = 'http://localhost:8080',
    [string]$PublicUrl
)

$ErrorActionPreference = 'Stop'
$BaseUrl = $BaseUrl.TrimEnd('/')

function Invoke-Docker {
    & docker @args
    if ($LASTEXITCODE -ne 0) { throw "Docker parancs sikertelen (exit: $LASTEXITCODE)." }
}

function Wait-Until($description, [scriptblock]$condition) {
    $deadline = (Get-Date).AddSeconds(180)
    do {
        if (& $condition) { return }
        Start-Sleep -Seconds 3
    } while ((Get-Date) -lt $deadline)
    throw "Időtúllépés: $description"
}

function Get-HealthyContainers($service) {
    $ids = @(Invoke-Docker ps -q --filter "label=com.docker.swarm.service.name=$service")
    foreach ($id in $ids) {
        $health = & docker inspect --format '{{.State.Health.Status}}' $id 2>$null
        if ($LASTEXITCODE -eq 0 -and $health -eq 'healthy') { $id }
    }
}

function Get-Tasks {
    (Invoke-RestMethod "$BaseUrl/api/tasks" -TimeoutSec 10).tasks
}

Write-Output ("UTC: " + [datetime]::UtcNow.ToString('u'))
Wait-Until 'feladatlista elérhető' {
    try {
        $null = Invoke-RestMethod "$BaseUrl/api/tasks" -TimeoutSec 5
        $true
    } catch { $false }
}
$title = 'Swarm teszt ' + [Guid]::NewGuid().ToString('N').Substring(0, 8)
$body = @{ title = $title } | ConvertTo-Json -Compress
$task = Invoke-RestMethod "$BaseUrl/api/tasks" -Method Post -ContentType 'application/json' -Body $body -TimeoutSec 10
if (-not (Get-Tasks | Where-Object { $_.id -eq $task.id -and $_.title -eq $title })) {
    throw 'A létrehozott feladat nem olvasható vissza.'
}
Write-Output "PASS API létrehozás és visszaolvasás: id=$($task.id), title=$title"

Wait-Until 'két egészséges API-konténer' { @(Get-HealthyContainers sorban_api).Count -eq 2 }
Invoke-Docker service scale --detach=true sorban_api=3
Wait-Until 'három egészséges API-konténer' { @(Get-HealthyContainers sorban_api).Count -eq 3 }
Write-Output 'PASS skálázás: 2 → 3 egészséges API-konténer'
Invoke-Docker stack services sorban

$before = @(Get-HealthyContainers sorban_api)
$old = $before[0]
Invoke-Docker stop --time 2 $old
Wait-Until 'API-konténer pótlása' {
    $current = @(Get-HealthyContainers sorban_api)
    $current.Count -eq 3 -and $old -notin $current -and
        @($current | Where-Object { $_ -notin $before }).Count -eq 1
}
$replacement = Get-HealthyContainers sorban_api | Where-Object { $_ -notin $before }
Write-Output "PASS API-konténer pótlása: $old → $replacement"
Invoke-Docker service ps --no-trunc sorban_api

Wait-Until 'egészséges adatbázis' { @(Get-HealthyContainers sorban_db).Count -eq 1 }
$oldDb = @(Get-HealthyContainers sorban_db)[0]
Invoke-Docker service update --detach=true --force sorban_db
Wait-Until 'új adatbázis-konténer és megőrzött adat' {
    $currentDb = @(Get-HealthyContainers sorban_db)
    if ($currentDb.Count -ne 1 -or $currentDb[0] -eq $oldDb) { return $false }
    try {
        [bool](Get-Tasks | Where-Object { $_.id -eq $task.id -and $_.title -eq $title })
    } catch { $false }
}
$newDb = Get-HealthyContainers sorban_db
Write-Output "PASS perzisztencia: DB $oldDb → $newDb, feladat id=$($task.id) megmaradt"
Invoke-Docker stack ps sorban

if ($PublicUrl) {
    $external = Invoke-RestMethod "$($PublicUrl.TrimEnd('/'))/api/tasks" -TimeoutSec 15
    if (-not ($external.tasks | Where-Object { $_.id -eq $task.id -and $_.title -eq $title })) {
        throw 'A nyilvános címen nem látható a tesztfeladat.'
    }
    Write-Output "PASS nyilvános HTTP-ellenőrzés: $PublicUrl"
}
