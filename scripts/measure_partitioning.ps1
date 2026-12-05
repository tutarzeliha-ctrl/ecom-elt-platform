# Dry runs (free): how many bytes would the same one-month query scan
# on the unpartitioned public table vs. our partitioned raw copy?
# Runs AS dbt-runner, the identity that will query raw in the pipeline.

. "$PSScriptRoot\bq.ps1"

$month = "WHERE created_at >= TIMESTAMP('2025-06-01') AND created_at < TIMESTAMP('2025-07-01')"
function Get-Sql([string]$table, [string]$filter) {
    "SELECT status, COUNT(*) AS items, SUM(sale_price) AS revenue FROM ``$table`` $filter GROUP BY status"
}

$cases = @(
    @{ name = "public table, one month (no partitions)";  sql = Get-Sql "bigquery-public-data.thelook_ecommerce.order_items" $month }
    @{ name = "raw copy, all months";                     sql = Get-Sql "$BqProject.raw.order_items" "" }
    @{ name = "raw copy, one month (partition pruning)";  sql = Get-Sql "$BqProject.raw.order_items" $month }
)

$cases | ForEach-Object {
    $r = Invoke-BqQuery -As "dbt-runner" -Sql $_.sql -DryRun
    [pscustomobject]@{ query = $_.name; bytes_processed = $r.BytesProcessed; size = Format-MB $r.BytesProcessed }
} | Format-Table -AutoSize
