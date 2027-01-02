"""The target of a load balancer: answers with the path it was asked for."""

import json


def handler(event, context):
    return {
        "isBase64Encoded": False,
        "statusCode": 200,
        "headers": {"content-type": "application/json"},
        "body": json.dumps({"message": "Hello from the target", "path": event["path"]}),
    }
