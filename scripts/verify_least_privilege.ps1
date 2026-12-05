# Least-privilege check for the dbt-runner service account.
# Tries to create an empty table in each dataset AS dbt-runner (impersonation).
# Expected: raw -> denied (403), ci -> created.
#
# Needs a temporary grant on the service account (remove it afterwards):
#   gcloud iam service-accounts add-iam-policy-binding dbt-runner@<project>.iam.gserviceaccount.com `
#     --member="user:<you>" --role="roles/iam.serviceAccountTokenCreator" --project <project>
# Wait a few minutes for the grant to propagate before running this script.

param([string]$Project = "ecom-elt-platform")

$sa  = "dbt-runner@$Project.iam.gserviceaccount.com"
$tok = gcloud auth print-access-token --impersonate-service-account=$sa
if (-not $tok) {
    Write-Output "No token for $sa (grant missing or not propagated yet). Test not run."
    exit 1
}

foreach ($ds in "raw", "ci") {
    $body = @{ tableReference = @{ projectId = $Project; datasetId = $ds; tableId = "lp_test" } } | ConvertTo-Json -Depth 3
    try {
        Invoke-RestMethod -Method Post `
            -Uri "https://bigquery.googleapis.com/bigquery/v2/projects/$Project/datasets/$ds/tables" `
            -Headers @{ Authorization = "Bearer $tok" } -ContentType "application/json" -Body $body | Out-Null
        Write-Output "$ds : CREATED"
    } catch {
        Write-Output "$ds : DENIED ($($_.Exception.Response.StatusCode.value__))"
    }
}
