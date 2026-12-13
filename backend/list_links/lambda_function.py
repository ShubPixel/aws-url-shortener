"""GET /api/links

Returns the 20 most recent links using the "links-by-date" GSI.
Runtime: Python 3.12   Dependencies: boto3 (provided by Lambda).
"""

from __future__ import annotations

import json
import os

import boto3
from boto3.dynamodb.conditions import Key
from botocore.exceptions import ClientError

TABLE_NAME = os.environ["TABLE_NAME"]

dynamodb = boto3.resource("dynamodb")
table = dynamodb.Table(TABLE_NAME)


def resolve_base_url(event: dict) -> str:
    ctx = event.get("requestContext") or {}
    domain = ctx.get("domainName")
    if domain:
        stage = ctx.get("stage")
        if stage and stage != "$default":
            return f"https://{domain}/{stage}"
        return f"https://{domain}"
    host = (event.get("headers") or {}).get("host")
    if host:
        return f"https://{host}"
    return os.environ.get("BASE_URL", "").rstrip("/")


def respond(status: int, payload: dict) -> dict:
    return {
        "statusCode": status,
        "headers": {
            "Content-Type": "application/json",
            "Access-Control-Allow-Origin": "*",
        },
        "body": json.dumps(payload),
    }


def lambda_handler(event, context):
    try:
        result = table.query(
            IndexName="links-by-date",
            KeyConditionExpression=Key("entity").eq("LINK"),
            ScanIndexForward=False,  # newest first
            Limit=20,
        )
        items = result.get("Items", [])
        base_url = resolve_base_url(event)
        print(json.dumps({"event": "links_listed", "count": len(items)}))
        return respond(
            200,
            {
                "items": [
                    {
                        "short_url": f"{base_url}/{item['short_code']}",
                        "code": item["short_code"],
                        "original_url": item["original_url"],
                        "created_at": item.get("created_at", ""),
                        "clicks": int(item.get("clicks", 0)),
                    }
                    for item in items
                ],
                "count": len(items),
                "total_clicks": sum(int(i.get("clicks", 0)) for i in items),
            },
        )
    except ClientError as exc:
        print("DynamoDB query error:", exc)
        return respond(500, {"error": "Database error"})