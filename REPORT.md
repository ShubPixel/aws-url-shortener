# Project Report — URL Shorter on AWS

**Course:** Cloud Computing / AWS Laboratory
**Project title:** URL Shorter — A Serverless URL Shortening Service on AWS
**Student name:** ______________________
**Roll number:** ______________________
**Date:** ______________________

---

## Abstract

URL Shorter is a web application that converts long web addresses into short,
shareable links and tracks how many times each link is opened. The system is
built entirely on managed AWS services using a serverless architecture:
an S3 static website provides the user interface, API Gateway exposes the HTTP
API, AWS Lambda performs all business logic, and Amazon DynamoDB stores the
link mappings. The design requires no server administration, scales
automatically, and remains within the AWS Free Tier for typical academic use.

---

## 1. Problem statement

Long URLs are difficult to share, print, and remember. They often exceed
message-length limits and break when copied across applications. A URL
shortener solves this by mapping a long URL to a short, stable identifier that
redirects the browser to the original destination. The objective of this
project is to implement such a service on AWS and demonstrate the use of
serverless cloud services for a real-world application.

## 2. Objectives

1. Design a scalable, serverless architecture on AWS.
2. Generate unique short codes and persist the mapping in DynamoDB.
3. Redirect users from the short link to the original URL.
4. Count and display clicks per link.
5. Provide a browser-based interface usable in Chrome.
6. Keep the solution within the AWS Free Tier.
7. Document deployment, testing, and cost.

## 3. Scope

In scope:
- Creating short links from valid `http`/`https` URLs
- Redirecting short links to their destinations
- Click counting
- A dashboard listing recent links
- Local development mode and cloud deployment

Out of scope (future work):
- User accounts and authentication
- Custom aliases chosen by users
- Link expiration and analytics dashboards
- Native mobile applications

---

## 4. System architecture

```
                        â”Œâ”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”
                        │        User's Browser        │
                        │           (Chrome)           │
                        └──────────────┬───────────────┘
                                       │
                    1. Load UI         │  2. POST /shorten
                                       ▼
                        â”Œâ”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”
                        │   Amazon S3 Static Website   │
                        │   index.html / app.js / css  │
                        └──────────────┬───────────────┘
                                       │ 3. HTTPS API call
                                       ▼
                        â”Œâ”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”
                        │  Amazon API Gateway (HTTP)   │
                        │  POST /shorten               │
                        │  GET  /{code}                │
                        │  GET  /api/links             │
                        └──────────────┬───────────────┘
                                       │ Lambda proxy integration
                    â”Œâ”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”¼â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”
                    ▼                  ▼                  ▼
          â”Œâ”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â” â”Œâ”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â” â”Œâ”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”
          │ Lambda: create  │ │ Lambda: redirect│ │ Lambda: list    │
          │ _short_url      │ │                 │ │ _links          │
          └────────┬────────┘ └────────┬────────┘ └────────┬────────┘
                   │                   │                   │
                   └───────────────────┼───────────────────┘
                                       ▼
                        â”Œâ”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”
                        │        Amazon DynamoDB       │
                        │  table: url-shortener        │
                        │  PK: short_code              │
                        │  GSI: links-by-date          │
                        └──────────────────────────────┘

          CloudWatch: logs + error alarm for every Lambda
          IAM: least-privilege execution roles
```

### Request flow

1. The user opens the S3-hosted page in Chrome.
2. The page sends `POST /shorten` with the long URL as JSON.
3. API Gateway invokes `create_short_url`.
4. The function validates the URL, generates a 5-character base62 code, and
   writes the item to DynamoDB using a conditional put.
5. The API returns the short URL.
6. When the short URL is opened, `GET /{code}` invokes `redirect`, which reads
   the mapping, atomically increments `clicks`, and returns `302` with a
   `Location` header.
7. The dashboard calls `GET /api/links` to display recent links and totals.

---

## 5. AWS services used

| Service | Purpose | Justification |
|---|---|---|
| Amazon S3 | Static website hosting | Durable, cheap object storage with built-in website hosting; no server needed |
| Amazon API Gateway (HTTP API) | Public HTTP endpoint, routing, CORS | Managed, scales automatically, cheaper than REST API |
| AWS Lambda | Business logic | Serverless compute; pay only per request; no patching |
| Amazon DynamoDB | Link persistence | Fully managed NoSQL, single-digit-ms latency, on-demand capacity |
| AWS IAM | Permissions | Scoped execution roles for each function |
| Amazon CloudWatch | Logs, metrics, alarm | Observability with no extra setup |
| AWS CloudFormation / SAM | Infrastructure as code | Reproducible one-command deployment |

---

## 6. Data model

Table: `url-shortener`

| Attribute | Type | Key / role | Example |
|---|---|---|---|
| `short_code` | String | Partition key | `aB3xK` |
| `stats_id` | String | Independent random ID for public statistics | `ae48c22594003deabba57112f90b910c` |
| `entity` | String | GSI partition key (constant) | `LINK` |
| `created_at` | String | GSI sort key (ISO-8601 UTC) | `2026-12-04T04:44:05+00:00` |
| `original_url` | String | Payload | `https://www.wikipedia.org/...` |
| `clicks` | Number | Counter | `1` |

Global Secondary Index: `links-by-date` on (`entity`, `created_at`), projection
`ALL`. This allows the dashboard to read the newest links in descending order
without scanning the table.

Example item:

```json
{
  "short_code": "aB3xK",
  "stats_id": "ae48c22594003deabba57112f90b910c",
  "entity": "LINK",
  "original_url": "https://www.wikipedia.org/wiki/URL_shortening",
  "created_at": "2026-12-04T04:44:05+00:00",
  "clicks": 1
}
```

---

## 7. API design

| Method | Path | Request | Response |
|---|---|---|---|
| `POST` | `/shorten` | `{"url": "https://..."}` | `201` + short URL JSON |
| `GET` | `/{code}` | path parameter | `302` + `Location` header |
| `GET` | `/api/links` | — | `200` + statistics for the 20 newest links + totals |
| `GET` | `/` | — | `302` to the dashboard on AWS |

The public list returns only `stats_id`, `created_at` and `clicks` for each
row. The creating tab matches those IDs to its own creation responses. Other
rows show masked URLs and no copy or open controls. A shared short URL still
redirects normally.

Example successful creation:

```json
{
  "short_url": "https://s.zyv.abrdns.com/aB3xK",
  "code": "aB3xK",
  "stats_id": "ae48c22594003deabba57112f90b910c",
  "created_at": "2026-12-04T04:44:05+00:00",
  "original_url": "https://www.wikipedia.org/wiki/URL_shortening"
}
```

Error contract:

| Status | Meaning |
|---|---|
| 400 | Invalid JSON, missing URL, or URL fails validation |
| 404 | Short code does not exist |
| 500 | Database failure or exhausted code retries |

---

## 8. Implementation details

### 8.1 Short-code generation

- Base62 alphabet (`a-z`, `A-Z`, `0-9`), length 5.
- Capacity: 62^5 = 916,132,832 (~916 million) codes.
- `secrets.choice` is used instead of `random.choice` so codes are not
  predictable.
- Collisions are handled with a DynamoDB conditional write:

```python
table.put_item(
    Item={...},
    ConditionExpression="attribute_not_exists(short_code)",
)
```

If the condition fails, the function retries with a new code (maximum 5
attempts), then returns HTTP 500.

### 8.2 URL validation

A URL is accepted only if:
- it is a non-empty string,
- it is at most 2048 characters,
- its scheme is `http` or `https`,
- it has a network location (host).

This blocks `javascript:`, `data:`, and malformed inputs.

### 8.3 Redirect strategy

`302 Found` is used deliberately. A `301 Moved Permanently` would be cached by
the browser, meaning repeat visits would skip the API and clicks would be
undercounted. `302` ensures every click reaches Lambda.

### 8.4 Link format and short inputs

Generated links use this project's own short hostname, for example:

```
https://s.zyv.abrdns.com/aB3xK
```

The code is 5 base62 characters, and clicks go directly to our `GET /{code}`
Lambda before the `302` to the destination. No third-party shortener is used.

Every valid URL is shortened. The only input that is returned unchanged is a
link that already belongs to this service, so an existing short link is never
expanded or shortened a second time.

### 8.5 Click counting

```python
table.update_item(
    Key={"short_code": code},
    UpdateExpression="ADD clicks :one",
    ExpressionAttributeValues={":one": 1},
)
```

`ADD` is atomic in DynamoDB, so concurrent clicks are never lost. A failure in
this update is logged but does not block the redirect.

### 8.6 Infrastructure as code

`template.yaml` (AWS SAM) declares the table, API, three functions, S3 bucket,
bucket policy, IAM policies and a CloudWatch alarm. `deploy.ps1` runs
`aws cloudformation package` and `aws cloudformation deploy`, then injects the
API URL into `frontend/config.js` and uploads the frontend with `aws s3 sync`.

### 8.7 Local development mode

`local_server.py` implements the same API contract with Python's standard
library and SQLite, so the frontend can be demonstrated without an AWS account.
The frontend is origin-agnostic: `config.js` is empty for local mode and is
rewritten with the API Gateway URL for cloud mode.

---

## 9. Testing

### 9.1 Test environment

| Item | Value |
|---|---|
| Browser | Google Chrome |
| Local server | Python 3.12.10, Windows |
| Cloud runtime | AWS Lambda Python 3.12 |
| Region | us-east-1 (N. Virginia) |

### 9.2 Test cases and results

| # | Test | Input | Expected | Actual | Status |
|---|---|---|---|---|---|
| 1 | Load home page | `GET /` | 200, page renders | 200, page renders | Pass |
| 2 | Create short link | valid Wikipedia URL | 201, short code returned | 201, `bp3mTZ3` | Pass |
| 3 | Redirect works | `GET /bp3mTZ3` | 302 + correct `Location` | 302 + correct URL | Pass |
| 4 | Click counter | open short link once | `clicks` = 1 | `clicks` = 1 | Pass |
| 5 | List links | `GET /api/links` | JSON with item and totals | correct JSON | Pass |
| 6 | Invalid URL | `"not-a-url"` | 400 with error | 400 + validation message | Pass |
| 7 | Unknown code | `GET /zzzzzzz` | 404 | 404 | Pass |
| 8 | Static assets | CSS/JS requests | 200 | 200 | Pass |
| 9 | Duplicate URL | shorten same URL twice | two distinct codes | distinct codes | Pass (by design) |
| 10 | Oversized URL | 2049 characters | 400 | 400 | Pass |

### 9.3 Sample redirect verification

```
HTTP/1.0 302 Found
Location: https://www.wikipedia.org/wiki/URL_shortening
Content-Length: 0
```

### 9.4 Screenshots to attach

1. S3 bucket with static website hosting enabled
2. API Gateway routes (`POST /shorten`, `GET /{code}`, `GET /api/links`)
3. Lambda function list and code
4. DynamoDB table item showing `clicks`
5. Frontend in Chrome with a generated short link
6. CloudWatch logs for a request
7. CloudFormation stack status `CREATE_COMPLETE`

---

## 10. Security considerations

| Area | Control |
|---|---|
| Identity | Separate IAM user, MFA enabled, no root usage |
| Least privilege | Each Lambda has DynamoDB permissions only on its table |
| Input validation | Scheme, host, and length checks |
| Transport | HTTPS on API Gateway for short links; the S3 dashboard is HTTP until CloudFront is enabled for a verified AWS account |
| Abuse | API Gateway throttling and AWS WAF can be added |
| Secrets | No credentials in source control; `.gitignore` excludes local data |
| Data protection | DynamoDB point-in-time recovery enabled |

Known limitation: a public shortener can be used to create redirects to
malicious sites. Production systems add domain allow-lists, authentication,
rate limiting, and abuse reporting.

---

## 11. Cost analysis

| Service | Free Tier | Demo usage | Cost |
|---|---|---|---|
| Lambda | 1M requests + 400,000 GB-s / month | < 1,000 requests | $0 |
| API Gateway | 1M HTTP API calls / month (12 months) | < 1,000 | $0 |
| DynamoDB | 25 GB + on-demand free tier | < 1 MB | $0 |
| S3 | 5 GB storage, 20,000 GET | < 1 MB | $0 |
| CloudWatch | 10 custom metrics, 5 GB logs | minimal | $0 |
| **Total** | | | **≈ $0** |

For production at scale, cost grows linearly with requests; DynamoDB on-demand
and Lambda scale automatically without capacity planning.

---

## 12. Deployment procedure (summary)

1. Create an IAM user with programmatic access; enable MFA.
2. Install the AWS CLI (SAM CLI is optional; the deploy script does not need it).
3. Run `aws configure` with the region and keys.
4. From the project folder run `.\deploy.ps1`.
5. The script builds the Lambdas, creates the stack, configures the frontend and
   uploads it to S3.
6. Open the printed S3 website URL in Chrome.
7. To remove everything: empty the bucket, then delete the CloudFormation stack.

A manual console procedure (DynamoDB → IAM → Lambda → API Gateway → S3) is also
possible and is useful for viva explanations; the SAM template performs exactly
the same steps automatically.

---

## 13. Results

The application successfully:
- creates unique 5-character short links,
- redirects to the original URL with HTTP 302,
- records and displays click counts,
- lists the 20 most recent links,
- validates input and returns appropriate error codes,
- runs both locally and on AWS from a single codebase.

The public frontend is reachable from Chrome at:

```
https://s.zyv.abrdns.com/
```

and the API at:

```
https://s.zyv.abrdns.com
```

A generated short link, for example:

```
https://s.zyv.abrdns.com/aB3xK
```

which is served by our own redirect Lambda with no intermediate service.

All ten test cases pass in both local and deployed modes.

---

## 14. Limitations and future scope

1. **Custom aliases** — let users choose their own code with a uniqueness check.
2. **Expiring links** — add `expires_at` and enable DynamoDB TTL.
3. **Authentication** — Amazon Cognito to restrict link creation.
4. **Analytics** — store per-click metadata (referrer, country, device) and
   build dashboards with QuickSight.
5. **HTTPS dashboard / branded domain** - CloudFront is blocked until the
   AWS account is verified; afterwards add CloudFront + ACM + Route 53.
6. **QR codes** — generate a QR image for each short link.
7. **Rate limiting / WAF** — protect the creation endpoint from abuse.
8. **CI/CD** — GitHub Actions pipeline running `cloudformation deploy` on every merge.

---

## 15. Conclusion

The project demonstrates a complete, production-style serverless application on
AWS. It applies API Gateway for HTTP routing, Lambda for stateless business
logic, DynamoDB for scalable persistence, S3 for static hosting, IAM for
security, and CloudWatch for observability. The architecture is event-driven,
scales automatically, requires no server maintenance, and costs effectively
nothing at academic scale. The same codebase runs locally for development and
on AWS for demonstration, which makes the project easy to test, explain, and
extend.

---

## 16. References

1. AWS Documentation — Amazon API Gateway HTTP APIs
2. AWS Documentation — AWS Lambda Python runtime
3. AWS Documentation — Amazon DynamoDB conditional writes and atomic counters
4. AWS Documentation — Amazon S3 static website hosting
5. AWS SAM Developer Guide
6. AWS Well-Architected Framework — Serverless Application Lens
