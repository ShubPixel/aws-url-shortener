# Called by both deployment scripts, which supply Run-Aws.
function Publish-Frontend {
    param([string]$Bucket, [string]$Region, [string]$ApiBase)

    $ErrorActionPreference = "Stop"
    $endpoint = [Uri]$ApiBase
    if (-not $Bucket -or -not $endpoint.IsAbsoluteUri -or $endpoint.Scheme -ne "https" -or
        $endpoint.UserInfo -or $endpoint.Query -or $endpoint.Fragment) {
        throw "Provide a bucket and a public HTTPS API base without credentials, query or fragment."
    }

    # The website bucket is public. Only stage known assets, never a whole checkout.
    $assets = @(
        "index.html", "app.js", "alpine.css", "styles.css", "aws-logo.png",
        "lake.jpg", "manrope.ttf", "OFL.txt"
    )
    $stage = Join-Path ([IO.Path]::GetTempPath()) ("shortener-" + [guid]::NewGuid())
    New-Item -ItemType Directory -Path $stage | Out-Null
    try {
        foreach ($name in $assets) {
            $path = Join-Path $PSScriptRoot "frontend\$name"
            $file = Get-Item -LiteralPath $path
            if ($file.PSIsContainer -or $file.LinkType) { throw "Expected a regular file: $name" }
            Copy-Item -LiteralPath $path -Destination $stage
        }

        $config = "window.API_BASE = " + (ConvertTo-Json $endpoint.AbsoluteUri.TrimEnd("/") -Compress) + ";`n"
        [IO.File]::WriteAllText((Join-Path $stage "config.js"), $config, [Text.UTF8Encoding]::new($false))

        Run-Aws @("s3", "sync", $stage, "s3://$Bucket", "--no-follow-symlinks",
                  "--cache-control", "no-cache", "--region", $Region, "--only-show-errors")
        if ($LASTEXITCODE -ne 0) { throw "S3 upload failed." }

        # Always refresh the shell and runtime config, even on a same-size edit.
        foreach ($name in @("index.html", "config.js")) {
            $type = if ($name -eq "index.html") { "text/html" } else { "application/javascript" }
            Run-Aws @("s3", "cp", (Join-Path $stage $name), "s3://$Bucket/$name",
                      "--cache-control", "no-cache", "--content-type", "$type; charset=utf-8",
                      "--region", $Region, "--only-show-errors")
            if ($LASTEXITCODE -ne 0) { throw "Could not upload $name." }
        }
    } finally {
        Remove-Item -LiteralPath $stage -Recurse -Force
    }
}
