"""GET /{code}

Looks up the original URL and returns an HTTP 302 redirect.
Increments the click counter atomically and writes a CloudWatch log line.
Runtime: Python 3.12   Dependencies: boto3 (provided by Lambda).
"""

from __future__ import annotations

import json
import os

import boto3
from botocore.exceptions import ClientError

TABLE_NAME = os.environ["TABLE_NAME"]
WEBSITE_URL = os.environ.get("WEBSITE_URL", "")

dynamodb = boto3.resource("dynamodb")
table = dynamodb.Table(TABLE_NAME)


def lambda_handler(event, context):
    path_params = event.get("pathParameters") or {}
    code = path_params.get("code")

    # The bare custom domain is the API base, not a page. Send visitors to the
    # dashboard instead of returning a confusing "missing code" error.
    if not code:
        if WEBSITE_URL:
            return {
                "statusCode": 302,
                "headers": {
                    "Location": WEBSITE_URL,
                    "Cache-Control": "no-store",
                },
                "body": "",
            }
        return {"statusCode": 400, "body": "Missing short code"}

    try:
        item = table.get_item(Key={"short_code": code}).get("Item")
    except ClientError as exc:
        print("DynamoDB get_item error:", exc)
        return {"statusCode": 500, "body": "Database error"}

    if not item:
        print(json.dumps({"event": "redirect_not_found", "code": code}))
        return {
            "statusCode": 404,
            "headers": {"Content-Type": "application/json"},
            "body": '{"error":"Short URL not found"}',
        }

    # Atomic increment so concurrent clicks are not lost.
    try:
        table.update_item(
            Key={"short_code": code},
            UpdateExpression="ADD clicks :one",
            ExpressionAttributeValues={":one": 1},
        )
    except ClientError as exc:
        # A failed counter update should never block the redirect.
        print("DynamoDB click update error:", exc)

    print(
        json.dumps(
            {
                "event": "redirect",
                "code": code,
                "target": item["original_url"],
            }
        )
    )
    return {
        "statusCode": 302,
        "headers": {
            "Location": item["original_url"],
            "Cache-Control": "no-store",
        },
        "body": "",
    }