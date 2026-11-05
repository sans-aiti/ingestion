param(
    [Parameter(Mandatory)]
    [ValidatePattern('^\d{4}-\d{2}$')]
    [string]$StartMonth,

    [Parameter(Mandatory)]
    [ValidatePattern('^\d{4}-\d{2}$')]
    [string]$EndMonth,

    [ValidateRange(1, 100)]
    [int]$DownloadWorkers = 40
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName Microsoft.VisualBasic

$repoRoot = Split-Path -Parent $PSScriptRoot
$bi5Root = Join-Path $PSScriptRoot 'data\bi5'
$downloader = Join-Path $env:TEMP 'geonera-dukascopy-fast.exe'
$importer = Join-Path $env:TEMP 'geonera-ticks-daily.exe'
$start = [datetime]::ParseExact("$StartMonth-01", 'yyyy-MM-dd', $null)
$endExclusive = [datetime]::ParseExact("$EndMonth-01", 'yyyy-MM-dd', $null).AddMonths(1)

if ($start -ge $endExclusive) {
    throw 'StartMonth must not be later than EndMonth.'
}
if (-not (Test-Path -LiteralPath $downloader) -or -not (Test-Path -LiteralPath $importer)) {
    throw 'The downloader and importer binaries must be built before running this script.'
}

$env:INSTRUMENT = 'XAUUSD'
$env:DOWNLOAD_WORKERS = $DownloadWorkers.ToString()
$env:BI5_ROOT = $bi5Root
$env:CLICKHOUSE_HOST = '127.0.0.1'
$env:CLICKHOUSE_PORT = '9001'
$env:CLICKHOUSE_DB = 'geonera'
$env:CLICKHOUSE_USER = 'geonera_admin'
$env:CLICKHOUSE_PASSWORD = (Get-Content -LiteralPath (Join-Path $PSScriptRoot 'password.txt') -Raw).Trim()

function Invoke-ClickHouseQuery {
    param([Parameter(Mandatory)][string]$Query)

    for ($attempt = 1; $attempt -le 5; $attempt++) {
        $output = @(
            $Query | ssh ubuntu@140.245.111.251 `
                'pass=$(cat /home/ubuntu/geonera/ingestion/clickhouse_password); docker exec -i geonera-clickhouse clickhouse-client --user geonera_admin --password "$pass" --database geonera --format TabSeparatedRaw' 2>&1
        )
        if ($LASTEXITCODE -eq 0) {
            return (($output -join "`n").Trim())
        }
        if ($attempt -eq 5) {
            throw "ClickHouse query failed: $($output -join ' ')"
        }
        Start-Sleep -Seconds ([math]::Min(60, 15 * $attempt))
    }
}

function Get-MonthValidation {
    param([datetime]$Month, [datetime]$NextMonth)

    $from = $Month.ToString('yyyy-MM-dd')
    $until = $NextMonth.ToString('yyyy-MM-dd')
    $query = @"
SELECT
    (SELECT count() FROM geonera.ticks_status FINAL WHERE instrument='XAUUSD' AND hour_timestamp>=toDateTime('$from 00:00:00','UTC') AND hour_timestamp<toDateTime('$until 00:00:00','UTC')),
    (SELECT countIf(tick_count>0) FROM geonera.ticks_status FINAL WHERE instrument='XAUUSD' AND hour_timestamp>=toDateTime('$from 00:00:00','UTC') AND hour_timestamp<toDateTime('$until 00:00:00','UTC')),
    (SELECT countIf(tick_count=0) FROM geonera.ticks_status FINAL WHERE instrument='XAUUSD' AND hour_timestamp>=toDateTime('$from 00:00:00','UTC') AND hour_timestamp<toDateTime('$until 00:00:00','UTC')),
    (SELECT sum(tick_count) FROM geonera.ticks_status FINAL WHERE instrument='XAUUSD' AND hour_timestamp>=toDateTime('$from 00:00:00','UTC') AND hour_timestamp<toDateTime('$until 00:00:00','UTC')),
    (SELECT count() FROM geonera.ticks FINAL WHERE instrument='XAUUSD' AND timestamp>=toDateTime64('$from 00:00:00',6,'UTC') AND timestamp<toDateTime64('$until 00:00:00',6,'UTC')),
    (SELECT uniqExact(timestamp) FROM geonera.ticks FINAL WHERE instrument='XAUUSD' AND timestamp>=toDateTime64('$from 00:00:00',6,'UTC') AND timestamp<toDateTime64('$until 00:00:00',6,'UTC')),
    (SELECT countIf(bid<=0 OR ask<=0 OR ask<bid) FROM geonera.ticks FINAL WHERE instrument='XAUUSD' AND timestamp>=toDateTime64('$from 00:00:00',6,'UTC') AND timestamp<toDateTime64('$until 00:00:00',6,'UTC')),
    (SELECT count() FROM geonera.candles FINAL WHERE instrument='XAUUSD' AND timestamp>=toDateTime('$from 00:00:00','UTC') AND timestamp<toDateTime('$until 00:00:00','UTC'))
"@
    $parts = (Invoke-ClickHouseQuery -Query $query) -split "`t"
    if ($parts.Count -ne 8) {
        throw "Unexpected validation output for $($Month.ToString('yyyy-MM'))."
    }
    return [pscustomobject]@{
        Hours       = [int64]$parts[0]
        Populated   = [int64]$parts[1]
        Empty       = [int64]$parts[2]
        StatusTicks = [int64]$parts[3]
        Rows        = [int64]$parts[4]
        UniqueTicks = [int64]$parts[5]
        Invalid     = [int64]$parts[6]
        Candles     = [int64]$parts[7]
    }
}

function Test-MonthValidation {
    param($Validation, [int64]$ExpectedHours)

    return $Validation.Hours -eq $ExpectedHours -and
        ($Validation.Populated + $Validation.Empty) -eq $ExpectedHours -and
        $Validation.StatusTicks -eq $Validation.Rows -and
        $Validation.Rows -eq $Validation.UniqueTicks -and
        $Validation.Invalid -eq 0 -and
        $Validation.Candles -eq 0
}

function Invoke-MonthDownload {
    param([datetime]$Month, [datetime]$NextMonth, [int64]$ExpectedHours)

    $key = $Month.ToString('yyyy-MM')
    $yearDirectory = Join-Path $bi5Root ("XAUUSD\{0}" -f $Month.Year)
    $filter = "XAUUSD-$key-*.bi5"
    $env:START_DATE = $Month.ToString('yyyy-MM-dd')
    $env:END_DATE = $NextMonth.AddDays(-1).ToString('yyyy-MM-dd')

    for ($attempt = 1; $attempt -le 5; $attempt++) {
        Write-Output "DOWNLOAD`t$key`tAttempt=$attempt"
        Push-Location (Join-Path $repoRoot 'dukascopy')
        try {
            $log = [System.Collections.Generic.List[object]]::new()
            & $downloader 2>&1 | ForEach-Object {
                $line = [string]$_
                $log.Add($line)
                Write-Output $line
            }
            $exitCode = $LASTEXITCODE
        } finally {
            Pop-Location
        }
        $fileCount = @(Get-ChildItem -LiteralPath $yearDirectory -File -Filter $filter -ErrorAction SilentlyContinue).Count
        if ($exitCode -eq 0 -and $fileCount -eq $ExpectedHours) {
            return
        }
        Write-Output "DOWNLOAD_RETRY`t$key`tExit=$exitCode`tFiles=$fileCount/$ExpectedHours"
        if ($attempt -eq 5) {
            throw "Download failed for ${key}: $($log | Select-Object -Last 10 | Out-String)"
        }
        Start-Sleep -Seconds ([math]::Min(60, 15 * $attempt))
    }
}

function Move-FailedFilesToRecycleBin {
    param([object[]]$ImportLog)

    $failedNames = @(
        $ImportLog | ForEach-Object {
            if ($_ -match '\[ERROR\].*?(XAUUSD-\d{4}-\d{2}-\d{2}-\d{2}\.bi5)') {
                $matches[1]
            }
        } | Sort-Object -Unique
    )
    foreach ($name in $failedNames) {
        $year = ($name -split '-')[1]
        $path = Join-Path $bi5Root "XAUUSD\$year\$name"
        if (Test-Path -LiteralPath $path) {
            [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile(
                $path,
                [Microsoft.VisualBasic.FileIO.UIOption]::OnlyErrorDialogs,
                [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin
            )
            Write-Output "FAILED_BI5_RECYCLED`t$name"
        }
    }
    return $failedNames.Count
}

for ($month = $start; $month -lt $endExclusive; $month = $month.AddMonths(1)) {
    $nextMonth = $month.AddMonths(1)
    $key = $month.ToString('yyyy-MM')
    $expectedHours = [int64](($nextMonth - $month).TotalHours)
    $yearDirectory = Join-Path $bi5Root ("XAUUSD\{0}" -f $month.Year)
    $filter = "XAUUSD-$key-*.bi5"
    $startedAt = Get-Date
    Write-Output "MONTH_START`t$key`tExpectedHours=$expectedHours`tAt=$($startedAt.ToString('s'))"

    $validation = Get-MonthValidation -Month $month -NextMonth $nextMonth
    if (-not (Test-MonthValidation -Validation $validation -ExpectedHours $expectedHours)) {
        Invoke-MonthDownload -Month $month -NextMonth $nextMonth -ExpectedHours $expectedHours

        for ($attempt = 1; $attempt -le 3; $attempt++) {
            Write-Output "IMPORT`t$key`tAttempt=$attempt"
            Push-Location (Join-Path $repoRoot 'ticks')
            try {
                $importLog = [System.Collections.Generic.List[object]]::new()
                & $importer 2>&1 | ForEach-Object {
                    $line = [string]$_
                    $importLog.Add($line)
                    Write-Output $line
                }
                $importExitCode = $LASTEXITCODE
            } finally {
                Pop-Location
            }
            if ($importExitCode -ne 0 -and $attempt -eq 3) {
                throw "Importer failed for ${key}: $($importLog | Select-Object -Last 12 | Out-String)"
            }

            $validation = Get-MonthValidation -Month $month -NextMonth $nextMonth
            if ($validation.Rows -ne $validation.UniqueTicks -or $validation.Invalid -ne 0 -or $validation.Candles -ne 0) {
                throw "Integrity failure for ${key}: rows=$($validation.Rows), unique=$($validation.UniqueTicks), invalid=$($validation.Invalid), candles=$($validation.Candles)."
            }
            if (Test-MonthValidation -Validation $validation -ExpectedHours $expectedHours) {
                break
            }

            Write-Output "IMPORT_RETRY`t$key`tHours=$($validation.Hours)/$expectedHours`tStatusTicks=$($validation.StatusTicks)`tRows=$($validation.Rows)"
            $recycled = Move-FailedFilesToRecycleBin -ImportLog $importLog
            if ($recycled -gt 0) {
                Invoke-MonthDownload -Month $month -NextMonth $nextMonth -ExpectedHours $expectedHours
            }
            if ($attempt -eq 3) {
                throw "Ingestion remained incomplete for $key after three attempts."
            }
        }
    }

    $files = @(Get-ChildItem -LiteralPath $yearDirectory -File -Filter $filter -ErrorAction SilentlyContinue)
    foreach ($file in $files) {
        [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile(
            $file.FullName,
            [Microsoft.VisualBasic.FileIO.UIOption]::OnlyErrorDialogs,
            [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin
        )
    }
    $remaining = @(Get-ChildItem -LiteralPath $yearDirectory -File -Filter $filter -ErrorAction SilentlyContinue).Count
    if ($remaining -ne 0) {
        throw "BI5 cleanup failed for ${key}: $remaining files remain."
    }

    $seconds = [math]::Round(((Get-Date) - $startedAt).TotalSeconds, 1)
    Write-Output "MONTH_OK`t$key`tTicks=$($validation.Rows)`tPopulated=$($validation.Populated)`tEmpty=$($validation.Empty)`tDuplicates=0`tInvalid=0`tCandles=0`tBI5=0`tSeconds=$seconds"
}
