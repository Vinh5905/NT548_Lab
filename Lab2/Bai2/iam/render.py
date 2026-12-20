"""Render the archived IAM documents as a standalone CloudFormation template."""
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parent
OLD_BUCKET = "codepipeline-ap-southeast-1-2c319b11c72c-4174-878a-678756bc2b80"


def read(path):
    return json.loads((ROOT / path).read_text(encoding="utf-8"))


def render():
    resources = {}
    for service, role in read("roles.json").items():
        role_id = service.capitalize() + "Role"
        props = {
            "RoleName": role["name"],
            "Path": role["path"],
            "AssumeRolePolicyDocument": read(f"{service}/trust.json"),
        }
        if role["inline"]:
            props["Policies"] = [
                {"PolicyName": name, "PolicyDocument": read(f"{service}/{name}.json")}
                for name in role["inline"]
            ]
        resources[role_id] = {"Type": "AWS::IAM::Role", "Properties": props}
        for index, policy in enumerate(role["managed"], 1):
            name = policy["name"]
            doc = read(f"{service}/{name}.json")
            for statement in doc["Statement"]:
                for i, arn in enumerate(statement["Resource"]):
                    if OLD_BUCKET in arn:
                        statement["Resource"][i] = {
                            "Fn::Sub": arn.replace(OLD_BUCKET, "${ArtifactBucket}")
                        }
            resources[f"{role_id}Policy{index}"] = {
                "Type": "AWS::IAM::ManagedPolicy",
                "Properties": {
                    "ManagedPolicyName": name,
                    "Path": policy["path"],
                    "PolicyDocument": doc,
                    "Roles": [{"Ref": role_id}],
                },
            }
    return {
        "AWSTemplateFormatVersion": "2010-09-09",
        "Parameters": {"ArtifactBucket": {"Type": "String", "MinLength": 3}},
        "Resources": resources,
    }


if __name__ == "__main__":
    print(json.dumps(render(), indent=2))
