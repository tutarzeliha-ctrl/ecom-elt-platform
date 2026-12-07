# Small BigQuery REST helper. Dot-source it:  . .\scripts\bq.ps1
# Every call runs AS a service account (impersonation), so a local run has exactly
# the permissions that identity has. -As me uses your own gcloud login instead.

$BqProject  = "ecom-elt-platform"
$BqLocation = "US"

function Get-BqToken([string]$As) {
    if ($As -eq "me") {
        $t = gcloud auth print-access-token
    } else {
        $t = gcloud auth print-access-token --impersonate-service-account="$As@$BqProject.iam.gserviceaccount.com" 2>$null
    }
    if (-not $t) { throw "No access token for '$As' (missing or not yet propagated impersonation grant)." }
    return $t
}

function Invoke-BqQuery {
    param(
        [Parameter(Mandatory)][string]$Sql,
        [Parameter(Mandatory)][string]$As,
        [switch]$DryRun,
        [long]$MaxBytesBilled = 1GB    # hard cap: BigQuery fails the job instead of billing more
    )
    $headers = @{ Authorization = "Bearer $(Get-BqToken $As)" }
    $base    = "https://bigquery.googleapis.com/bigquery/v2/projects/$BqProject"
    $body = @{
        query              = $Sql
        useLegacySql       = $false
        location           = $BqLocation
        dryRun             = [bool]$DryRun
        maximumBytesBilled = "$MaxBytesBilled"
        timeoutMs          = 60000
    } | ConvertTo-Json

    try {
        $r = Invoke-RestMethod -Method Post -Uri "$base/queries" -Headers $headers -ContentType "application/json" -Body $body
        } catch {
        # Windows PowerShell 5.1 often leaves ErrorDetails empty: read the response body instead.
        $msg = $_.ErrorDetails.Message
        if (-not $msg -and $_.Exception.Response) {
            try {
                $reader = New-Object System.IO.StreamReader($_.Exception.Response.GetResponseStream())
                $msg = $reader.ReadToEnd()
            } catch { }
        }
        if (-not $msg) { $msg = $_.Exception.Message }
        throw "BigQuery error: $msg"
    }
    if ($DryRun) {
        return [pscustomobject]@{ BytesProcessed = [long]$r.totalBytesProcessed }
    }

    $id = $r.jobReference.jobId
    while (-not $r.jobComplete) {
        Start-Sleep -Seconds 2
        $r = Invoke-RestMethod -Uri "$base/queries/${id}?location=$BqLocation&timeoutMs=10000" -Headers $headers
    }
    $job = Invoke-RestMethod -Uri "$base/jobs/${id}?location=$BqLocation" -Headers $headers
    if ($job.status.errorResult) { throw "BigQuery job $id failed: $($job.status.errorResult.message)" }

    return [pscustomobject]@{
        JobId          = $id
        BytesProcessed = [long]$job.statistics.query.totalBytesProcessed
        BytesBilled    = [long]$job.statistics.query.totalBytesBilled
        Rows           = $r.rows
    }
}

function Format-MB([long]$Bytes) { "{0:N1} MB" -f ($Bytes / 1MB) }
