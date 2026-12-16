# URL Shorter — AWS Serverless

Create short links and track clicks with an AWS serverless backend and an Alpine glass dashboard.

[Live demo](https://s.zyv.abrdns.com/) · [Presentation (PDF)](URL_Shorter_Presentation.pdf) · [PowerPoint](URL_Shorter_Presentation.pptx)

![Alpine dashboard showing masked recent links and click counts](website_screenshot.png)

- **Local mode** runs instantly in Chrome at `http://localhost:8000` (zero dependencies).
- **AWS mode** deploys the same frontend + API to a public link with one command.

```
Browser (S3 static website)
   │  POST /shorten
   ▼
API Gateway (HTTP API)
   ├── Lambda: create_short_url ──► DynamoDB (url-shortener)
   ├── Lambda: redirect         ──► DynamoDB
   └── Lambda: list_links       ──► DynamoDB (GSI: links-by-date)
```

---

## Live deployment

| Item | Value |
|---|---|
| **Dashboard** | https://s.zyv.abrdns.com/ (redirects to the S3 website) |
| **API endpoint** | https://s.zyv.abrdns.com |
| Region | us-east-1 (N. Virginia) |
| CloudFormation stack | `url-shorter` |

### Why links are direct

Everything is served by this project's own AWS resources. When you shorten a
link, the API returns a URL on our own short hostname:

```
https://s.zyv.abrdns.com/{code}
```

Clicking it goes straight to our `GET /{code}` Lambda, which responds with a
`302` to the original URL. No third-party shortener is involved.

The short hostname `s.zyv.abrdns.com` is a free DNS zone that CNAMEs to an API
Gateway custom domain backed by a free ACM certificate. The code itself is
**5 characters**, so a link is only about 30 characters — shorter than a typical
long URL. Every valid URL is shortened, even a fairly short one. The only
exception is a link that already belongs to this service: pasting one of our own
short links returns it unchanged instead of shortening it a second time.

---

## Folder layout

```
url-shorter/
├── local_server.py              # Local API + static server (Python stdlib only)
├── run_local.ps1                # Starts local_server.py
├── deploy.ps1                   # Builds + deploys everything to AWS
├── template.yaml                # AWS SAM template (all cloud resources)
├── backend/
│   ├── create_short_url/lambda_function.py
│   ├── redirect/lambda_function.py
│   └── list_links/lambda_function.py
├── frontend/
│   ├── index.html
│   ├── alpine.css
│   ├── app.js
│   └── config.js                # API base URL (empty = same origin / local)
├── REPORT.md                    # Ready-to-submit project report
└── data/shortener.db            # Created automatically in local mode
```

---

## 1. Run locally (works right now, no AWS account needed)

Requirements: **Python 3.10+** (3.12 recommended). Run the commands from the
repository root. For SQLite mode, keep `window.API_BASE = "";` in
`frontend/config.js`. Deployment replaces it with the AWS endpoint.

### Option A — one command

```powershell
.\run_local.ps1
```

### Option B — direct

```powershell
python local_server.py
```

Then open **http://localhost:8000** in Chrome.

What you get:
- Shorten form, copy button, click counter
- Recent links show counts and dates to everyone. Only the creating tab shows
  the URLs and copy/open controls. A direct reload can recover this tab's links
  via a 30-second sessionStorage handoff. A fresh visit starts masked.
  `GET /api/links` returns a random `stats_id`, date and click count per row,
  never a redirect code or destination. Previously shared short links still work.
- Same API contract as the AWS deployment
- Data stored in `data/shortener.db`

Stop the server with `Ctrl+C`.

### Verify the API from PowerShell

```powershell
# Create a short link
$body = @{ url = "https://www.wikipedia.org/wiki/URL_shortening" } | ConvertTo-Json
$r = Invoke-RestMethod -Uri http://localhost:8000/shorten -Method Post `
       -ContentType "application/json" -Body $body
$r | ConvertTo-Json

# Inspect the redirect (302 + Location header)
curl.exe -s -D - -o NUL "http://localhost:8000/$($r.code)"

# List links
Invoke-RestMethod http://localhost:8000/api/links | ConvertTo-Json -Depth 5
```

> **PowerShell quoting tip:** do not use `curl.exe ... --json '{"url":"..."}'`.
> PowerShell strips the inner double quotes before curl sees them. Use
> `Invoke-RestMethod` (above) or put the JSON in a file and use
> `--data-binary "@body.json"`.

---

## 2. Deploy to AWS (public link)

### 2.1 Install the AWS CLI (one time)

Check for the Python AWS CLI:

```powershell
python -m awscli --version
```

Install it if needed:

```powershell
python -m pip install --user awscli
```

> You can optionally install the official installer with
> `winget install Amazon.AWSCLI`, but it is not required — the deployment uses
> `python -m awscli` and CloudFormation directly (no SAM CLI needed).

### 2.2 Configure credentials

**Normal AWS account**

1. AWS Console → IAM → Users → your user → **Security credentials**
2. **Create access key** → choose **Command Line Interface (CLI)**
3. Run the helper (recommended — this works even when PowerShell scripts are blocked):

```powershell
python setup_aws_credentials.py
```

You can also double-click **`setup_aws_credentials.cmd`**.

It asks for the access key, secret key, optional session token, and region, then
saves them to `~/.aws/credentials`.

> If your PowerShell execution policy is `Restricted`,
> `.\setup_aws_credentials.ps1` will be refused. Use the Python helper or the
> `.cmd` launcher instead.

Or use the CLI directly:

```powershell
python -m awscli configure
```

**AWS Academy Learner Lab**

1. Open the lab → **AWS Details** → **AWS CLI: Show**
2. Copy the access key, secret key **and session token**
3. Run `python setup_aws_credentials.py` and paste all three
4. Use region `us-east-1`

Check it works:

```powershell
python -m awscli sts get-caller-identity
```

> Academy credentials expire after a few hours. If deployment suddenly returns
> `ExpiredToken`, refresh the credentials and run `.\deploy.cmd` again.

### 2.3 Deploy

```powershell
.\deploy.cmd
```

`deploy.cmd` runs PowerShell with `-ExecutionPolicy Bypass`, so it works even on
this machine's `Restricted` policy. You can also double-click it.

The script will:

1. Validate credentials
2. Create an S3 artifact bucket and upload the three Lambda packages
3. Deploy a CloudFormation stack with DynamoDB, API Gateway, Lambdas, S3, and a CloudWatch alarm
4. Write the API base (default: the stack's API URL, or `-ApiBase` when set) into `frontend/config.js`
5. Upload the frontend to S3
6. Print and open the public website URL

At the end you will see something like:

```
Deployment complete
 Open in Chrome : http://url-shorter-123456789012-us-east-1.s3-website-us-east-1.amazonaws.com
 API endpoint   : https://abc123xyz.execute-api.us-east-1.amazonaws.com
 Frontend API   : https://abc123xyz.execute-api.us-east-1.amazonaws.com
```

Use the **Website URL** in Chrome. To use the short hostname, pass the custom
domain explicitly:

```powershell
.\deploy.ps1 -Region us-east-1 -ApiBase "https://s.example.com"
```

Short links then look like `https://s.example.com/aB3xK`.


### 2.4 Deploy to a different region / stack name

```powershell
.\deploy.cmd -Region us-east-1 -StackName my-url-shorter
```

---

## 3. API reference

| Method | Path | Body / params | Success response |
|---|---|---|---|
| `POST` | `/shorten` | `{"url":"https://..."}` | `201` with `short_url`, `code`, `original_url`, `stats_id`, `created_at` |
| `GET` | `/` | — | `302` to the S3 dashboard on AWS |
| `GET` | `/{code}` | — | `302` with `Location: <original url>` |
| `GET` | `/api/links` | — | `200` `{"items":[...],"count","total_clicks"}` |

Error responses:

| Status | When |
|---|---|
| `400` | Missing / malformed URL, invalid JSON |
| `404` | Unknown short code |
| `500` | Database or code-generation failure |

Validation rules: must start with `http://` or `https://`, must contain a host,
maximum 2048 characters.

---

## 4. How it works

### Short code generation

- Alphabet: `a–z A–Z 0–9` (base62)
- Length: 5 characters (916,132,832 combinations)
- Uses `secrets.choice` (cryptographically strong randomness)
- Collision safety: DynamoDB conditional write (`attribute_not_exists`); retry up to 5 times

### Redirect and click counting

- `302 Found` (not `301`) so browsers re-request the link and every click is counted
- Click increment uses DynamoDB `ADD clicks :one` — atomic, no lost updates

### Data model (`url-shortener` table)

| Attribute | Type | Role |
|---|---|---|
| `short_code` | String | Partition key |
| `stats_id` | String | Random ID for matching statistics to a link in the creating tab |
| `entity` | String | Constant `LINK`, GSI partition key |
| `created_at` | String (ISO-8601) | GSI sort key |
| `original_url` | String | Destination |
| `clicks` | Number | Click counter |

GSI `links-by-date` = (`entity`, `created_at`) → newest-first listing without a table scan.

---

## 5. Troubleshooting

| Symptom | Cause / fix |
|---|---|
| `python` not found | Install Python from python.org and select “Add to PATH” |
| `Port 8000 already in use` | Another copy is running. `Get-Process python \| Stop-Process` or `$env:PORT=8001; python local_server.py` |
| `aws` / `sam` not recognized | Install via winget, then reopen the terminal |
| `No valid AWS credentials` | Run `aws configure` |
| `AccessDenied` during deploy | The IAM user lacks permissions; use an admin user for the lab |
| Website shows 403 | Check the static website bucket policy |
| Website loads but “API unreachable” | Check `frontend/config.js` and the API deployment |
| Browser blocks the request (CORS) | CORS is enabled in the template; confirm the deployed stage is `$default` |
| Lambda errors | CloudWatch → Log groups → `/aws/lambda/url-shorter-*` |

---

## 6. Cleanup (avoid charges)

```powershell
python -m awscli s3 rm s3://url-shorter-<ACCOUNT_ID>-<REGION> --recursive
python -m awscli cloudformation delete-stack --stack-name url-shorter --region us-east-1
```

Deleting the stack removes the API, Lambdas, DynamoDB table, S3 bucket and alarm.
S3 buckets must be empty before CloudFormation can delete them, hence the first command.

Expected cost for a demo: **$0** within the AWS Free Tier. Set an AWS Budgets
alarm at $1 as a safety net.

---

## 7. Security notes

- IAM: each Lambda has scoped DynamoDB permissions (via `DynamoDBCrudPolicy`).
- Secrets: never commit `.aws/credentials`; this project contains none.
- Input: URLs are validated (scheme + host + length) before storage.
- Open redirects are inherent to URL shorteners; for production add a domain
  allow-list, authentication on `POST /shorten`, API Gateway throttling, and WAF.
- The S3 bucket is intentionally public-read for static hosting. Short links
  are HTTPS through API Gateway. A branded HTTPS dashboard would need a custom
  domain (and CloudFront, currently blocked until AWS verifies the account).

See **REPORT.md** for the full assignment write-up (architecture, testing,
cost analysis, future scope).
