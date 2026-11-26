# =====================================================================
# ssm-run.ps1 - run shell commands on an EC2 instance through Systems
# Manager Run Command (no SSH) and wait for the result. The pipelines
# use this to talk to the k3s server.
# =====================================================================
param(
    [Parameter(Mandatory = $true)][string]$InstanceId,
    [Parameter(Mandatory = $true)][string[]]$Commands,
    [int]$TimeoutSeconds = 900
)
$ErrorActionPreference = "Continue"

# The commands go in a JSON file, so quotes are no problem (UTF-8, no BOM)
$parametersFile = Join-Path $env:RUNNER_TEMP "ssm-parameters.json"
$json = ConvertTo-Json -InputObject @{ commands = [string[]]$Commands } -Depth 3
[System.IO.File]::WriteAllText($parametersFile, $json)

$commandId = aws ssm send-command --instance-ids $InstanceId `
    --document-name AWS-RunShellScript --parameters "file://$parametersFile" `
    --timeout-seconds $TimeoutSeconds --query Command.CommandId --output text
if ($LASTEXITCODE -ne 0 -or -not $commandId) { throw "send-command to $InstanceId failed" }
Write-Host "Run Command $commandId on $InstanceId"

$deadline = (Get-Date).AddSeconds($TimeoutSeconds + 60)
do {
    Start-Sleep -Seconds 5
    $status = aws ssm get-command-invocation --command-id $commandId --instance-id $InstanceId `
        --query Status --output text 2>$null
} while (($LASTEXITCODE -ne 0 -or $status -in @("Pending", "InProgress", "Delayed")) -and (Get-Date) -lt $deadline)

$raw = aws ssm get-command-invocation --command-id $commandId --instance-id $InstanceId --output json
$result = ($raw -join "`n") | ConvertFrom-Json
Write-Host $result.StandardOutputContent
if ($result.StandardErrorContent) { Write-Host "--- stderr ---"; Write-Host $result.StandardErrorContent }
if ($result.Status -ne "Success") { throw "Commands on $InstanceId ended with status $($result.Status)" }
Write-Host "Commands on $InstanceId succeeded"
