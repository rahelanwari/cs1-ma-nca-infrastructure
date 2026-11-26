"""Tests of the portal. AWS is replaced by mocks, so nothing is created."""

from unittest.mock import MagicMock

import pytest
from botocore.exceptions import ClientError

import app as portal
import lifecycle

NEW = {"name": "Sam de Vries", "email": "sam@innovatech.example", "department": "Development", "role": "developer"}


@pytest.fixture(autouse=True)
def fake_aws(monkeypatch):
    for name in ("table", "cognito", "ec2"):
        monkeypatch.setattr(lifecycle, name, MagicMock())
    lifecycle.table.scan.return_value = {"Items": []}
    lifecycle.cognito.admin_create_user.return_value = {"User": {"Username": "sub-1"}}
    lifecycle.ec2.run_instances.return_value = {"Instances": [{"InstanceId": "i-123"}]}


def client_as(monkeypatch, groups):
    user = None if groups is None else {"sub": "hr-1", "username": "sub-1", "cognito:groups": groups}
    monkeypatch.setattr(portal, "current_user", lambda: user)
    return portal.app.test_client()


def test_onboard_makes_account_group_and_workplace():
    employee = lifecycle.onboard(**NEW, by="hr-1")

    assert employee["status"] == "active"
    assert employee["workplace_id"] == "i-123"
    lifecycle.cognito.admin_add_user_to_group.assert_called_once()
    assert lifecycle.cognito.admin_add_user_to_group.call_args.kwargs["GroupName"] == "employee"
    tags = lifecycle.ec2.run_instances.call_args.kwargs["TagSpecifications"][0]["Tags"]
    assert {"Key": "ManagedBy", "Value": "portal"} in tags


def test_password_is_not_in_the_vm_user_data():
    lifecycle.onboard(**NEW, by="hr-1")
    password = lifecycle.cognito.admin_create_user.call_args.kwargs["TemporaryPassword"]
    user_data = lifecycle.ec2.run_instances.call_args.kwargs["UserData"]
    assert password not in user_data
    assert "$6$" in user_data  # only the SHA-512 hash


def test_failed_step_is_saved():
    lifecycle.ec2.run_instances.side_effect = ClientError({"Error": {"Message": "no capacity"}}, "RunInstances")
    employee = lifecycle.onboard(**NEW, by="hr-1")
    assert employee["status"] == "failed"
    assert "no capacity" in employee["error"]


@pytest.mark.parametrize("field,value", [("name", ""), ("email", "not-an-email"), ("department", "Finance"), ("role", "ceo")])
def test_wrong_input_is_refused(field, value):
    with pytest.raises(ValueError):
        lifecycle.onboard(**{**NEW, field: value}, by="hr-1")


def test_offboard_disables_account_and_stops_vm():
    lifecycle.table.get_item.return_value = {"Item": {"employee_id": "e1", "email": "sam@innovatech.example", "workplace_id": "i-123"}}
    employee = lifecycle.offboard("e1", by="hr-1")
    assert employee["status"] == "offboarded"
    lifecycle.cognito.admin_disable_user.assert_called_once()
    lifecycle.ec2.stop_instances.assert_called_once_with(InstanceIds=["i-123"])


def test_rebuild_gives_active_employees_a_new_workplace():
    lifecycle.onboard(**NEW, by="hr-1")                         # one active employee
    lifecycle.table.scan.return_value = {"Items": [{"employee_id": "e1", "name": "Sam", "email": "s@x.nl",
                                                     "role": "developer", "status": "active"}]}
    lifecycle.ec2.run_instances.return_value = {"Instances": [{"InstanceId": "i-new"}]}

    lifecycle.rebuild()

    saved = lifecycle.table.put_item.call_args.kwargs["Item"]
    assert saved["workplace_id"] == "i-new"


def test_without_login_401(monkeypatch):
    assert client_as(monkeypatch, None).get("/api/employees").status_code == 401


def test_employee_cannot_use_hr_part_403(monkeypatch):
    client = client_as(monkeypatch, ["employee"])
    assert client.get("/api/employees").status_code == 403
    assert client.post("/api/employees", json=NEW).status_code == 403


def test_hr_onboards_through_the_api(monkeypatch):
    response = client_as(monkeypatch, ["hr"]).post("/api/employees", json=NEW)
    assert response.status_code == 201
    assert response.json["status"] == "active"


def test_wrong_input_through_the_api_400(monkeypatch):
    response = client_as(monkeypatch, ["hr"]).post("/api/employees", json={**NEW, "role": "ceo"})
    assert response.status_code == 400


def test_unknown_employee_404(monkeypatch):
    lifecycle.table.get_item.return_value = {}
    assert client_as(monkeypatch, ["hr"]).post("/api/employees/x/offboard").status_code == 404


def test_health_needs_no_login():
    assert portal.app.test_client().get("/api/health").json == {"status": "ok"}
