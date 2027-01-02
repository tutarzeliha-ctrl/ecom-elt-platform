# Copies four thelook_ecommerce tables into raw, AS the raw-loader service account.
#
# DESTRUCTIVE ON RE-RUN: CREATE OR REPLACE replaces the raw tables. That is intended
# (raw is a copy of a public dataset and can always be reloaded), but any change made
# to raw by hand is lost.
#
# Partitioning: monthly, not daily. thelook is small; daily partitions would hold a few
# hundred rows each, far below BigQuery's 10 MB minimum billed per table, and a single
# job may create at most 4,000 partitions.
#
# v0.9: CREATE OR REPLACE also drops the policy tags on raw.users (column-level access
# control on direct PII). Right after users is loaded, scripts/tag_pii.py puts them back
# and checks them, with your own login: raw-loader may not change policy tags. Between
# the load and the tagging (a few seconds) the direct PII columns are not protected.
# If tagging fails, the script stops with an error instead of finishing the load.
# Needs: the venv active (python with google-cloud-bigquery) and terraform on PATH.

. "$PSScriptRoot\bq.ps1"

$src    = "bigquery-public-data.thelook_ecommerce"
$tables = [ordered]@{
    orders      = "PARTITION BY TIMESTAMP_TRUNC(created_at, MONTH) CLUSTER BY status"
    order_items = "PARTITION BY TIMESTAMP_TRUNC(created_at, MONTH) CLUSTER BY status, product_id"
    users       = ""
    products    = ""
}

# Read the policy tag before loading anything, so a missing tag stops the run early.
$policyTag = terraform "-chdir=$PSScriptRoot\..\infra" output -raw direct_pii_policy_tag
if ($LASTEXITCODE -ne 0 -or -not $policyTag) {
    throw "No direct_pii_policy_tag in terraform output: run terraform apply in infra first."
}

$report = foreach ($t in $tables.Keys) {
    $sql = "CREATE OR REPLACE TABLE ``$BqProject.raw.$t`` $($tables[$t]) " +
           "AS SELECT *, CURRENT_TIMESTAMP() AS _loaded_at FROM ``$src.$t``"
    $load = Invoke-BqQuery -As "raw-loader" -Sql $sql

    $tagged = "-"
    if ($t -eq "users") {
        python "$PSScriptRoot\tag_pii.py" --policy-tag $policyTag
        if ($LASTEXITCODE -ne 0) {
            throw "tag_pii.py failed: raw.users is loaded but its direct PII columns are NOT protected. Fix the error, then run scripts/tag_pii.py again."
        }
        $tagged = "yes"
    }

    $count = Invoke-BqQuery -As "raw-loader" -Sql "SELECT COUNT(*) FROM ``$BqProject.raw.$t``"
    [pscustomobject]@{
        table        = "raw.$t"
        rows         = [long]$count.Rows[0].f[0].v
        load_billed  = Format-MB $load.BytesBilled
        pii_tagged   = $tagged
    }
}
$report | Format-Table -AutoSize
