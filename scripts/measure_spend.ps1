# What has this project actually been billed for? Reads BigQuery's own job log
# (INFORMATION_SCHEMA.JOBS_BY_PROJECT, region US, last N days), grouped by identity.
# Runs as YOU (project owner): the pipeline identities cannot read the project-wide job log.
# The query itself reads only metadata; it is a normal billed query (minimum 10 MB).

param([int]$Days = 30)
. "$PSScriptRoot\bq.ps1"

$sql = @"
SELECT
  user_email,
  COUNT(*)                                           AS jobs,
  COUNTIF(error_result IS NOT NULL)                  AS failed_jobs,
  SUM(IFNULL(total_bytes_processed, 0))              AS bytes_processed,
  SUM(IFNULL(total_bytes_billed, 0))                 AS bytes_billed
FROM ``region-us``.INFORMATION_SCHEMA.JOBS_BY_PROJECT
WHERE creation_time >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL $Days DAY)
  AND job_type = 'QUERY'
GROUP BY user_email
ORDER BY bytes_billed DESC
"@

$r = Invoke-BqQuery -As "me" -Sql $sql
$total = 0
$rows = foreach ($row in $r.Rows) {
    $f = $row.f
    $billed = [long]$f[4].v; $total += $billed
    [pscustomobject]@{
        identity       = $f[0].v
        jobs           = [long]$f[1].v
        failed         = [long]$f[2].v
        processed_MiB  = "{0:N1}" -f ([long]$f[3].v / 1MB)
        billed_MiB     = "{0:N1}" -f ($billed / 1MB)
    }
}
$rows | Format-Table -AutoSize
$tib = $total / 1TB
"Total billed, last $Days days: {0:N1} MiB = {1:P4} of the 1 TiB monthly free tier" -f ($total / 1MB), $tib
"At list price (USD 6.25 per TiB, before the free tier): USD {0:N4}" -f ($tib * 6.25)
