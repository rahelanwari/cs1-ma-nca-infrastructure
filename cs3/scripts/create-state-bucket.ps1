# =====================================================================
# create-state-bucket.ps1 - run this ONCE to make the Terraform state
# bucket. It is created outside Terraform (a backend cannot create its
# own bucket). After this, both stacks use it as their S3 backend.
# The bucket is never destroyed.
# Usage:  .\create-state-bucket.ps1 -Bucket innovatech-cs3-tfstate-rahel-7x2k
# =====================================================================
param(
    [Parameter(Mandatory = $true)][string]$Bucket,
    [string]$Region = "eu-west-1"
)
$ErrorActionPreference = "Stop"

Write-Host "Creating state bucket $Bucket in $Region"
aws s3api create-bucket --bucket $Bucket --region $Region `
    --create-bucket-configuration LocationConstraint=$Region

# Versioning: keep old states so I can roll back a bad apply
aws s3api put-bucket-versioning --bucket $Bucket `
    --versioning-configuration Status=Enabled

# Encryption at rest
aws s3api put-bucket-encryption --bucket $Bucket `
    --server-side-encryption-configuration '{\"Rules\":[{\"ApplyServerSideEncryptionByDefault\":{\"SSEAlgorithm\":\"AES256\"}}]}'

# Block all public access
aws s3api put-public-access-block --bucket $Bucket `
    --public-access-block-configuration BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true

Write-Host "Done. The state bucket is ready and private."
