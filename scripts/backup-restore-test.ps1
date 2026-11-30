param(
    [string]$ResourceGroup = "rg-we33azd"
)

$ErrorActionPreference = "Stop"
$StorageAccount = az storage account list -g $ResourceGroup --query "[].name" -o tsv | Select-Object -First 1
Write-Host "1. Enabling 7-day Blob soft-delete & versioning on $StorageAccount..."
az storage account blob-service-properties update `
    --account-name $StorageAccount `
    --resource-group $ResourceGroup `
    --enable-delete-retention true `
    --delete-retention-days 7 `
    --enable-versioning true | Out-Null

$TestFile = "dr-drill-$(Get-Date -Format 'yyyyMMddHHmmss').txt"
"Disaster recovery verification payload" | Out-File -FilePath $TestFile -Encoding utf8

Write-Host "2. Uploading backup test blob ($TestFile) to 'attachments' container..."
az storage blob upload --account-name $StorageAccount --container-name attachments --name $TestFile --file $TestFile --auth-mode login --overwrite | Out-Null

Write-Host "3. Simulating accidental deletion..."
az storage blob delete --account-name $StorageAccount --container-name attachments --name $TestFile --auth-mode login | Out-Null

Write-Host "4. Restoring soft-deleted blob..."
az storage blob undelete --account-name $StorageAccount --container-name attachments --name $TestFile --auth-mode login | Out-Null

$Exists = az storage blob exists --account-name $StorageAccount --container-name attachments --name $TestFile --auth-mode login --query "exists" -o tsv
Remove-Item $TestFile -Force

if ($Exists -eq "true") {
    Write-Host "SUCCESS: Blob soft-delete & restore drill verified on $StorageAccount!" -ForegroundColor Green
} else {
    throw "FAILED: Restored blob was not found."
}
