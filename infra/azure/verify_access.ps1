<#
Checks the least-privilege design with the application's own identity, not mine.

Starts a short-lived Azure Container Instance that runs as the user-assigned managed
identity, tries four things, prints the result of each, then deletes the container.

  T1  write to raw                 expected: EXIT=0
  T2  list restricted              expected: refused, EXIT=1
  T3  read app-db-password         expected: app-db-password, EXIT=0
  T4  read admin-api-key           expected: Forbidden (ForbiddenByRbac), EXIT=1

Run from infra/azure after terraform apply, signed in with az login:
  .\verify_access.ps1
New role assignments can take a few minutes to reach Storage and Key Vault; the script
waits -WaitSeconds before it starts.

Secret values are never printed: T3 asks only for the secret's name.
The command line contains no double quotes on purpose: az on Windows is a .cmd file,
and an inner double quote would let cmd.exe read ; and | as its own syntax.
#>
param(
    [int]$WaitSeconds = 120,
    [string]$ContainerName = "aci-verify-access"
)
$ErrorActionPreference = "Stop"

$rg       = terraform output -raw resource_group_name
$sa       = terraform output -raw storage_account_name
$kv       = terraform output -raw key_vault_name
$idRes    = terraform output -raw identity_id
$clientId = terraform output -raw identity_client_id
$location = az group show -n $rg --query location -o tsv

Write-Host "Waiting $WaitSeconds s for role assignments to propagate..."
Start-Sleep -Seconds $WaitSeconds

$script = "az login --identity --client-id $clientId -o none; " +
  "echo T1-raw-write; az storage blob upload --account-name $sa -c raw -n verify.txt --data written-by-app-identity --overwrite --auth-mode login -o none; echo EXIT=`$?; " +
  "echo T2-restricted-list; az storage blob list --account-name $sa -c restricted --auth-mode login -o none; echo EXIT=`$?; " +
  "echo T3-app-db-password; az keyvault secret show --vault-name $kv -n app-db-password --query name -o tsv; echo EXIT=`$?; " +
  "echo T4-admin-api-key; az keyvault secret show --vault-name $kv -n admin-api-key --query name -o tsv; echo EXIT=`$?"
$commandLine = "/bin/bash -c '$script'"

az container create -g $rg -n $ContainerName --location $location `
  --image mcr.microsoft.com/azure-cli:latest --assign-identity $idRes `
  --restart-policy Never --cpu 1 --memory 1.5 --os-type Linux `
  --command-line $commandLine -o none

try {
    do {
        Start-Sleep -Seconds 15
        $state = az container show -g $rg -n $ContainerName --query "containers[0].instanceView.currentState.state" -o tsv
        Write-Host "container state: $state"
    } while ($state -ne "Terminated")

    az container logs -g $rg -n $ContainerName
}
finally {
    # Always remove the container, even if a step above failed.
    az container delete -g $rg -n $ContainerName --yes -o none
    Write-Host "container $ContainerName deleted"
}
