"""GET /api/links

Returns only anonymous statistics for the 20 most recent links.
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


def respond(status: int, payload: dict) -> dict:
    return {
        "statusCode": status,
        "headers": {
            "Content-Type": "application/json",
            "Cache-Control": "no-store",
            "Access-Control-Allow-Origin": "*",
        },
        "body": json.dumps(payload),
    }


def lambda_handler(event, context):
    try:
        result = table.query(
            IndexName="links-by-date",
            KeyConditionExpression=Key("entity").eq("LINK"),
            ProjectionExpression="stats_id, created_at, clicks",
            ScanIndexForward=False,  # newest first
            Limit=20,
        )
        items = result.get("Items", [])
        print(json.dumps({"event": "links_listed", "count": len(items)}))
        return respond(
            200,
            {
                "items": [
                    {
                        "stats_id": item.get("stats_id"),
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
        print("DynamoDB query error:", exc.response["Error"]["Code"])
        return respond(500, {"error": "Database error"})
