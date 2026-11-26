"""HR portal API. The load balancer does the login; this API checks the token and the group."""

import logging
import os

import jwt
from flask import Flask, abort, jsonify, request
from werkzeug.exceptions import HTTPException

import lifecycle

ISSUER = f"https://cognito-idp.{lifecycle.REGION}.amazonaws.com/{lifecycle.USER_POOL_ID}"
CLIENT_ID = os.environ.get("APP_CLIENT_ID", "")
HR_GROUPS = {"hr", "it-admin"}

jwks = jwt.PyJWKClient(f"{ISSUER}/.well-known/jwks.json")  # public keys of Cognito
app = Flask(__name__)
logging.basicConfig(level=logging.INFO, format="%(message)s")


def current_user():
    """Check the Cognito access token from the load balancer (signature, issuer, expiry, client)."""
    token = request.headers.get("x-amzn-oidc-accesstoken")
    if not token:
        return None
    try:
        key = jwks.get_signing_key_from_jwt(token).key
        claims = jwt.decode(token, key, algorithms=["RS256"], issuer=ISSUER)
    except jwt.PyJWTError:
        return None
    if claims.get("token_use") != "access" or claims.get("client_id") != CLIENT_ID:
        return None
    return claims


def login(hr_only=False):
    user = current_user()
    if user is None:
        abort(401, "login required")
    if hr_only and not HR_GROUPS & set(user.get("cognito:groups", [])):
        abort(403, "only for HR")
    return user


@app.errorhandler(HTTPException)
def http_error(error):
    return {"error": error.description}, error.code


@app.errorhandler(ValueError)
def bad_input(error):
    return {"error": str(error)}, 400


@app.errorhandler(KeyError)
def not_found(error):
    return {"error": "employee not found"}, 404


@app.get("/api/health")
def health():
    return {"status": "ok"}


@app.get("/api/me")
def me():
    user = login()
    employee = next((e for e in lifecycle.employees() if e.get("cognito_user") == user["username"]), None)
    return {"groups": user.get("cognito:groups", []), "employee": employee}


@app.get("/api/employees")
def list_employees():
    login(hr_only=True)
    return jsonify(lifecycle.employees())


@app.post("/api/employees")
def add_employee():
    user = login(hr_only=True)
    data = request.get_json(silent=True) or {}
    employee = lifecycle.onboard(data.get("name", ""), data.get("email", ""), data.get("department", ""),
                                 data.get("role", ""), by=user["sub"])
    return employee, 201


@app.post("/api/employees/<employee_id>/offboard")
def offboard(employee_id):
    user = login(hr_only=True)
    return lifecycle.offboard(employee_id, by=user["sub"])
