"""Onboarding and offboarding of employees: Cognito account, group and workplace VM."""

import crypt
import json
import logging
import os
import random
import re
import secrets
import string
import uuid
from datetime import datetime, timezone

import boto3
from botocore.exceptions import BotoCoreError, ClientError

REGION = os.environ.get("AWS_REGION", "eu-west-1")
USER_POOL_ID = os.environ.get("USER_POOL_ID", "")
LAUNCH_TEMPLATE_ID = os.environ.get("LAUNCH_TEMPLATE_ID", "")
SUBNET_IDS = os.environ.get("WORKPLACE_SUBNET_IDS", "").split(",")

DEPARTMENTS = ["HR", "Development", "Sales", "IT"]
GROUPS = {"hr": "hr", "developer": "employee", "sales": "employee"}  # role -> Cognito group

table = boto3.resource("dynamodb", region_name=REGION).Table(os.environ.get("TABLE_NAME", "cs3-employees"))
cognito = boto3.client("cognito-idp", region_name=REGION)
ec2 = boto3.client("ec2", region_name=REGION)
log = logging.getLogger("lifecycle")


def employees():
    return table.scan()["Items"]


def validate(name, email, department, role):
    if not name or len(name) > 100:
        raise ValueError("name is required (at most 100 characters)")
    if not re.fullmatch(r"[^@\s]+@[^@\s]+\.[^@\s]+", email):
        raise ValueError("e-mail address is not valid")
    if department not in DEPARTMENTS:
        raise ValueError(f"department must be one of {DEPARTMENTS}")
    if role not in GROUPS:
        raise ValueError(f"role must be one of {list(GROUPS)}")
    if any(e["email"] == email for e in employees()):
        raise ValueError("this e-mail address is already used")


def temporary_password():
    """16 characters with an upper case letter, a lower case letter, a digit and a symbol."""
    rest = "".join(secrets.choice(string.ascii_letters + string.digits) for _ in range(12))
    return secrets.choice(string.ascii_uppercase) + secrets.choice(string.ascii_lowercase) + secrets.choice(string.digits) + secrets.choice("!@#%") + rest


def start_workplace(employee, password):
    """Start the VM of the employee. The VM gets a local user with the same temporary password (only the hash)."""
    username = re.sub(r"[^a-z0-9]", "", employee["email"].split("@")[0].lower())
    password_hash = crypt.crypt(password, crypt.mksalt(crypt.METHOD_SHA512))
    user_data = (
        "#!/bin/bash\n"
        f"useradd --create-home --shell /bin/bash {username}\n"
        f"usermod --password '{password_hash}' {username}\n"
        f"echo xfce4-session > /home/{username}/.xsession\n"
    )
    tags = {"Name": f"workplace-{username}", "Type": "workplace", "Role": employee["role"],
            "EmployeeId": employee["employee_id"], "ManagedBy": "portal"}
    result = ec2.run_instances(
        LaunchTemplate={"LaunchTemplateId": LAUNCH_TEMPLATE_ID},
        SubnetId=random.choice(SUBNET_IDS),
        MinCount=1,
        MaxCount=1,
        UserData=user_data,
        TagSpecifications=[{"ResourceType": "instance", "Tags": [{"Key": k, "Value": v} for k, v in tags.items()]}],
    )
    return result["Instances"][0]["InstanceId"]


def onboard(name, email, department, role, by):
    validate(name, email, department, role)
    employee = {"employee_id": str(uuid.uuid4()), "name": name, "email": email, "department": department,
                "role": role, "status": "onboarding", "created_by": by,
                "created_at": datetime.now(timezone.utc).isoformat()}
    try:
        password = temporary_password()
        user = cognito.admin_create_user(
            UserPoolId=USER_POOL_ID, Username=email, TemporaryPassword=password,
            UserAttributes=[{"Name": "email", "Value": email}, {"Name": "email_verified", "Value": "true"}],
            DesiredDeliveryMediums=["EMAIL"],
        )
        employee["cognito_user"] = user["User"]["Username"]
        cognito.admin_add_user_to_group(UserPoolId=USER_POOL_ID, Username=email, GroupName=GROUPS[role])
        employee["workplace_id"] = start_workplace(employee, password)
        employee["status"] = "active"
    except (BotoCoreError, ClientError) as error:  # the error is saved, so HR and IT see what went wrong
        employee["status"] = "failed"
        employee["error"] = str(error)
    table.put_item(Item=employee)
    audit("onboard", employee, by)
    return employee


def offboard(employee_id, by):
    employee = table.get_item(Key={"employee_id": employee_id}).get("Item")
    if employee is None:
        raise KeyError(employee_id)
    try:
        cognito.admin_user_global_sign_out(UserPoolId=USER_POOL_ID, Username=employee["email"])
        cognito.admin_disable_user(UserPoolId=USER_POOL_ID, Username=employee["email"])
        if employee.get("workplace_id"):
            ec2.stop_instances(InstanceIds=[employee["workplace_id"]])
        employee["status"] = "offboarded"
    except (BotoCoreError, ClientError) as error:
        employee["status"] = "failed"
        employee["error"] = str(error)
    table.put_item(Item=employee)
    audit("offboard", employee, by)
    return employee


def rebuild():
    """After a morning rebuild of the compute, give every active employee a new workplace VM.
    The old VM was destroyed with the compute, so a fresh one is started."""
    for employee in employees():
        if employee.get("status") == "active":
            employee["workplace_id"] = start_workplace(employee, temporary_password())
            table.put_item(Item=employee)
            audit("rebuild", employee, by="system")


def audit(action, employee, by):
    """One log line per action (to Loki). No name or e-mail address in the log."""
    log.info(json.dumps({"action": action, "employee_id": employee["employee_id"],
                         "status": employee["status"], "by": by, "error": employee.get("error")}))


if __name__ == "__main__":
    import sys

    if len(sys.argv) > 1 and sys.argv[1] == "rebuild":
        rebuild()
    else:
        print("usage: python lifecycle.py rebuild")
