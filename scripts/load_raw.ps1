# Copies four thelook_ecommerce tables into raw, AS the raw-loader service account.
#
# DESTRUCTIVE ON RE-RUN: CREATE OR REPLACE replaces the raw tables. That is intended
# (raw is a copy of a public dataset and can always be reloaded), but any change made
# to raw by hand is lost.
#
# Partitioning: monthly, not daily. thelook is small; daily partitions would hold a few
# hundred rows each, far below BigQuery's 10 MB minimum billed per table, and a single
# job may create at most 4,000 partitions.

. "$PSScriptRoot\bq.ps1"

$src    = "bigquery-public-data.thelook_ecommerce"
$tables = [ordered]@{
    orders      = "PARTITION BY TIMESTAMP_TRUNC(created_at, MONTH) CLUSTER BY status"
    order_items = "PARTITION BY TIMESTAMP_TRUNC(created_at, MONTH) CLUSTER BY status, product_id"
    users       = ""
    products    = ""
}

$report = foreach ($t in $tables.Keys) {
    $sql = "CREATE OR REPLACE TABLE ``$BqProject.raw.$t`` $($tables[$t]) " +
           "AS SELECT *, CURRENT_TIMESTAMP() AS _loaded_at FROM ``$src.$t``"
    $load  = Invoke-BqQuery -As "raw-loader" -Sql $sql
    $count = Invoke-BqQuery -As "raw-loader" -Sql "SELECT COUNT(*) FROM ``$BqProject.raw.$t``"
    [pscustomobject]@{
        table        = "raw.$t"
        rows         = [long]$count.Rows[0].f[0].v
        load_billed  = Format-MB $load.BytesBilled
    }
}
$report | Format-Table -AutoSize
