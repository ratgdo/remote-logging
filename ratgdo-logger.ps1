param(
  [Parameter(Mandatory = $true, Position = 0)]
  [string]$HostName,

  [Parameter(Mandatory = $false)]
  [ValidateSet("Normal", "Verbose", "Distance")]
  [string]$LogLevel = $(if ($env:LOG_LEVEL) { $env:LOG_LEVEL } else { "Verbose" })
)

Write-Host "Pinging $HostName..."
if (-not (Test-Connection -ComputerName $HostName -Count 1 -Quiet -ErrorAction SilentlyContinue)) {
  Write-Host -ForegroundColor Red "Host $HostName is unreachable."
  exit 1
}
else {
  Write-Host -ForegroundColor Green "Host $HostName is reachable."
}

$Url = "http://$HostName/events"
$isEspHome = $false
$restoreLogLevel = $false
$includeDistance = $false
Write-Host "Checking firmware type..."

# Test if the /events endpoint exists using GET with a time limit of 5 seconds,
# since HEAD is not implemented. We use 5 seconds because mDNS resolution can sometimes be slow.
$statusCode = [int](curl.exe -4 -m 5 -s -o NUL -w "%{http_code}" $Url)

if ($statusCode -eq 200) {
  $isEspHome = $true
  Write-Host -ForegroundColor Green "ratgdo-esphome detected"
}
else {
  $HomeKitSubUrl = "http://$HostName/rest/events/subscribe?id=ratgdo-logger&log=1"
  $statusCodeHomeKit = [int](curl.exe -4 -m 5 -s -o NUL -w "%{http_code}" $HomeKitSubUrl)
  if ($statusCodeHomeKit -eq 200) {
    Write-Host -ForegroundColor Green "ratgdo-homekit detected"
    $EventChannel = curl.exe -4 -m 5 -s $HomeKitSubUrl
    $Url = "http://$HostName$EventChannel?id=ratgdo-logger"
  }
  else {
    Write-Host -ForegroundColor Red "unknown firmware type (Received HTTP Status: $statusCode)"
    exit 1
  }
}

switch ($LogLevel.ToLowerInvariant()) {
  "normal" {
    $targetOption = "Normal"
    $encodedOption = "Normal"
  }
  "verbose" {
    $targetOption = "Verbose"
    $encodedOption = "Verbose"
  }
  "distance" {
    $targetOption = "Verbose with distance"
    $encodedOption = "Verbose%20with%20distance"
    $includeDistance = $true
  }
}

try {
  if ($isEspHome) {
    $selectUrl = "http://$HostName/select/Log%20level?detail=all"
    $selectResponse = curl.exe -4 -m 5 -s -w "`n%{http_code}" $selectUrl
    $selectLines = $selectResponse -split "`n"
    $selectStatus = [int]$selectLines[-1]

    if ($selectStatus -eq 200) {
      $selectBody = ($selectLines[0..($selectLines.Length - 2)] -join "`n")
      if (($targetOption -eq "Verbose with distance") -and ($selectBody -notlike "*Verbose with distance*")) {
        Write-Host -ForegroundColor Cyan "Device does not have a distance sensor; using 'Verbose' log level."
        $targetOption = "Verbose"
        $encodedOption = "Verbose"
      }

      $setUrl = "http://$HostName/select/Log%20level/set?option=$encodedOption"
      $setStatus = [int](curl.exe -4 -m 5 -s -o NUL -w "%{http_code}" -d "" $setUrl)
      if ($setStatus -eq 200) {
        Write-Host -ForegroundColor Green "Firmware log level set to '$targetOption'"
        if ($targetOption -ne "Normal") {
          $restoreLogLevel = $true
        }
      }
      else {
        Write-Host -ForegroundColor Yellow "Failed to set firmware log level (HTTP $setStatus)"
      }
    }
    else {
      Write-Host -ForegroundColor Cyan "Firmware does not support runtime log level switching; capturing at current device level."
    }
  }

  Write-Host "Starting log capture from $Url... Press Ctrl+C to stop."
  Write-Host "---"

  $printNextLine = $false

  curl.exe -4 -s --no-buffer $Url | ForEach-Object {
    if ($printNextLine) {
      $printNextLine = $false
      if ($isEspHome -and (-not $includeDistance) -and ($_ -match '\[ratgdo:\d+\]: (pct_in_range|Off counter):')) {
        return
      }
      $timestamp = (Get-Date).ToUniversalTime().ToString("s") + "Z"

      # --- THIS IS THE KEY CHANGE ---
      # Changed Write-Host to Write-Output to enable file redirection.
      Write-Output "$timestamp $_"
    }
    if (($_ -eq 'event: log') -or ($_ -eq 'event: logger')) {
      $printNextLine = $true
    }
  }
}
catch {
  Write-Host -ForegroundColor Red "An error occurred during log capture: $($_.Exception.Message)"
}
finally {
  if ($restoreLogLevel) {
    Write-Host "Restoring firmware log level to 'Normal'..."
    $restoreUrl = "http://$HostName/select/Log%20level/set?option=Normal"
    $null = curl.exe -4 -m 5 -s -o NUL -d "" $restoreUrl
  }
  Write-Host "---"
  Write-Host "Log capture stopped."
}
