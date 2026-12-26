# URL Shorter — AWS Serverless

Create short links and track clicks with an AWS serverless backend and an Alpine glass dashboard.

[Presentation (PDF)](URL_Shorter_Presentation.pdf) · [PowerPoint](URL_Shorter_Presentation.pptx)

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

## How short links work

The local server uses `http://localhost:8000`. On AWS, the API Gateway endpoint
or a configured custom domain serves short links such as `https://s.example.com/aB3xK`.
The domains in these instructions are examples. Use the URLs from your deployment.

`GET /{code}` returns a `302` redirect to the original URL. The AWS handler
recognizes existing short links on the same host and returns them unchanged.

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
`frontend/config.js`. Deployment generates a separate copy for S3.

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

Keep credentials outside the repository. Prefer temporary credentials and a
least-privilege AWS CLI profile. If your CLI is already configured, skip the helper.

For a new local default profile, run:

```powershell
python setup_aws_credentials.py
```

The `.cmd` and `.ps1` launchers use the same Python helper. It hides all key
and token prompts and writes to `~/.aws/credentials` and `~/.aws/config`.
It asks before replacing existing files. To keep other profiles, cancel and
use the AWS CLI to manage your profile instead.

**AWS Academy Learner Lab**

1. Open the lab → **AWS Details** → **AWS CLI: Show**
2. Copy the access key, secret key **and session token**
3. Run `python setup_aws_credentials.py` and paste all three
4. Use region `us-east-1`

The helper verifies access without printing the account identity.

> Academy credentials expire after a few hours. If deployment suddenly returns
> `ExpiredToken`, refresh the credentials and run `.\deploy.cmd` again.

### 2.3 Deploy

```powershell
.\deploy.cmd
```

`deploy.cmd` runs PowerShell with `-ExecutionPolicy Bypass` for that process.

The script will:

1. Validate credentials
2. Create an S3 artifact bucket and upload the three Lambda packages
3. Deploy a CloudFormation stack with DynamoDB, API Gateway, Lambdas, S3, and a CloudWatch alarm
4. Generate `config.js` in a temporary folder with the stack's API URL or `-ApiBase`
5. Upload only the files listed in `publish_frontend.ps1` and the generated config to S3
6. Print and open the public website URL

Deployment output includes resource URLs that can contain an AWS account ID.
Keep the output private. The website, its assets and the API base are public.
Never put keys, tokens or private query strings in those files or URLs.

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
| `AccessDenied` during deploy | Review the denied operation and grant only the required permissions |
| Website shows 403 | Check the static website bucket policy |
| Website loads but “API unreachable” | Check the deployed `config.js` and the API deployment |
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
- Never commit credentials, `.env` files, databases, AWS output, or logs. Review
  `git diff --cached` before pushing. Ignore rules do not protect tracked files.
- The database stores full destination URLs. Anyone with a short link can see
  its destination. Avoid signed links, password resets and other private URLs.
- The upload list applies to new uploads. Check existing S3 objects separately.
  Keep Lambda folders free of local data; CloudFormation packages their contents.
- Input: URLs are validated (scheme + host + length) before storage.
- Open redirects are inherent to URL shorteners; for production add a domain
  allow-list, authentication on `POST /shorten`, API Gateway throttling, and WAF.
- The S3 bucket is intentionally public-read for static hosting. Short links
  are HTTPS through API Gateway. A branded HTTPS dashboard would need a custom
  domain and CloudFront.

See **REPORT.md** for the full assignment write-up (architecture, testing,
cost analysis, future scope).
