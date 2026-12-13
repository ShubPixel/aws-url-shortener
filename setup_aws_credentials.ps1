# setup_aws_credentials.ps1
# Saves AWS credentials for this Windows user so the deployment can run.
#
# Normal AWS account : access key + secret key, no session token.
# AWS Academy Lab    : AWS Details -> "Show AWS CLI credentials" gives
#                      access key, secret key AND session token.
#
# Run:  .\setup_aws_credentials.ps1

$ErrorActionPreference = "Stop"

Write-Host "== AWS credential setup ==" -ForegroundColor Cyan
Write-Host "Paste the values when prompted. Input is hidden where possible."
Write-Host ""

$accessKey = Read-Host "AWS Access Key ID"
$secretKey = Read-Host "AWS Secret Access Key"
$token     = Read-Host "AWS Session Token (press Enter if you do not have one)"

$region = Read-Host "Region (press Enter for us-east-1)"
if ([string]::IsNullOrWhiteSpace($region)) { $region = "us-east-1" }

if ([string]::IsNullOrWhiteSpace($accessKey) -or [string]::IsNullOrWhiteSpace($secretKey)) {
    Write-Host "Access key and secret key are required." -ForegroundColor Red
    exit 1
}

$awsDir = Join-Path $env:USERPROFILE ".aws"
New-Item -ItemType Directory -Force -Path $awsDir | Out-Null

$credLines = @(
    "[default]",
    "aws_access_key_id = $accessKey",
    "aws_secret_access_key = $secretKey"
)
if (-not [string]::IsNullOrWhiteSpace($token)) {
    $credLines += "aws_session_token = $token"
}
Set-Content -Path (Join-Path $awsDir "credentials") -Value $credLines -Encoding ascii

$configLines = @(
    "[default]",
    "region = $region",
    "output = json"
)
Set-Content -Path (Join-Path $awsDir "config") -Value $configLines -Encoding ascii

Write-Host ""
Write-Host "Saved to $awsDir" -ForegroundColor Green
Write-Host "Verifying identity..." -ForegroundColor Yellow
python -m awscli sts get-caller-identity
