# Attaches a custom domain to an already-deployed URL Shorter stack.
#
# What it creates:
#   * ACM certificate for <domain> and www.<domain> (DNS validated, free)
#   * API Gateway custom domain  ->  https://<domain>/<code>   (short links)
#   * CloudFront distribution    ->  https://www.<domain>      (the app)
#   * Route 53 alias records for both names
#   * Re-uploads frontend/config.js so the UI calls the custom domain
#
# The domain must already be registered and have a Route 53 hosted zone
# (Route 53 Domains creates the zone automatically).
#
# Usage:
#   .\setup_custom_domain.ps1 -Domain cloverurl.com

param(
    [Parameter(Mandatory = $true)][string]$Domain,
    [string]$StackName = "url-shorter",
    [string]$Region = "us-east-1",
    [string]$AppSubdomain = "www"
)

$ErrorActionPreference = "Continue"
Set-Location $PSScriptRoot

function Fail($message) {
    Write-Host ""
    Write-Host "ERROR: $message" -ForegroundColor Red
    Write-Host ""
    exit 1
}

$AwsCmd = "aws"
$AwsPrefix = @()
if (-not (Get-Command aws -ErrorAction SilentlyContinue)) {
    $AwsCmd = "python"
    $AwsPrefix = @("-m", "awscli")
}
function Run-Aws {
    param([string[]]$Arguments)
    & $AwsCmd @AwsPrefix @Arguments
}
function Aws-Json {
    param([string[]]$Arguments)
    $raw = Run-Aws ($Arguments + @("--output", "json")) 2>&1
    if ($LASTEXITCODE -ne 0) { return $null }
    return ($raw -join "`n") | ConvertFrom-Json
}

$AppDomain = "$AppSubdomain.$Domain"
Write-Host "== Custom domain setup ==" -ForegroundColor Cyan
Write-Host "Apex (short links): https://$Domain"
Write-Host "App  (website)    : https://$AppDomain"
Write-Host ""

# --- Locate the Route 53 hosted zone ------------------------------------- #
$zoneId = (Run-Aws @("route53", "list-hosted-zones-by-name", "--dns-name", $Domain, "--query", "HostedZones[?Name=='$Domain.'].Id", "--output", "text")) 2>&1
$zoneId = ("$zoneId" -replace "/hostedzone/", "").Trim()
if ([string]::IsNullOrWhiteSpace($zoneId) -or $zoneId -eq "None") {
    Fail "No Route 53 hosted zone found for $Domain. Register the domain first (Route 53 Domains creates the zone)."
}
Write-Host "Hosted zone: $zoneId" -ForegroundColor Green

function Add-AliasRecord($name, $targetDns, $targetZone) {
    $body = @{
        Comment = "URL Shorter alias for $name"
        Changes = @(@{
            Action = "UPSERT"
            ResourceRecordSet = @{
                Name = $name
                Type = "A"
                AliasTarget = @{
                    HostedZoneId = $targetZone
                    DNSName = $targetDns
                    EvaluateTargetHealth = $false
                }
            }
        })
    } | ConvertTo-Json -Depth 8
    $tmp = Join-Path $env:TEMP "r53-alias-$([guid]::NewGuid().ToString('N')).json"
    [System.IO.File]::WriteAllText($tmp, $body, (New-Object System.Text.UTF8Encoding($false)))
    Run-Aws @("route53", "change-resource-record-sets", "--hosted-zone-id", $zoneId, "--change-batch", "file://$tmp") *> $null
    $code = $LASTEXITCODE
    Remove-Item $tmp -Force -ErrorAction SilentlyContinue
    return ($code -eq 0)
}

# --- ACM certificate (must live in us-east-1 for CloudFront) ------------- #
Write-Host ""
Write-Host "Requesting ACM certificate..." -ForegroundColor Yellow
$existing = @(Aws-Json @("acm", "list-certificates", "--region", "us-east-1", "--query", "CertificateSummaryList[?DomainName=='$Domain']"))
$certArn = $null
if ($existing.Count -gt 0 -and $existing[0]) {
    $certArn = $existing[0].CertificateArn
    Write-Host "Reusing certificate: $certArn"
} else {
    $req = Aws-Json @(
        "acm", "request-certificate",
        "--domain-name", $Domain,
        "--subject-alternative-names", $AppDomain,
        "--validation-method", "DNS",
        "--region", "us-east-1"
    )
    if (-not $req) { Fail "Could not request the ACM certificate." }
    $certArn = $req.CertificateArn
    Write-Host "Created certificate: $certArn"
}

# Publish the DNS validation records.
$cert = Aws-Json @("acm", "describe-certificate", "--certificate-arn", $certArn, "--region", "us-east-1")
$validationRecords = @()
foreach ($opt in $cert.Certificate.DomainValidationOptions) {
    if ($opt.ResourceRecord -and $opt.ResourceRecord.Name) { $validationRecords += $opt.ResourceRecord }
}
if ($validationRecords.Count -gt 0) {
    $changes = @()
    foreach ($rec in $validationRecords) {
        $changes += @{
            Action = "UPSERT"
            ResourceRecordSet = @{
                Name = $rec.Name
                Type = $rec.Type
                TTL = 300
                ResourceRecords = @(@{ Value = $rec.Value })
            }
        }
    }
    $body = @{ Comment = "ACM validation for $Domain"; Changes = $changes } | ConvertTo-Json -Depth 8
    $tmp = Join-Path $env:TEMP "r53-acm-$([guid]::NewGuid().ToString('N')).json"
    [System.IO.File]::WriteAllText($tmp, $body, (New-Object System.Text.UTF8Encoding($false)))
    Run-Aws @("route53", "change-resource-record-sets", "--hosted-zone-id", $zoneId, "--change-batch", "file://$tmp") *> $null
    Remove-Item $tmp -Force -ErrorAction SilentlyContinue
}

Write-Host "Waiting for the certificate to be issued (usually 1-5 minutes)..." -ForegroundColor Yellow
for ($i = 0; $i -lt 60; $i++) {
    Start-Sleep -Seconds 10
    $cert = Aws-Json @("acm", "describe-certificate", "--certificate-arn", $certArn, "--region", "us-east-1")
    $status = $cert.Certificate.Status
    Write-Host "  certificate status: $status"
    if ($status -eq "ISSUED") { break }
    if ($status -eq "FAILED") { Fail "Certificate validation failed. Check the ACM console." }
}
if ($cert.Certificate.Status -ne "ISSUED") { Fail "Timed out waiting for the certificate." }

# --- Stack outputs -------------------------------------------------------- #
$outputs = Aws-Json @("cloudformation", "describe-stacks", "--stack-name", $StackName, "--region", $Region, "--query", "Stacks[0].Outputs")
function Output-Value($key) { ($outputs | Where-Object { $_.OutputKey -eq $key }).OutputValue }
$apiId      = Output-Value "ApiId"
$websiteUrl = Output-Value "WebsiteUrl"
$bucket     = Output-Value "BucketName"
if (-not $apiId) { Fail "Stack output ApiId missing - redeploy the stack with the latest template.yaml." }

# --- API Gateway custom domain (short links) ----------------------------- #
Write-Host ""
Write-Host "Creating API Gateway custom domain..." -ForegroundColor Yellow
$dom = Aws-Json @(
    "apigatewayv2", "create-domain-name",
    "--domain-name", $Domain,
    "--domain-name-configurations", "CertificateArn=$certArn,EndpointType=REGIONAL,SecurityPolicy=TLS_1_2",
    "--region", $Region
)
if (-not $dom) {
    # Already exists -> look it up instead.
    $dom = Aws-Json @("apigatewayv2", "get-domain-name", "--domain-name", $Domain, "--region", $Region)
}
if (-not $dom) { Fail "Could not create the API Gateway custom domain." }
$apiTargetDns  = $dom.DomainNameConfigurations[0].ApiGatewayDomainName
$apiTargetZone = $dom.DomainNameConfigurations[0].HostedZoneId
Write-Host "API target: $apiTargetDns"

Run-Aws @(
    "apigatewayv2", "create-api-mapping",
    "--domain-name", $Domain,
    "--api-id", $apiId,
    "--stage", '$default',
    "--region", $Region
) *> $null
if ($LASTEXITCODE -ne 0) { Write-Host "  (mapping already exists - continuing)" -ForegroundColor DarkYellow }

if (-not (Add-AliasRecord $Domain $apiTargetDns $apiTargetZone)) {
    Fail "Could not create the Route 53 alias for $Domain."
}
Write-Host "Apex record -> API Gateway" -ForegroundColor Green

# --- CloudFront distribution for the S3 website (HTTPS app) ------------- #
Write-Host ""
Write-Host "Creating CloudFront distribution for the app..." -ForegroundColor Yellow
$originHost = ([System.Uri]$websiteUrl).Host

$distConfig = @{
    CallerReference = "url-shorter-$Domain-$([DateTime]::UtcNow.Ticks)"
    Comment = "URL Shorter frontend for $Domain"
    Enabled = $true
    HttpVersion = "http2"
    IsIPV6Enabled = $true
    PriceClass = "PriceClass_100"
    Aliases = @{ Quantity = 1; Items = @($AppDomain) }
    DefaultRootObject = "index.html"
    Origins = @{
        Quantity = 1
        Items = @(@{
            Id = "s3-website"
            DomainName = $originHost
            OriginPath = ""
            CustomOriginConfig = @{
                HTTPPort = 80
                HTTPSPort = 443
                OriginProtocolPolicy = "http-only"
                OriginSslProtocols = @{ Quantity = 1; Items = @("TLSv1.2") }
                OriginReadTimeout = 30
                OriginKeepaliveTimeout = 5
            }
        })
    }
    DefaultCacheBehavior = @{
        TargetOriginId = "s3-website"
        ViewerProtocolPolicy = "redirect-to-https"
        AllowedMethods = @{ Quantity = 2; Items = @("GET", "HEAD") }
        CachedMethods = @{ Quantity = 2; Items = @("GET", "HEAD") }
        Compress = $true
        SmoothStreaming = $false
        MinTTL = 0
        DefaultTTL = 3600
        MaxTTL = 86400
        ForwardedValues = @{
            QueryString = $false
            Cookies = @{ Forward = "none" }
            Headers = @{ Quantity = 0 }
        }
    }
    ViewerCertificate = @{
        ACMCertificateArn = $certArn
        SSLSupportMethod = "sni-only"
        MinimumProtocolVersion = "TLSv1.2_2021"
        Certificate = $certArn
        CertificateSource = "acm"
    }
    Restrictions = @{
        GeoRestriction = @{ RestrictionType = "none"; Quantity = 0 }
    }
}

$configPath = Join-Path $env:TEMP "cf-$([guid]::NewGuid().ToString('N')).json"
[System.IO.File]::WriteAllText($configPath, ($distConfig | ConvertTo-Json -Depth 12), (New-Object System.Text.UTF8Encoding($false)))

$dist = Aws-Json @("cloudfront", "create-distribution", "--distribution-config", "file://$configPath")
Remove-Item $configPath -Force -ErrorAction SilentlyContinue
if (-not $dist) { Fail "Could not create the CloudFront distribution." }
$distId  = $dist.Distribution.Id
$distDns = $dist.Distribution.DomainName
Write-Host "Distribution $distId -> $distDns"

Write-Host "Waiting for CloudFront to deploy (5-15 minutes)..." -ForegroundColor Yellow
for ($i = 0; $i -lt 90; $i++) {
    Start-Sleep -Seconds 20
    $d = Aws-Json @("cloudfront", "get-distribution", "--id", $distId)
    $st = $d.Distribution.Status
    Write-Host "  distribution status: $st"
    if ($st -eq "Deployed") { break }
}
$d = Aws-Json @("cloudfront", "get-distribution", "--id", $distId)
if ($d.Distribution.Status -ne "Deployed") { Fail "Timed out waiting for CloudFront." }

# CloudFront's public hosted zone id is fixed and global.
$cfHostedZone = "Z2FDTNDATAQYW2"
if (-not (Add-AliasRecord $AppDomain $distDns $cfHostedZone)) {
    Fail "Could not create the Route 53 alias for $AppDomain."
}
Write-Host "www record -> CloudFront" -ForegroundColor Green

# --- Point the frontend at the custom API domain ------------------------- #
Write-Host ""
Write-Host "Updating frontend/config.js..." -ForegroundColor Yellow
$configContent = "window.API_BASE = `"https://$Domain`";`n"
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText((Join-Path $PWD "frontend\config.js"), $configContent, $utf8NoBom)
Run-Aws @("s3", "sync", "frontend", "s3://$bucket", "--delete", "--region", $Region)
if ($LASTEXITCODE -ne 0) { Fail "S3 upload failed." }

Write-Host ""
Write-Host "============================================================" -ForegroundColor Green
Write-Host " Custom domain is live" -ForegroundColor Green
Write-Host "============================================================" -ForegroundColor Green
Write-Host " App (HTTPS)        : https://$AppDomain"
Write-Host " Short links (HTTPS): https://$Domain/<code>"
Write-Host " API                : https://$Domain"
Write-Host ""
Write-Host "DNS can take a few minutes to propagate."
