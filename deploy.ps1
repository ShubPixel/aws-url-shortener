# Deploys URL Shorter to AWS using only the AWS CLI.
# Requires: AWS credentials (.\setup_aws_credentials.ps1 or aws configure)
#
# Usage:  .\deploy.ps1
#         .\deploy.ps1 -Region us-east-1 -StackName my-url-shorter

param(
    [string]$StackName = "url-shorter",
    [string]$Region = "",
    [string]$ApiBase = ""
)

$ErrorActionPreference = "Continue"
Set-Location $PSScriptRoot

function Fail($message) {
    Write-Host ""
    Write-Host "ERROR: $message" -ForegroundColor Red
    Write-Host ""
    exit 1
}

# --- Resolve the AWS CLI (PATH or pip --user install) -------------------- #
$script:AwsCmd = "aws"
$script:AwsPrefix = @()
if (-not (Get-Command aws -ErrorAction SilentlyContinue)) {
    $script:AwsCmd = "python"
    $script:AwsPrefix = @("-m", "awscli")
}
function Run-Aws {
    param([string[]]$Arguments)
    & $script:AwsCmd @script:AwsPrefix @Arguments
}

Write-Host "== URL Shorter deployment ==" -ForegroundColor Cyan

if (-not (Get-Command python -ErrorAction SilentlyContinue)) {
    Fail "Python 3 is required."
}
& $script:AwsCmd @script:AwsPrefix "--version" *> $null
if ($LASTEXITCODE -ne 0) {
    Fail "AWS CLI not available. Run: python -m pip install --user awscli"
}

Write-Host "Checking AWS credentials..." -ForegroundColor Yellow
$identityJson = Run-Aws @("sts", "get-caller-identity", "--output", "json") 2>&1
if ($LASTEXITCODE -ne 0) {
    Write-Host $identityJson
    Fail "No valid AWS credentials. Run .\setup_aws_credentials.ps1 or: python -m awscli configure"
}
$identity = $identityJson | ConvertFrom-Json
$accountId = $identity.Account
Write-Host "Account: $accountId  Identity: $($identity.Arn)" -ForegroundColor Green

if ([string]::IsNullOrWhiteSpace($Region)) {
    $configured = Run-Aws @("configure", "get", "region") 2>$null
    if ($LASTEXITCODE -eq 0 -and -not [string]::IsNullOrWhiteSpace($configured)) {
        $Region = $configured.Trim()
    } else {
        $Region = "us-east-1"
    }
}
Write-Host "Stack : $StackName"
Write-Host "Region: $Region"
Write-Host ""

# --- Artifact bucket for the Lambda zip files ---------------------------- #
$artifactBucket = "url-shorter-artifacts-$accountId-$Region"
Write-Host "Checking artifact bucket: $artifactBucket" -ForegroundColor Yellow
Run-Aws @("s3api", "head-bucket", "--bucket", $artifactBucket, "--region", $Region) *> $null
if ($LASTEXITCODE -ne 0) {
    Write-Host "Creating artifact bucket..." -ForegroundColor Yellow
    if ($Region -eq "us-east-1") {
        Run-Aws @("s3api", "create-bucket", "--bucket", $artifactBucket, "--region", $Region)
    } else {
        Run-Aws @(
            "s3api", "create-bucket",
            "--bucket", $artifactBucket,
            "--region", $Region,
            "--create-bucket-configuration", "LocationConstraint=$Region"
        )
    }
    if ($LASTEXITCODE -ne 0) { Fail "Could not create the artifact bucket." }
}

# --- Package and deploy the CloudFormation stack ------------------------- #
Write-Host ""
Write-Host "Packaging template and uploading Lambda code..." -ForegroundColor Yellow
Run-Aws @(
    "cloudformation", "package",
    "--template-file", "template.yaml",
    "--s3-bucket", $artifactBucket,
    "--output-template-file", ".packaged.yaml",
    "--region", $Region
)
if ($LASTEXITCODE -ne 0) { Fail "cloudformation package failed." }

Write-Host ""
Write-Host "Deploying stack (this takes 1-3 minutes)..." -ForegroundColor Yellow
Run-Aws @(
    "cloudformation", "deploy",
    "--template-file", ".packaged.yaml",
    "--stack-name", $StackName,
    "--region", $Region,
    "--capabilities", "CAPABILITY_IAM",
    "--parameter-overrides", "Stage=prod",
    "--no-fail-on-empty-changeset"
)
if ($LASTEXITCODE -ne 0) { Fail "cloudformation deploy failed." }

# --- Read stack outputs -------------------------------------------------- #
Write-Host ""
Write-Host "Reading stack outputs..." -ForegroundColor Yellow
$raw = Run-Aws @(
    "cloudformation", "describe-stacks",
    "--stack-name", $StackName,
    "--region", $Region,
    "--query", "Stacks[0].Outputs",
    "--output", "json"
)
$outputs = $raw | ConvertFrom-Json

$apiUrl     = ($outputs | Where-Object { $_.OutputKey -eq "ApiUrl" }).OutputValue
$websiteUrl = ($outputs | Where-Object { $_.OutputKey -eq "WebsiteUrl" }).OutputValue
$bucket     = ($outputs | Where-Object { $_.OutputKey -eq "BucketName" }).OutputValue

if (-not $apiUrl -or -not $bucket) {
    Fail "Could not read stack outputs. Check the CloudFormation console."
}

# --- Point the frontend at the API and upload it ------------------------- #
if ([string]::IsNullOrWhiteSpace($ApiBase)) { $ApiBase = $apiUrl }
Write-Host "Configuring frontend API base: $ApiBase" -ForegroundColor Yellow
$configContent = "window.API_BASE = `"$ApiBase`";`n"
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText((Join-Path $PWD "frontend\config.js"), $configContent, $utf8NoBom)

Write-Host "Uploading frontend to S3..." -ForegroundColor Yellow
Run-Aws @(
    "s3", "sync", "frontend", "s3://$bucket", "--delete",
    "--cache-control", "no-cache",
    "--region", $Region
)
if ($LASTEXITCODE -ne 0) { Fail "S3 upload failed." }

# The HTML shell and runtime config must always be revalidated.
Run-Aws @(
    "s3", "cp", "frontend\index.html", "s3://$bucket/index.html",
    "--cache-control", "no-cache", "--content-type", "text/html; charset=utf-8",
    "--region", $Region
)
Run-Aws @(
    "s3", "cp", "frontend\config.js", "s3://$bucket/config.js",
    "--cache-control", "no-cache", "--content-type", "application/javascript; charset=utf-8",
    "--region", $Region
)


# --- Done ---------------------------------------------------------------- #
Write-Host ""
Write-Host "============================================================" -ForegroundColor Green
Write-Host " Deployment complete" -ForegroundColor Green
Write-Host "============================================================" -ForegroundColor Green
Write-Host " Open in Chrome : $websiteUrl"
Write-Host " API endpoint   : $apiUrl"
Write-Host " Frontend API   : $ApiBase"
Write-Host " S3 bucket      : $bucket"
Write-Host ""
Write-Host " Delete everything later:"
Write-Host "   python -m awscli s3 rm s3://$bucket --recursive --region $Region"
Write-Host "   python -m awscli cloudformation delete-stack --stack-name $StackName --region $Region"
Write-Host ""

if (Get-Command Start-Process -ErrorAction SilentlyContinue) {
    try { Start-Process $websiteUrl } catch { }
}
exit 0
